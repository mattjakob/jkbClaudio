import Foundation

actor UsageHistoryService {
    private let file: URL
    private var history: UsageHistory?

    init(provider: Provider, directory: URL = LocalFiles.root) {
        file = directory.appending(path: "\(provider.rawValue)-history.json")
    }

    func record(_ snapshot: UsageSnapshot, now: Date = Date()) throws -> [UsageReading] {
        if history == nil {
            if FileManager.default.fileExists(atPath: file.path) {
                history = try JSONDecoder().decode(UsageHistory.self, from: Data(contentsOf: file))
            } else {
                history = UsageHistory()
            }
        }
        guard var updated = history else { return [] }
        updated.record(snapshot, now: now)
        if updated.readings.last != history?.readings.last || updated.readings.count != history?.readings.count {
            try LocalFiles.write(JSONEncoder().encode(updated), to: file)
        }
        history = updated
        return updated.readings
    }
}
