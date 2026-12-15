import SwiftUI

@main
enum Claudio {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--claude-status" {
            handleStatusLine()
        } else {
            ClaudioApp.main()
        }
    }

    private static func handleStatusLine() {
        var input = Data()
        do {
            while let chunk = try FileHandle.standardInput.read(upToCount: 16 * 1024), !chunk.isEmpty {
                input.append(chunk)
                if input.count > 1024 * 1024 { return }
            }
            let text = try ClaudeStatus.capture(input)
            if !text.isEmpty { print(text) }
        } catch {
            // Never print Claude's stdin or a decoding error into the terminal.
            return
        }
    }
}

struct ClaudioApp: App {
    @State private var viewModel = AppViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(viewModel: viewModel)
                .frame(width: 320, height: 620)
        } label: {
            MenuBarLabel(window: viewModel.selected.menuWindow)
                .task {
                    viewModel.startPolling()
                    await NotificationService.shared.setup()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    viewModel.stopPolling()
                }
        }
        .menuBarExtraStyle(.window)
    }
}
