import Foundation
import Testing
@testable import Claudio

@Suite struct UsageTimelineTests {
    private let start = Date(timeIntervalSince1970: 1_805_000_000)
    private var reset: Date { start.addingTimeInterval(UsageWindow.fiveHours) }
    private var middle: Date { start.addingTimeInterval(UsageWindow.fiveHours / 2) }

    private func window(_ percent: Double) throws -> UsageWindow {
        try #require(UsageWindow(id: "session", name: "Session", utilization: percent,
                                 reset: reset.timeIntervalSince1970, duration: UsageWindow.fiveHours))
    }

    @Test func forecastUsesReadingTimeAndDoesNotMoveWhileIdle() throws {
        let usage = try window(32)
        let chart = UsageTimeline(window: usage, readings: [], sample: middle, now: middle.addingTimeInterval(60))
        #expect(chart.start == start)
        #expect(chart.end == reset)
        #expect(chart.forecast == .atReset(64))
        #expect(chart.points == [.init(date: middle, percent: 32)])
        #expect(usage.elapsedFraction(at: middle) == 0.5)
        #expect(usage.elapsedFraction(at: reset) == nil)
        #expect(usage.elapsedFraction(at: start.addingTimeInterval(-1)) == nil)
    }

    @Test func overrunStopsAtTheActualLimit() throws {
        let chart = UsageTimeline(window: try window(75), readings: [], sample: middle, now: middle)
        #expect(chart.forecast == .limit(start.addingTimeInterval(12_000)))
        let full = UsageTimeline(window: try window(100), readings: [], sample: middle, now: middle)
        #expect(full.forecast == .exhausted)
        let exact = UsageTimeline(window: try window(50), readings: [], sample: middle, now: middle)
        #expect(exact.forecast == .atReset(100))
    }

    @Test func fiveHourAxisIsAnchoredToTheExactResetTime() throws {
        let timeline = UsageTimeline(window: try window(32), readings: [], sample: middle, now: middle)
        let ticks = timeline.ticks()
        #expect(ticks.count == 6)
        #expect(ticks.first == start)
        #expect(ticks.last == reset)
        #expect(ticks[2] == start.addingTimeInterval(7200))
    }

    @Test func weeklyTicksUseLocalCalendarDaysAcrossDaylightSavingTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let first = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 6, hour: 9)))
        let end = first.addingTimeInterval(UsageWindow.week)
        let usage = try #require(UsageWindow(id: "week", name: "Weekly", utilization: 38,
                                            reset: end.timeIntervalSince1970, duration: UsageWindow.week))
        let chart = UsageTimeline(window: usage, readings: [], sample: first, now: first)
        let ticks = chart.ticks(calendar: calendar)
        #expect(ticks.count == 8)
        #expect(ticks.first == first)
        #expect(ticks.last == end)
        #expect(ticks.map { calendar.component(.day, from: $0) } == Array(6...13))
        #expect(ticks[2].timeIntervalSince(ticks[1]) == 23 * 3600)
    }

    @Test func suppressesUnreliableAndExpiredEstimates() throws {
        let usage = try window(24)
        let early = start.addingTimeInterval(100)
        #expect(UsageTimeline(window: usage, readings: [], sample: early, now: early).forecast == nil)
        #expect(UsageTimeline(window: usage, readings: [], sample: middle, now: reset).forecast == nil)
        let stale = middle.addingTimeInterval(4_000)
        #expect(UsageTimeline(window: usage, readings: [], sample: middle, now: stale).forecast == nil)
        let missing = try #require(UsageWindow(id: "spend", name: "Spend", utilization: 50,
                                              reset: reset.timeIntervalSince1970, duration: nil))
        let chart = UsageTimeline(window: missing, readings: [], sample: middle, now: middle)
        #expect(chart.forecast == nil)
        #expect(!chart.showsReset)
        #expect(missing.elapsedFraction(at: middle) == nil)
    }

    @Test func hoverCannotReadOutsideObservedDataOrAcrossWindows() throws {
        let usage = try window(36)
        let first = start.addingTimeInterval(300)
        let readings = [
            UsageReading(timestamp: start.addingTimeInterval(-1), values: ["session": 95]),
            UsageReading(timestamp: first, values: ["session": 5]),
            UsageReading(timestamp: start.addingTimeInterval(500), values: ["other": 53]),
            UsageReading(timestamp: middle, values: ["session": 36])
        ]
        let chart = UsageTimeline(window: usage, readings: readings, sample: middle, now: middle)
        #expect(chart.points.count == 2)
        #expect(chart.nearestReading(to: start) == nil)
        #expect(chart.nearestReading(to: first.addingTimeInterval(10))?.percent == 5)
        #expect(chart.nearestReading(to: reset) == nil)
    }

    @Test func denseHistoryPreservesPeaksWithBoundedMarks() throws {
        let readings = (0..<8_000).map { offset in
            UsageReading(timestamp: start.addingTimeInterval(Double(offset)),
                         values: ["session": offset == 50 ? 89 : 5])
        }
        let chart = UsageTimeline(window: try window(10), readings: readings, sample: middle, now: middle)
        #expect(chart.points.count <= 641)
        #expect(chart.points.contains { $0.percent == 89 })
        #expect(chart.points.map(\.date) == chart.points.map(\.date).sorted())
        #expect(chart.points.last?.percent == 10)
    }
}
