import Charts
import SwiftUI

struct UsageChartCard: View {
    let provider: Provider
    let readings: [UsageReading]
    @Binding var selectedID: String?
    let snapshot: UsageSnapshot
    let now: Date

    var body: some View {
        let focus = snapshot.windows.first { $0.id == selectedID } ?? snapshot.windows.first
        VStack(alignment: .leading, spacing: 14) {
            if !snapshot.details.isEmpty {
                Text(snapshot.details.joined(separator: "  ·  "))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            ForEach(snapshot.windows) { window in
                UsageBar(window: window, provider: provider, focused: window.id == focus?.id,
                         now: now) {
                    selectedID = window.id
                }
            }
            if let window = focus, window.isCurrent(at: now) {
                Divider()
                QuotaChart(window: window, readings: readings,
                           color: window.color(for: provider), now: now)
            }
        }
        .card()
    }
}

private struct QuotaChart: View {
    struct Point: Identifiable {
        let id: Date
        let value: Double
    }

    let window: UsageWindow
    let readings: [UsageReading]
    let color: Color
    let now: Date

    var body: some View {
        let end = window.duration == nil ? now : window.resetsAt ?? now
        let start = end.addingTimeInterval(-(window.duration ?? UsageWindow.week))
        let points = readings.compactMap { reading -> Point? in
            guard reading.timestamp >= start, reading.timestamp <= end,
                  let value = reading.values[window.id] else { return nil }
            return Point(id: reading.timestamp, value: value)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(window.name) trend").fontWeight(.medium).lineLimit(1)
                Spacer()
                if let pace = pace(start: start, end: end) {
                    Text(pace).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            if points.isEmpty {
                Text("Waiting for a reading").font(.caption).foregroundStyle(.secondary)
            } else {
                chart(points, start: start, end: end)
            }
        }
    }

    private func pace(start: Date, end: Date) -> String? {
        guard window.duration != nil, window.resetsAt != nil, let last = readings.last else { return nil }
        let share = last.timestamp.timeIntervalSince(start) / end.timeIntervalSince(start)
        guard share > 0.05, share < 1 else { return nil }
        let difference = Int((window.utilization - share * 100).rounded())
        if difference > 5 { return "\(difference) pts over pace" }
        if difference < -5 { return "\(-difference) pts under pace" }
        return "On pace"
    }

    private func chart(_ points: [Point], start: Date, end: Date) -> some View {
        Chart {
            if window.duration != nil && window.resetsAt != nil {
                LineMark(x: .value("Start", start), y: .value("Even pace", 0),
                         series: .value("Series", "pace"))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                LineMark(x: .value("Reset", end), y: .value("Even pace", 100),
                         series: .value("Series", "pace"))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            ForEach(points) { point in
                AreaMark(x: .value("Time", point.id), y: .value("Used", point.value))
                    .foregroundStyle(.linearGradient(colors: [color.opacity(0.35), color.opacity(0.02)],
                                                     startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", point.id), y: .value("Used", point.value),
                         series: .value("Series", "recorded"))
                    .foregroundStyle(color)
            }
            if let last = points.last {
                PointMark(x: .value("Latest", last.id), y: .value("Used", last.value))
                    .foregroundStyle(color)
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        if end.timeIntervalSince(start) > 86400 {
                            Text(date, format: .dateTime.weekday(.abbreviated))
                        } else {
                            Text(date, format: .dateTime.hour().minute())
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Int.self) { Text("\(amount)%") }
                }
            }
        }
        .frame(height: 100)
        .help("Solid line shows recorded usage. The dashed guide shows an even pace across the window.")
    }
}
