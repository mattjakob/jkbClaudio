import SwiftUI

struct MenuBarLabel: View {
    let window: UsageWindow?

    private var color: Color {
        guard let window else { return .secondary }
        if window.utilization >= 70 { return .widgetRed }
        if window.utilization >= 40 { return .widgetYellow }
        return .white
    }

    private var icon: String {
        guard let window else { return "terminal.fill" }
        if window.utilization >= 70 { return "flame.fill" }
        if window.utilization >= 40 { return "dog.fill" }
        return "leaf.fill"
    }

    var body: some View {
        // MenuBarExtra renders its label as a monochrome template image,
        // stripping foreground colors. For warning states, bypass that by
        // pre-rendering to a non-template NSImage. The normal (white) state
        // stays template-rendered so it adapts to light/dark menu bars.
        if window != nil && color != .white {
            Image(nsImage: coloredImage)
        } else {
            labelContent
        }
    }

    private var labelContent: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            if let window {
                Text("\(Int(window.utilization))%")
                    .font(.caption2)
                    .monospacedDigit()
            }
        }
        .foregroundStyle(color)
    }

    private var coloredImage: NSImage {
        let renderer = ImageRenderer(content: labelContent)
        renderer.scale = 2
        guard let image = renderer.nsImage else { return NSImage() }
        image.isTemplate = false
        return image
    }
}
