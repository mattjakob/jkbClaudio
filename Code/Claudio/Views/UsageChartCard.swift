import Charts
import SwiftUI

struct UsageChartCard: View {
    let readings: [UsageReading]
    let window: UsageWindow
    let alternate: UsageWindow?
    let now: Date
    @Binding var selectedID: String?

    private struct Point {
        let timestamp: Date
        let value: Double
    }

    private var resetText: String {
        guard let reset = window.resetsAt else { return "" }
        return window.isCurrent(at: now) ? "Resets \(formatReset(reset))" : "Waiting for an update"
    }

    var body: some View {
        let end = window.duration == nil ? now : window.resetsAt ?? now
        let start = end.addingTimeInterval(-(window.duration ?? UsageWindow.week))
        let filtered = readings.compactMap { reading -> Point? in
            guard reading.timestamp >= start, reading.timestamp <= end,
                  let value = reading.values[window.id] else { return nil }
            return Point(timestamp: reading.timestamp, value: value)
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(window.chartLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(window.isCurrent(at: now) ? "\(Int(window.utilization))%" : "—")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(window.barColor)
            }

            if !filtered.isEmpty {
                chartView(filtered: filtered, start: start, end: end)
            } else {
                Text("Collecting usage data...")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: 80)
            }

            HStack {
                Text(resetText)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if let alternate {
                UsageBar(window: alternate, now: now)
                    .padding(.top, 4)
            }
        }
        .padding(14)
        .contentShape(Rectangle())
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
        .onTapGesture { switchWindow() }
        .onHover { hovering in
            guard alternate != nil else { return }
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .accessibilityAction { switchWindow() }
    }

    private func switchWindow() {
        guard let alternate else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedID = alternate.id
        }
    }

    private func projectionEndValue(filtered: [Point], start: Date, end: Date) -> Double? {
        guard let duration = window.duration, window.resetsAt != nil, window.isCurrent(at: now),
              let last = filtered.last, end > last.timestamp else { return nil }
        let elapsed = last.timestamp.timeIntervalSince(start)
        guard elapsed > min(duration * 0.05, 3600) else { return nil }
        let remaining = end.timeIntervalSince(last.timestamp)
        return last.value + (last.value / elapsed) * remaining
    }

    private func chartView(filtered: [Point], start: Date, end: Date) -> some View {
        let projEnd = projectionEndValue(filtered: filtered, start: start, end: end)
        return Chart {
            marks(filtered, end: end, projEnd: projEnd)
        }
        .chartLegend(.hidden)
        .chartXScale(domain: start...end)
        .chartXAxis { timeAxis(start: start, end: end) }
        .chartYAxis {
            let yMax = max(projEnd ?? 100, 100)
            let ticks: [Int] = yMax > 100
                ? [0, 50, 100, Int(ceil(yMax / 10) * 10)]
                : [0, 50, 100]
            AxisMarks(values: ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.3))
                    .foregroundStyle(.white.opacity(0.1))
                AxisValueLabel {
                    if let amount = value.as(Int.self) {
                        Text("\(amount)")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .chartYScale(domain: 0...max(projEnd ?? 100, 100))
        .frame(height: 80)
    }

    @ChartContentBuilder
    private func marks(_ filtered: [Point], end: Date, projEnd: Double?) -> some ChartContent {
        let color = window.barColor
        let projColor: Color = if let projEnd {
            projEnd >= 80 ? .widgetRed : projEnd >= 60 ? .widgetYellow : .white
        } else { .white }

        ForEach(filtered, id: \.timestamp) { reading in
            AreaMark(
                x: .value("Time", reading.timestamp),
                y: .value("Usage", reading.value)
            )
            .foregroundStyle(
                .linearGradient(
                    colors: [color.opacity(0.3), color.opacity(0.02)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .interpolationMethod(.catmullRom)

            LineMark(
                x: .value("Time", reading.timestamp),
                y: .value("Usage", reading.value),
                series: .value("S", "actual")
            )
            .foregroundStyle(color.opacity(0.8))
            .lineStyle(StrokeStyle(lineWidth: 1.5))
            .interpolationMethod(.catmullRom)
        }

        if filtered.count == 1, let only = filtered.first {
            PointMark(x: .value("Time", only.timestamp), y: .value("Usage", only.value))
                .foregroundStyle(color)
        }

        if let projEnd, let last = filtered.last {
            LineMark(
                x: .value("Time", last.timestamp),
                y: .value("Usage", last.value),
                series: .value("S", "proj")
            )
            .foregroundStyle(projColor.opacity(0.6))
            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))

            LineMark(
                x: .value("Time", end),
                y: .value("Usage", projEnd),
                series: .value("S", "proj")
            )
            .foregroundStyle(projColor.opacity(0.6))
            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }

    @AxisContentBuilder
    private func timeAxis(start: Date, end: Date) -> some AxisContent {
        if window.duration == UsageWindow.fiveHours {
            let ticks = stride(from: start, through: end, by: 3600).map { $0 }
            AxisMarks(values: ticks) { value in
                timeLabel(value, format: .dateTime.hour())
            }
        } else if end.timeIntervalSince(start) <= 86400 {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                timeLabel(value, format: .dateTime.hour().minute())
            }
        } else {
            AxisMarks(values: .automatic(desiredCount: 7)) { value in
                timeLabel(value, format: .dateTime.weekday(.abbreviated))
            }
        }
    }

    private func timeLabel(_ value: AxisValue, format: Date.FormatStyle) -> some AxisMark {
        AxisValueLabel {
            if let date = value.as(Date.self) {
                Text(date, format: format)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
