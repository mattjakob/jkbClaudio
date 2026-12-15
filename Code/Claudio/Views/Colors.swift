import SwiftUI

extension Provider {
    var accent: Color { self == .claude ? .orange : .teal }
}

extension UsageWindow {
    func color(for provider: Provider) -> Color {
        if utilization >= 90 { return .red }
        if utilization >= 80 { return .yellow }
        return provider.accent
    }
}

extension View {
    func card() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
    }
}
