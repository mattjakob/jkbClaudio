import SwiftUI

struct MenuBarLabel: View {
    let window: UsageWindow?
    let action: RunState?

    var icon: String {
        if action == .running { return "play.circle.fill" }
        if action?.active == true { return "clock" }
        guard let window else { return "terminal" }
        switch window.utilization {
        case 0: return "gauge.with.dots.needle.0percent"
        case ..<40: return "gauge.with.dots.needle.33percent"
        case ..<70: return "gauge.with.dots.needle.50percent"
        case ..<90: return "gauge.with.dots.needle.67percent"
        default: return "gauge.with.dots.needle.100percent"
        }
    }

    private var description: String {
        var parts = ["Claudio"]
        if let action, action.active { parts.append("GitHub Actions \(action.rawValue.lowercased())") }
        if let window { parts.append("\(window.name) \(window.percent) used") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            if let window {
                Text("\(Int(window.utilization))%")
                    .font(.readout)
            }
        }
        .help(description)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
    }
}
