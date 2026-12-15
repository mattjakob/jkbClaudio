import Darwin
import Foundation

enum GitHubError: LocalizedError, Equatable {
    case invalidName
    case invalidLogin
    case tooMany
    case missingCLI
    case unavailable
    case signIn
    case timeout
    case response
    case denied
    case limited(Date)

    var errorDescription: String? {
        switch self {
        case .invalidName: "Use owner/repository names separated by commas."
        case .invalidLogin: "Enter a valid GitHub username."
        case .tooMany: "Select up to \(GitHubScope.selectionLimit) repositories."
        case .missingCLI: "Install GitHub CLI and sign in with gh auth login."
        case .unavailable: "Check your connection and GitHub CLI sign-in, then refresh."
        case .signIn: "Sign in to github.com with gh auth login, then refresh."
        case .timeout: "GitHub took too long to respond."
        case .response: "Couldn’t read the GitHub response."
        case .denied: "Check repository access and Actions permissions."
        case .limited(let date): "GitHub rate limit reached. Retrying at \(date.formatted())."
        }
    }
}

struct GitHubResponse: Sendable {
    let status: Int
    let etag: String?
    let body: Data

    init(data: Data, now: Date = Date()) throws {
        guard !data.isEmpty else { throw GitHubError.unavailable }
        guard let split = data.range(of: Data("\r\n\r\n".utf8)),
              let header = String(data: data[..<split.lowerBound], encoding: .utf8) else {
            throw GitHubError.response
        }
        let lines = header.components(separatedBy: "\r\n")
        guard let first = lines.first, first.hasPrefix("HTTP/"),
              let code = first.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else {
            throw GitHubError.response
        }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                fields[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let payload = Data(data[split.upperBound...])
        if code == 429 || (code == 403 && (fields["retry-after"] != nil || fields["x-ratelimit-remaining"] == "0"
            || String(data: payload.prefix(512), encoding: .utf8)?.lowercased().contains("rate limit") == true)) {
            let retry = fields["retry-after"].map { now.addingTimeInterval(
                RefreshGates.parseRetryAfter($0, now: now)
            ) }
            let reset = fields["x-ratelimit-remaining"] == "0"
                ? fields["x-ratelimit-reset"].flatMap { Double($0) }.map(Date.init(timeIntervalSince1970:)) : nil
            let deadline = [retry, reset].compactMap { $0 }.filter { $0 > now }.max()
            throw GitHubError.limited(deadline ?? now.addingTimeInterval(300))
        }
        if code == 401 { throw GitHubError.signIn }
        if code == 403 || code == 404 { throw GitHubError.denied }
        guard code == 200 || code == 304 else { throw GitHubError.unavailable }
        status = code
        etag = fields["etag"]
        body = payload
    }
}

protocol GitHubRequesting: Sendable {
    func get(_ path: String, etag: String?) throws -> GitHubResponse
}

/// Keep authentication entirely inside gh. No shell, token export, on-disk
/// response cache or inherited credential overrides.
struct GitHubClient: GitHubRequesting {
    let executable: URL
    var timeout: TimeInterval = 12

    static var environment: [String: String] {
        let allowed = ["HOME", "USER", "LANG", "TMPDIR", "GH_CONFIG_DIR", "XDG_CONFIG_HOME"]
        var env = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        env["GH_PAGER"] = "cat"
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        return env
    }

    static func locate() -> URL? {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser.path
        let path = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        let directories = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin"] + path
        return directories.lazy.filter { $0.hasPrefix("/") }
            .map { URL(fileURLWithPath: $0, isDirectory: true).appending(path: "gh") }
            .first { manager.isExecutableFile(atPath: $0.path) }
    }

    func get(_ path: String, etag: String?) throws -> GitHubResponse {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw GitHubError.missingCLI }
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        var args = ["api", "--hostname", "github.com", "--method", "GET", "--include",
                    "-H", "Accept: application/vnd.github+json", "-H", "X-GitHub-Api-Version: 2026-03-10"]
        if let etag { args += ["-H", "If-None-Match: \(etag)"] }
        process.arguments = args + [path]
        process.environment = Self.environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw GitHubError.missingCLI }
        defer {
            try? output.fileHandleForReading.close()
            if process.isRunning {
                process.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }
        // gh exits nonzero on HTTP 304 as well as errors. Parse the status
        // line instead of accepting or rejecting data by exit code.
        return try GitHubResponse(data: readOutput(output.fileHandleForReading.fileDescriptor))
    }

    private func readOutput(_ descriptor: Int32) throws -> Data {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var event = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        var bytes = [UInt8](repeating: 0, count: 32 * 1024)
        var result = Data()
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            let ready = poll(&event, 1, 100)
            if ready == 0 || (ready == -1 && errno == EINTR) { continue }
            guard ready > 0 else { throw GitHubError.unavailable }
            let count = read(descriptor, &bytes, bytes.count)
            if count == 0 { return result }
            if count < 0 && errno == EINTR { continue }
            guard count > 0, result.count + count <= 4 * 1024 * 1024 else { throw GitHubError.response }
            result.append(contentsOf: bytes.prefix(count))
        }
        throw GitHubError.timeout
    }
}
