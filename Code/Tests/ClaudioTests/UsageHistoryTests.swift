import Foundation
import Testing
@testable import Claudio

@Suite struct UsageHistoryTests {
    private let now = Date(timeIntervalSince1970: 1_805_000_000)

    private func window(_ percent: Double, offset: Double = 0) throws -> UsageWindow {
        try #require(UsageWindow(id: "weekly", name: "Weekly", utilization: percent,
                                 reset: now.timeIntervalSince1970 + 500 + offset, duration: UsageWindow.week))
    }

    @Test func duplicateOrOutOfOrderSnapshotsDoNotCreateSamples() throws {
        var history = UsageHistory()
        let value = UsageSnapshot(timestamp: now, windows: [try window(43)])
        history.record(value, now: now)
        history.record(value, now: now)
        history.record(UsageSnapshot(timestamp: now.addingTimeInterval(-100), windows: [try window(20)]), now: now)
        #expect(history.readings.count == 1)
        #expect(history.readings.first?.values["weekly"] == 43)
    }

    @Test func expiredWindowsDoNotNotifyOrPresentAsCurrent() throws {
        let first = try window(25)
        let next = try window(45)
        #expect(next.milestone(since: first) == 40)
        #expect(first.milestone(since: next) == nil)
        #expect(try window(80, offset: 400).milestone(since: first) == nil)
        #expect(!first.isCurrent(at: now.addingTimeInterval(500)))
    }

    @Test func providerAndAccountHistoryAreIsolatedAndPersistent() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let claude = UsageHistoryService(provider: .claude, directory: root)
        let codex = UsageHistoryService(provider: .codex, directory: root)
        let first = UsageSnapshot(timestamp: now, windows: [try window(65)], accountScope: "account-a")
        let second = UsageSnapshot(timestamp: now.addingTimeInterval(90), windows: [try window(30)],
                                   accountScope: "account-b")
        _ = try await codex.record(first, now: now)
        let claudeData = try await claude.record(UsageSnapshot(timestamp: now, windows: [try window(12)]), now: now)
        #expect(claudeData.first?.values["weekly"] == 12)
        let refreshed = UsageHistoryService(provider: .codex, directory: root)
        let after = try await refreshed.record(second, now: second.timestamp)
        #expect(after.count == 1)
        #expect(after.first?.values["weekly"] == 30)
        let weekLater = second.timestamp.addingTimeInterval(UsageWindow.week + 1)
        let pruned = try await refreshed.record(second, now: weekLater)
        #expect(pruned.isEmpty)
    }

    @Test @MainActor func disabledMonitorsDoNoStartupWork() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let monitor = ProviderMonitor(.codex, defaults: defaults)
        monitor.start()
        monitor.opened()
        monitor.refresh(manual: true)
        #expect(!monitor.isLoading)
        #expect(monitor.executable == nil)
        #expect(!monitor.includeActivity)
    }

    @Test @MainActor func selectedWindowIsStoredPerProvider() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let claude = ProviderMonitor(.claude, defaults: defaults)
        let codex = ProviderMonitor(.codex, defaults: defaults)
        claude.selectedID = "fiveHour"
        codex.selectedID = "codex/primary/300"
        #expect(ProviderMonitor(.claude, defaults: defaults).selectedID == "fiveHour")
        #expect(ProviderMonitor(.codex, defaults: defaults).selectedID == "codex/primary/300")
    }
}
