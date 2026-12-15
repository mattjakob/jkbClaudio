import Foundation

/// The chart always uses the same 0–100% scale. A projection stops at the
/// first of the two real boundaries: quota exhaustion or the next reset.
struct UsageTimeline {
    struct Point: Equatable {
        let date: Date
        let percent: Double
    }

    enum Forecast: Equatable {
        case atReset(Double)
        case limit(Date)
        case exhausted
    }

    let start: Date
    let end: Date
    let points: [Point]
    let forecast: Forecast?
    let showsReset: Bool

    init(window: UsageWindow, readings: [UsageReading], sample: Date, now: Date) {
        let duration = window.duration ?? UsageWindow.week
        let known = window.duration != nil && window.resetsAt != nil
        let upper = known ? window.resetsAt ?? now : now
        let lower = upper.addingTimeInterval(-duration)
        start = lower
        end = upper
        showsReset = known
        let history = readings.compactMap { reading -> Point? in
            guard reading.timestamp >= lower, reading.timestamp < sample,
                  reading.timestamp <= upper, let value = reading.values[window.id],
                  (0...100).contains(value) else { return nil }
            return Point(date: reading.timestamp, percent: value)
        }
        var series = Self.reduce(history, start: lower, duration: duration)
        if (lower...upper).contains(sample), sample <= now {
            series.append(Point(date: sample, percent: window.utilization))
        }
        points = series
        forecast = Self.project(window, sample: sample, now: now)
    }

    func nearestReading(to date: Date) -> Point? {
        guard let first = points.first, let last = points.last,
              date >= first.date, date <= last.date else { return nil }
        return points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// Use calendar days across daylight saving changes. The outer ticks
    /// always represent the exact bounds supplied by the provider.
    func ticks(calendar: Calendar = .autoupdatingCurrent) -> [Date] {
        let duration = end.timeIntervalSince(start)
        let days = duration / 86400
        if (2...7).contains(days), days.rounded() == days {
            let interior = (1..<Int(days)).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            return [start] + interior + [end]
        }
        let hours = duration / 3600
        let count = (2...6).contains(hours) && hours.rounded() == hours ? Int(hours) : 4
        return (0...count).map { start.addingTimeInterval(duration * Double($0) / Double(count)) }
    }

    /// Keep extrema in each horizontal pixel column, including sudden jumps.
    private static func reduce(_ series: [Point], start: Date, duration: TimeInterval) -> [Point] {
        let columns = 320
        guard series.count > columns * 2 else { return series }
        let buckets = Dictionary(grouping: series) { point in
            Int(point.date.timeIntervalSince(start) / duration * Double(columns))
        }
        return buckets.keys.sorted().flatMap { key -> [Point] in
            guard let bucket = buckets[key], let low = bucket.min(by: { $0.percent < $1.percent }),
                  let high = bucket.max(by: { $0.percent < $1.percent }) else { return [] }
            if low == high { return [low] }
            return low.date < high.date ? [low, high] : [high, low]
        }
    }

    private static func project(_ window: UsageWindow, sample: Date, now: Date) -> Forecast? {
        guard window.isCurrent(at: now), sample <= now else { return nil }
        if window.utilization >= 100 { return .exhausted }
        guard let duration = window.duration, let reset = window.resetsAt else { return nil }
        let elapsed = duration - reset.timeIntervalSince(sample)
        // Use the time of the reading. Reopening an idle Claude session
        // shouldn't make the estimated rate drift down with every minute.
        guard elapsed >= min(duration * 0.05, 3600), window.utilization > 0,
              now.timeIntervalSince(sample) < min(duration * 0.2, 4 * 3600) else { return nil }
        let projected = window.utilization * duration / elapsed
        if projected <= 100 { return .atReset(projected) }
        let limit = reset.addingTimeInterval(-duration + elapsed * 100 / window.utilization)
        return limit > now ? .limit(limit) : nil
    }
}

extension UsageWindow {
    func elapsedFraction(at now: Date) -> Double? {
        guard let duration, let resetsAt, isCurrent(at: now) else { return nil }
        let elapsed = 1 - resetsAt.timeIntervalSince(now) / duration
        return (0...1).contains(elapsed) ? elapsed : nil
    }
}
