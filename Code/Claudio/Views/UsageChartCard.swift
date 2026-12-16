import Charts
import SwiftUI

struct UsageChartCard: View {
    let window: UsageWindow
    let timeline: UsageTimeline
    let now: Date
    @State private var inspection: UsageTimeline.Point?

    private var current: Bool { window.isCurrent(at: now) }
    private var daily: Bool { timeline.end.timeIntervalSince(timeline.start) >= 2 * 86400 }
    private var axisColor: Color { .primary.opacity(0.62) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                metric("Used", value: current ? window.percent : "—", prominent: true)
                forecast
                if let reset = window.resetsAt {
                    metric(current ? "Reset in" : "Expired",
                           value: current ? intervalText(reset.timeIntervalSince(now)) : "Waiting")
                        .help(reset.formatted())
                        .accessibilityHint(reset.formatted())
                }
            }
            .lineLimit(1)
            if !timeline.points.isEmpty, current {
                plot
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func metric(_ label: String, value: String, prominent: Bool = false, warning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if warning {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption2)
                }
                Text(label).readoutLabel()
            }
            Text(value)
                .font(.system(size: prominent ? 21 : 17, weight: prominent ? .semibold : .medium, design: .monospaced))
                .minimumScaleFactor(0.8)
                .frame(height: 24, alignment: .bottom)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var forecast: some View {
        switch timeline.forecast {
        case .atReset(let percent):
            metric("At reset", value: "\(Int(percent.rounded()))%")
                .help("Estimated from average usage since the start of this window")
        case .limit(let date):
            metric("Limit in", value: intervalText(date.timeIntervalSince(now)), warning: true)
                .help("Projected limit \(date.formatted()). Hatching marks the time until reset.")
        case .exhausted:
            metric("Limit", value: "Reached", warning: true)
        case nil:
            if timeline.showsReset && current {
                metric("At reset", value: "—")
                    .help("No reliable estimate for this reading")
            }
        }
    }

    private var plot: some View {
        let ticks = timeline.ticks()
        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("100%")
                    Spacer(minLength: 0)
                    Text("50%")
                    Spacer(minLength: 0)
                    Text("0%")
                }
                .font(.scaleLabel)
                .foregroundStyle(axisColor)
                .frame(width: 28, alignment: .trailing)

                Chart {
                    grid(ticks)
                    history
                    if let last = timeline.points.last {
                        projection(from: last)
                        PointMark(x: .value("Time", last.date), y: .value("Used", last.percent))
                            .foregroundStyle(Color.primary)
                            .symbolSize(26)
                    }
                    if let inspection {
                        RuleMark(x: .value("Reading", inspection.date))
                            .foregroundStyle(Color.primary.opacity(0.6))
                        PointMark(x: .value("Reading", inspection.date), y: .value("Value", inspection.percent))
                            .foregroundStyle(Color.primary)
                            .symbolSize(34)
                    }
                }
                .chartXScale(domain: timeline.start...timeline.end)
                .chartYScale(domain: 0.0...100.0)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartLegend(.hidden)
                .chartOverlay { proxy in chartOverlay(proxy) }
                .padding(.vertical, 6)
                .padding(.trailing, 4)
            }
            .frame(height: 66)
            timeAxis(ticks)
        }
        .accessibilityHidden(true)
    }

    private func chartOverlay(_ proxy: ChartProxy) -> some View {
        GeometryReader { geometry in
            if case .limit(let date) = timeline.forecast, let start = proxy.position(forX: date) {
                LimitHatching()
                    .stroke(Color.primary.opacity(0.24), lineWidth: 0.7)
                    .frame(width: max(0, geometry.size.width - start))
                    .clipped()
                    .offset(x: start)
            }
            Color.clear
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let position) = phase, let date: Date = proxy.value(atX: position.x) {
                        inspection = timeline.nearestReading(to: date)
                    } else {
                        inspection = nil
                    }
                }
        }
    }

    private func timeAxis(_ ticks: [Date]) -> some View {
        let spansDays = !Calendar.current.isDate(timeline.start, inSameDayAs: timeline.end)
        let spansMonths = !Calendar.current.isDate(timeline.start, equalTo: timeline.end, toGranularity: .month)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(daily || spansDays ? month(timeline.start) : weekday(timeline.start))
                if daily && spansMonths {
                    Text(month(timeline.end))
                }
            }
            .foregroundStyle(axisColor)
            .frame(width: 28, alignment: .trailing)
            GeometryReader { proxy in
                ForEach(ticks, id: \.self) { date in
                    let offset = date.timeIntervalSince(timeline.start)
                    let fraction = offset / timeline.end.timeIntervalSince(timeline.start)
                    let width: CGFloat = daily ? 29 : 40
                    let center = min(max(width / 2, fraction * (proxy.size.width - 4)), proxy.size.width - width / 2)
                    let alignment: Alignment = date == ticks.first ? .leading
                        : date == ticks.last ? .trailing : .center
                    VStack(spacing: 1) {
                        Text(daily ? weekday(date) : time(date))
                        if daily {
                            Text(date.formatted(.dateTime.day()))
                        } else if spansDays {
                            Text(weekday(date))
                        }
                    }
                    .foregroundStyle(daily && Calendar.current.isDate(date, inSameDayAs: now) ? .primary : axisColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: width, alignment: alignment)
                    .offset(x: center - width / 2)
                    .help(date.formatted())
                }
            }
        }
        .font(.scaleLabel)
        .frame(height: daily || spansDays ? 26 : 13)
        .overlay {
            if let inspection {
                let percent = (inspection.percent / 100).formatted(.percent.precision(.fractionLength(0...1)))
                let day = inspection.date.formatted(.dateTime.month(.abbreviated).day())
                Text("\(weekday(inspection.date)) \(day)  \(time(inspection.date))  ·  \(percent)")
                    .font(.readout)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
    }

    private func weekday(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated)).uppercased()
    }

    private func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated)).uppercased()
    }

    private func time(_ date: Date) -> String {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: date)
        return String(format: "%02d:%02d", hour, calendar.component(.minute, from: date))
    }

    @ChartContentBuilder private func grid(_ ticks: [Date]) -> some ChartContent {
        ForEach(ticks, id: \.self) { tick in
            RuleMark(x: .value("Time", tick))
                .lineStyle(.init(lineWidth: 0.5))
                .foregroundStyle(Color.primary.opacity(0.12))
        }
        RuleMark(y: .value("Capacity", 100))
            .lineStyle(.init(lineWidth: 0.7, dash: [2, 3]))
            .foregroundStyle(Color.primary.opacity(0.3))
        RuleMark(y: .value("Half", 50))
            .lineStyle(.init(lineWidth: 0.5))
            .foregroundStyle(Color.primary.opacity(0.16))
        RuleMark(y: .value("Zero", 0))
            .lineStyle(.init(lineWidth: 0.7))
            .foregroundStyle(Color.primary.opacity(0.3))
        if timeline.showsReset, timeline.start <= now {
            RuleMark(x: .value("Now", now))
                .lineStyle(.init(lineWidth: 1))
                .foregroundStyle(Color.primary.opacity(0.48))
        }
    }

    @ChartContentBuilder private var history: some ChartContent {
        ForEach(timeline.points, id: \.date) { point in
            AreaMark(x: .value("Time", point.date), y: .value("Used", point.percent))
                .foregroundStyle(.linearGradient(colors: [Color.primary.opacity(0.14), Color.primary.opacity(0.015)],
                                                 startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("Time", point.date), y: .value("Used", point.percent),
                     series: .value("Series", "Observed"))
                .foregroundStyle(Color.primary)
                .lineStyle(.init(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
    }

    @ChartContentBuilder
    private func projection(from last: UsageTimeline.Point) -> some ChartContent {
        if case .atReset(let percent) = timeline.forecast {
            segment(from: last, to: timeline.end, percent: percent)
        } else if case .limit(let date) = timeline.forecast {
            segment(from: last, to: date, percent: 100)
        }
    }

    @ChartContentBuilder
    private func segment(from last: UsageTimeline.Point, to date: Date, percent: Double) -> some ChartContent {
        ForEach([last, UsageTimeline.Point(date: date, percent: percent)], id: \.date) { point in
            LineMark(x: .value("Time", point.date), y: .value("Estimated", point.percent),
                     series: .value("Series", "Forecast"))
                .foregroundStyle(Color.primary.opacity(0.7))
                .lineStyle(.init(lineWidth: 1.4, dash: [4, 3]))
        }
        PointMark(x: .value("Time", date), y: .value("Estimated", percent))
            .foregroundStyle(Color.primary)
            .symbol {
                Circle().strokeBorder(Color.primary, lineWidth: 1.4).frame(width: 7, height: 7)
            }
    }
}

private struct LimitHatching: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for offset in stride(from: rect.minX - rect.height, to: rect.maxX, by: 6) {
                path.move(to: CGPoint(x: offset, y: rect.maxY))
                path.addLine(to: CGPoint(x: offset + rect.height, y: rect.minY))
            }
        }
    }
}
