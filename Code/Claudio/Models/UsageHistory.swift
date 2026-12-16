import Foundation

struct UsageReading: Codable, Equatable, Sendable {
    let timestamp: Date
    let values: [String: Double]
}

struct UsageHistory: Codable, Sendable {
    var accountScope: String?
    var readings: [UsageReading] = []

    mutating func record(_ snapshot: UsageSnapshot, now: Date) {
        if snapshot.accountScope != accountScope {
            readings = []
            accountScope = snapshot.accountScope
        }
        let cutoff = now.addingTimeInterval(-UsageWindow.week)
        readings.removeAll { $0.timestamp <= cutoff }
        guard snapshot.timestamp > cutoff, snapshot.timestamp > (readings.last?.timestamp ?? .distantPast)
        else { return }

        let values = Dictionary(uniqueKeysWithValues: snapshot.windows.map { ($0.id, $0.utilization) })
        guard !values.isEmpty else { return }
        // A busy status line can run several times a second.
        if let last = readings.last, snapshot.timestamp.timeIntervalSince(last.timestamp) < 60 {
            readings.removeLast()
        }
        readings.append(UsageReading(timestamp: snapshot.timestamp, values: values))
    }
}
