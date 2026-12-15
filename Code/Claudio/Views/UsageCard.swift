import SwiftUI

struct UsageBar: View {
    let window: UsageWindow
    let provider: Provider
    let focused: Bool
    let now: Date
    let select: () -> Void

    var body: some View {
        let current = window.isCurrent(at: now)
        let color = current ? window.color(for: provider) : .secondary
        Button(action: select) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: focused ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(focused ? color : .secondary)
                    Text(window.name).fontWeight(.medium).lineLimit(2)
                    Spacer()
                    Text(current ? window.percent : "—")
                        .font(.body.monospacedDigit().weight(.semibold))
                }
                if current {
                    GeometryReader { bounds in
                        Capsule().fill(.primary.opacity(0.09))
                            .overlay(alignment: .leading) {
                                Capsule().fill(color).frame(width: bounds.size.width * window.utilization / 100)
                            }
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
                if let reset = window.resetsAt {
                    Group {
                        if current {
                            Text("Resets in \(timeRemaining(until: reset))")
                        } else {
                            Text("Reset passed · Waiting for a new reading")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(reset.formatted(date: .abbreviated, time: .shortened))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show \(window.name.lowercased()) in the chart and menu bar")
        .accessibilityAddTraits(focused ? .isSelected : [])
    }

    private func timeRemaining(until reset: Date) -> String {
        let duration = Duration.seconds(max(60, reset.timeIntervalSince(now)))
        return duration.formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }
}
