import Foundation

/// Inspect only registered Claude sessions. Never collect terminal arguments,
/// prompts or the working directories of unrelated processes.
actor SessionService {
    private let directory: URL

    init(directory: URL = LocalFiles.claudeDirectory) {
        self.directory = directory
    }

    private struct Registration: Decodable {
        let pid: Int
        let sessionId: String
        let cwd: String
        let updatedAt: Double
        let status: String
    }

    private struct ProcessRow {
        let parent: Int
        let stats: ProcessStats
    }

    private struct Metadata: Decodable {
        let gitBranch: String?
        let permissionMode: String?
        let message: Message?
    }

    private struct Message: Decodable {
        let model: String?
    }

    func getActiveSessions() throws -> [SessionEntry] {
        let registrations = try registeredSessions()
        let processes = processStats(pids: registrations.map(\.pid))
        let agents = Self.classifyAgents(pids: Set(processes.keys), parentMap: processes.mapValues(\.parent))
        let running = registrations.filter { agents.primaries.contains($0.pid) }
        let recent = try transcripts(activeIDs: Set(running.map(\.sessionId)))
        var entries: [String: SessionEntry] = [:]

        for registration in running {
            guard let stats = processes[registration.pid]?.stats else { continue }
            let children = agents.owners.filter { $0.value == registration.pid }.compactMap { processes[$0.key]?.stats }
            let combined = ProcessStats(elapsedSeconds: stats.elapsedSeconds,
                                        memoryMB: children.reduce(stats.memoryMB) { $0 + $1.memoryMB },
                                        cpuPercent: children.reduce(stats.cpuPercent) { $0 + $1.cpuPercent })
            let updated = Date(timeIntervalSince1970: registration.updatedAt / 1000)
            let project = URL(fileURLWithPath: registration.cwd, isDirectory: true).lastPathComponent
            var entry = SessionEntry(id: registration.sessionId, projectName: project, updatedAt: updated,
                                     active: registration.status == "busy" || registration.status == "running",
                                     subagentCount: children.count, process: combined)
            if let file = recent[registration.sessionId] { enrich(&entry, from: file.url) }
            entries[entry.id] = entry
        }

        let childIDs = Set(registrations.filter { agents.owners[$0.pid] != nil }.map(\.sessionId))
        for (identifier, file) in recent where entries[identifier] == nil && !childIDs.contains(identifier) {
            guard let project = projectName(in: file.url) else { continue }
            var entry = SessionEntry(id: identifier, projectName: project, updatedAt: file.modified)
            enrich(&entry, from: file.url)
            entries[identifier] = entry
        }
        return entries.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func registeredSessions() throws -> [Registration] {
        let folder = directory.appending(path: "sessions")
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return files.compactMap { file in
            guard file.pathExtension == "json", file.isRegularLocalFile,
                  let data = try? Data(contentsOf: file),
                  let session = try? JSONDecoder().decode(Registration.self, from: data),
                  session.pid > 0, session.pid <= Int(Int32.max) else { return nil }
            return session
        }
    }

    private func transcripts(activeIDs: Set<String>) throws -> [String: (url: URL, modified: Date)] {
        let root = directory.appending(path: "projects")
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return [:] }
        let cutoff = Date().addingTimeInterval(-300)
        let folders = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        var result: [String: (URL, Date)] = [:]
        for folder in folders {
            guard let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  info.isDirectory == true, info.isSymbolicLink == false else { continue }
            let files = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey
            ])
            for file in files where file.pathExtension == "jsonl" && file.isRegularLocalFile {
                let identifier = file.deletingPathExtension().lastPathComponent
                let values = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                guard let modified = values?.contentModificationDate,
                      modified > cutoff || activeIDs.contains(identifier) else { continue }
                result[identifier] = (file, modified)
            }
        }
        return result
    }

    private func projectName(in file: URL) -> String? {
        struct Project: Decodable { let cwd: String }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024) else { return nil }
        for line in data.split(separator: 0x0a) {
            if let project = try? JSONDecoder().decode(Project.self, from: Data(line)) {
                return URL(fileURLWithPath: project.cwd, isDirectory: true).lastPathComponent
            }
        }
        return nil
    }

    private func enrich(_ entry: inout SessionEntry, from file: URL) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return }
        let limit: UInt64 = 512 * 1024
        try? handle.seek(toOffset: size > limit ? size - limit : 0)
        guard let data = try? handle.read(upToCount: Int(limit)) else { return }
        let decoder = JSONDecoder()
        for line in data.split(separator: 0x0a).reversed() {
            guard let metadata = try? decoder.decode(Metadata.self, from: Data(line)) else { continue }
            if entry.model == nil, let model = metadata.message?.model, model != "<synthetic>" {
                entry.model = model
            }
            if entry.gitBranch == nil { entry.gitBranch = metadata.gitBranch }
            if entry.permissionMode == nil { entry.permissionMode = metadata.permissionMode }
            if entry.model != nil && entry.gitBranch != nil && entry.permissionMode != nil { break }
        }
    }

    static func classifyAgents(pids: Set<Int>, parentMap: [Int: Int])
        -> (primaries: Set<Int>, owners: [Int: Int]) {
        var primaries: Set<Int> = []
        var owners: [Int: Int] = [:]
        for pid in pids {
            var ancestor = parentMap[pid]
            var seen = Set([pid])
            while let current = ancestor, current > 1, seen.insert(current).inserted {
                if pids.contains(current) { owners[pid] = current }
                ancestor = parentMap[current]
            }
            if owners[pid] == nil { primaries.insert(pid) }
        }
        return (primaries, owners)
    }

    private func processStats(pids: [Int]) -> [Int: ProcessRow] {
        guard !pids.isEmpty else { return [:] }
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-p", pids.map(String.init).joined(separator: ","),
                             "-o", "pid=,ppid=,etime=,rss=,%cpu=,comm="]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [:] }
        var rows: [Int: ProcessRow] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(maxSplits: 5, whereSeparator: \.isWhitespace)
            guard fields.count == 6, let pid = Int(fields[0]), let parent = Int(fields[1]),
                  let memory = Double(fields[3]), let cpu = Double(fields[4]),
                  fields[5].split(separator: "/").last == "claude" else { continue }
            let time = fields[2].split { $0 == ":" || $0 == "-" }.compactMap { Int($0) }
            let elapsed = zip(time.reversed(), [1, 60, 3600, 86400]).reduce(0) { $0 + $1.0 * $1.1 }
            let stats = ProcessStats(elapsedSeconds: elapsed, memoryMB: memory / 1024, cpuPercent: cpu)
            rows[pid] = ProcessRow(parent: parent, stats: stats)
        }
        return rows
    }
}
