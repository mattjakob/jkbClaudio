import Foundation

/// Claude Code sends status-line JSON on stdin. Decode only plan limits.
struct ClaudeStatus: Codable, Sendable {
    struct Window: Codable, Sendable {
        let usedPercentage: Double?
        let resetsAt: Double?
        let usedUsd: Double?
        let limitUsd: Double?
        let period: String?
    }

    struct Limits: Codable, Sendable {
        let fiveHour: Window?
        let sevenDay: Window?
        let spendLimit: Window?
    }

    let rateLimits: Limits?

    func snapshot(at date: Date) throws -> UsageSnapshot {
        var windows: [UsageWindow] = []
        var details: [String] = []
        func append(_ window: Window?, id: String, name: String, duration: TimeInterval?) {
            guard let percent = window?.usedPercentage,
                  let usage = UsageWindow(id: id, name: name, utilization: percent,
                                          reset: window?.resetsAt, duration: duration) else { return }
            windows.append(usage)
        }
        append(rateLimits?.sevenDay, id: "sevenDay", name: "Weekly", duration: UsageWindow.week)
        append(rateLimits?.fiveHour, id: "fiveHour", name: "5 hours", duration: UsageWindow.fiveHours)
        if let spend = rateLimits?.spendLimit {
            let name = spend.period.map { "\($0.capitalized) spend" } ?? "Spend limit"
            append(spend, id: "spend", name: name, duration: nil)
            if let used = spend.usedUsd, let limit = spend.limitUsd {
                let format = FloatingPointFormatStyle<Double>.Currency(code: "USD")
                details.append("\(used.formatted(format)) of \(limit.formatted(format))")
            }
        }
        guard !windows.isEmpty || !details.isEmpty else { throw UsageError.unavailable }
        return UsageSnapshot(timestamp: date, windows: windows, details: details)
    }

    static func capture(_ data: Data, to file: URL = LocalFiles.status) throws -> String {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let status = try decoder.decode(Self.self, from: data)
        guard status.rateLimits != nil else { return "" }
        let snapshot = try status.snapshot(at: Date())
        try LocalFiles.write(JSONEncoder().encode(status), to: file)
        return snapshot.windows.map { "\($0.name) \($0.percent)" }.joined(separator: " · ")
    }

    static func read(from file: URL = LocalFiles.status) throws -> UsageSnapshot {
        guard FileManager.default.fileExists(atPath: file.path) else { throw UsageError.waiting }
        guard file.isRegularLocalFile else { throw UsageError.malformed }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(handle.fileDescriptor, &metadata) == 0, metadata.st_size <= 64 * 1024,
              let data = try handle.readToEnd(),
              let status = try? JSONDecoder().decode(Self.self, from: data) else { throw UsageError.malformed }
        let stamp = metadata.st_mtimespec
        let date = Date(timeIntervalSince1970: Double(stamp.tv_sec) + Double(stamp.tv_nsec) / 1e9)
        return try status.snapshot(at: date)
    }
}
