import SwiftUI

extension Font {
    static let panelTitle = Font.system(size: 14, weight: .semibold)
    static let readout = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let scaleLabel = Font.system(size: 10, design: .monospaced)
}

extension View {
    func dashboardPanel() -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.024), in: .rect(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(.primary.opacity(0.12), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }

    func readoutLabel() -> some View {
        font(.scaleLabel.weight(.medium))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }

    func panelAction() -> some View {
        buttonStyle(.plain)
            .font(.readout)
            .foregroundStyle(.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 5))
    }
}

struct PanelMessage: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
