import SwiftUI

func formatReset(_ date: Date) -> String {
    let seconds = date.timeIntervalSinceNow
    guard seconds > 0 else { return "now" }
    let totalSeconds = Int(seconds)
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    if hours >= 24 {
        return "in \(hours / 24)d \(hours % 24)h"
    }
    if hours > 0 {
        return "in \(hours)h \(minutes)m"
    }
    return "in \(minutes)m"
}

extension UsageWindow {
    var chartLabel: String { id == "fiveHour" ? "5-Hour" : name }

    var barColor: Color {
        if utilization >= 80 { return .widgetRed }
        if utilization >= 60 { return .widgetYellow }
        return .white
    }
}

private enum PaceStatus {
    case ahead(Int)
    case onPace
    case headroom(Int)
    case unavailable
}

private func computePace(utilization: Double, resetsAt: Date?, periodSeconds: TimeInterval) -> PaceStatus {
    guard let resetsAt, periodSeconds > 0 else { return .unavailable }
    let elapsed = Date().timeIntervalSince(resetsAt.addingTimeInterval(-periodSeconds))
    guard elapsed > periodSeconds * 0.05 else { return .unavailable }
    let expected = min(elapsed / periodSeconds * 100, 100)
    let diff = utilization - expected
    if diff > 5 { return .ahead(Int(diff)) }
    if diff < -5 { return .headroom(Int(-diff)) }
    return .onPace
}

struct UsageBar: View {
    let window: UsageWindow
    let now: Date

    private var pace: PaceStatus {
        guard let duration = window.duration else { return .unavailable }
        return computePace(utilization: window.utilization, resetsAt: window.resetsAt, periodSeconds: duration)
    }

    private var paceTooltip: String {
        switch pace {
        case .ahead(let pct): "\(pct)% ahead — consider slowing down"
        case .onPace: "On pace"
        case .headroom(let pct): "\(pct)% headroom — you have capacity"
        case .unavailable: ""
        }
    }

    var body: some View {
        let current = window.isCurrent(at: now)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(window.chartLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(current ? "\(Int(window.utilization))%" : "—")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(window.barColor)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.1))
                        .frame(height: 6)

                    if current {
                        Capsule()
                            .fill(window.barColor)
                            .frame(width: geo.size.width * window.utilization / 100, height: 6)
                    }
                }
            }
            .frame(height: 6)

            if let reset = window.resetsAt {
                Text(current ? "Resets \(formatReset(reset))" : "Waiting for an update")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .help(paceTooltip)
            }
        }
    }
}
