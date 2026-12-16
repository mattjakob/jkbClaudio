import Darwin
import Foundation

/// A short-lived stdio connection. No websocket, project, tool or turn requests.
struct CodexClient: Sendable {
    let executable: URL
    var timeout: TimeInterval = 15
    var environment: [String: String] = Self.launchEnvironment()

    static func launchEnvironment() -> [String: String] {
        let source = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var result = source.filter { ["HOME", "USER", "LANG", "TMPDIR", "CODEX_HOME"].contains($0.key) }
        let directories = ["\(home)/.local/bin", "\(home)/.npm-global/bin", "/opt/homebrew/bin", "/usr/local/bin",
                           "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let extra = source["PATH"]?.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") } ?? []
        result["PATH"] = (directories + extra.filter { !directories.contains($0) }).joined(separator: ":")
        return result
    }

    static func locate() -> URL? {
        let manager = FileManager.default
        let apps = manager.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        let bundled = apps.flatMap { root in
            ["ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
             "Codex.app/Contents/Resources/codex"].map { root.appending(path: $0) }
        }
        let paths = launchEnvironment()["PATH"]?.split(separator: ":").map {
            URL(fileURLWithPath: String($0), isDirectory: true).appending(path: "codex")
        } ?? []
        return (bundled + paths).first { manager.isExecutableFile(atPath: $0.path) }
    }

    func fetch(includeActivity: Bool) throws -> UsageSnapshot {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw UsageError.missingCLI }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["app-server", "--stdio"]
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw UsageError.launchFailed }
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning {
                process.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }
        var connection = Connection(reader: output.fileHandleForReading, writer: input.fileHandleForWriting,
                                    deadline: ProcessInfo.processInfo.systemUptime + timeout)
        try connection.initialize()
        try connection.send(["method": "account/rateLimits/read", "id": 1])
        if includeActivity {
            try connection.send(["method": "account/usage/read", "id": 2])
            try connection.send(["method": "thread/list", "id": 3, "params": [
                "limit": 5, "sortKey": "updated_at", "currentAccountOnly": true,
                "modelProviders": ["openai"], "useStateDbOnly": true
            ]])
        }
        return try connection.receive(includeActivity: includeActivity)
    }
}

private struct Connection {
    struct Envelope: Decodable {
        let id: Int
        let method: String?
        let error: Failure?
    }

    struct Failure: Decodable {
        let code: Int
        let message: String

        var reason: UsageError {
            let text = message.lowercased()
            if code == 429 || text.contains("429") { return .rateLimited }
            if code == 401 || text.contains("authentication required") || text.contains("sign in")
                || text.contains("unauthorized") || text.contains("chatgpt account") { return .signedOut }
            if code == -32600 { return .unavailable }
            return .service
        }
    }

    struct Reply<Value: Decodable>: Decodable { let result: Value }
    struct Initialized: Decodable { let userAgent: String }

    let reader: FileHandle
    let writer: FileHandle
    let deadline: TimeInterval
    var buffer = Data()
    let decoder = JSONDecoder()

    mutating func initialize() throws {
        // A CLI that exits during initialization must not take down the menu bar.
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { throw UsageError.launchFailed }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let info = ["name": "claudio", "title": "Claudio", "version": version ?? ProcessInfo.processInfo.processName]
        try send(["method": "initialize", "id": 0, "params": ["clientInfo": info]])
        let (reply, data) = try nextReply(ids: [0])
        if let failure = reply.error { throw failure.reason }
        _ = try decoder.decode(Reply<Initialized>.self, from: data)
        try send(["method": "initialized", "params": [:]])
    }

    func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0a)
        try writer.write(contentsOf: data)
    }

    mutating func receive(includeActivity: Bool) throws -> UsageSnapshot {
        var pending: Set<Int> = includeActivity ? [1, 2, 3] : [1]
        var snapshot: UsageSnapshot?
        var activity: CodexActivity?
        var threads: CodexThreads?
        while !pending.isEmpty {
            do {
                let (reply, data) = try nextReply(ids: pending)
                pending.remove(reply.id)
                switch reply.id {
                case 1:
                    if let failure = reply.error { throw failure.reason }
                    let rates = try decoder.decode(Reply<CodexUsage>.self, from: data).result
                    snapshot = try rates.snapshot(at: Date())
                case 2:
                    activity = try? decoder.decode(Reply<CodexActivity>.self, from: data).result
                case 3:
                    threads = try? decoder.decode(Reply<CodexThreads>.self, from: data).result
                default:
                    break
                }
            } catch {
                if error is CancellationError || snapshot == nil { throw error }
                break
            }
        }
        guard var snapshot else { throw UsageError.malformed }
        snapshot.tokens = activity?.tokens(at: snapshot.timestamp)
        snapshot.sessions = threads?.sessions ?? []
        if includeActivity && (activity == nil || threads == nil) {
            snapshot.activityError = "Some activity data is unavailable from Codex."
        }
        return snapshot
    }

    /// Bound both memory and elapsed time, even if the child floods us with
    /// notifications, stalls halfway through a line or never closes stdout.
    private mutating func nextReply(ids: Set<Int>) throws -> (Envelope, Data) {
        let descriptor = reader.fileDescriptor
        var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        var chunk = [UInt8](repeating: 0, count: 32 * 1024)
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            if let end = buffer.firstIndex(of: 0x0a) {
                let data = Data(buffer[..<end])
                buffer.removeSubrange(...end)
                guard let reply = try? decoder.decode(Envelope.self, from: data),
                      reply.method == nil, ids.contains(reply.id) else { continue }
                return (reply, data)
            }
            guard buffer.count <= 4 * 1024 * 1024 else { throw UsageError.malformed }
            let ready = poll(&pollDescriptor, 1, 100)
            if ready == 0 || (ready == -1 && errno == EINTR) { continue }
            guard ready > 0 else { throw UsageError.service }
            let count = read(descriptor, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw UsageError.service }
            buffer.append(contentsOf: chunk.prefix(count))
        }
        throw UsageError.timeout
    }
}
