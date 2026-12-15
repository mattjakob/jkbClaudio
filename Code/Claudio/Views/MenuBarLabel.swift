import SwiftUI

struct MenuBarLabel: View {
    let monitor: ProviderMonitor

    var body: some View {
        if let window = monitor.menuWindow {
            HStack(spacing: 4) {
                Image(systemName: window.utilization >= 90 ? "exclamationmark.triangle.fill" : monitor.provider.symbol)
                Text("\(Int(window.utilization))%").monospacedDigit()
            }
            .accessibilityLabel("\(monitor.provider.name), \(window.name), \(window.percent) used")
        } else {
            Image(systemName: "gauge.with.dots.needle.50percent")
                .accessibilityLabel("Claudio usage monitor")
        }
    }
}
