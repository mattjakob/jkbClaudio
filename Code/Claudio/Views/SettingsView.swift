import SwiftUI

struct SettingsView: View {
    let monitor: ProviderMonitor
    private let alerts = NotificationService.shared

    var body: some View {
        if monitor.enabled {
            VStack(alignment: .leading, spacing: 10) {
                Label("\(monitor.provider.name) connection", systemImage: monitor.provider.symbol).font(.headline)
                Text(monitor.provider == .claude
                     ? "Claude Code updates limits after a terminal response. Refresh reads the latest update."
                     : "Codex checks plan limits using your ChatGPT sign-in.")
                    .font(.callout).foregroundStyle(.secondary)
                if let executable = monitor.executable {
                    Text(executable.path).font(.caption).textSelection(.enabled).foregroundStyle(.secondary)
                }
                if let error = monitor.setupError {
                    Text(error).foregroundStyle(.red).font(.caption)
                }
                Button("Disconnect \(monitor.provider.name)") { monitor.disconnect() }
                    .controlSize(.small)
                    .help(monitor.provider == .claude ? "Restore the previous status line" : "Stop polling Codex")
            }
            .card()

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Token and session details", isOn: Binding(
                    get: { monitor.includeActivity },
                    set: { monitor.setActivity($0) }
                ))
                .toggleStyle(.switch)
                Text(monitor.provider == .claude
                     ? "Read local Claude session files, transcript token counts and registered process statistics."
                     : "Ask Codex for account token totals and the five most recent OpenAI threads on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card()
        } else {
            ConnectionView(monitor: monitor)
        }
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Usage alerts for both providers", isOn: Binding(
                get: { alerts.enabled },
                set: { value in Task { await alerts.setEnabled(value) } }
            ))
            .toggleStyle(.switch)
            .disabled(alerts.requesting)
            Text("Get notified every 10% for weekly limits and at 80% and 90% for other windows.")
                .font(.caption).foregroundStyle(.secondary)
            if alerts.denied {
                Text("Allow Claudio in System Settings → Notifications, then turn on alerts here.")
                    .font(.caption)
            }
            if let error = alerts.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .card()
        .task { await alerts.checkPermission() }
    }
}

struct ConnectionView: View {
    let monitor: ProviderMonitor
    @State private var executable: URL?

    private var isClaude: Bool { monitor.provider == .claude }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: monitor.provider.symbol)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(monitor.provider.accent)
                .padding(14)
                .background(monitor.provider.accent.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(monitor.provider.vendor).font(.caption).foregroundStyle(.secondary)
                Text(isClaude ? "Claude Code usage" : "Codex usage").font(.title2.weight(.semibold))
                Text(isClaude
                     ? "See your plan limits and reset times as you work in the Claude Code terminal."
                     : "Track your plan limits and reset times with the Codex CLI signed in to ChatGPT.")
                    .foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Label(isClaude ? "Connect the status line" : "Use the local Codex CLI",
                      systemImage: isClaude ? "terminal" : "lock.shield")
                    .fontWeight(.medium)
                Text(isClaude
                     ? "Claudio will update statusLine in this file and keep your existing command. " +
                       "Only plan limits are saved. Disconnect to restore the command."
                     : "Claudio will run the executable below to read limits. Codex handles your sign-in.")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.callout).foregroundStyle(.secondary)
                if let executable {
                    Text(isClaude ? monitor.settingsFile.resolvingSymlinksInPath().path : executable.path)
                        .font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        monitor.connect(using: executable)
                    } label: {
                        Text("Connect \(monitor.provider.name)").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 6)
                } else if !isClaude {
                    Text("Install the Codex CLI or ChatGPT desktop app, then reopen this panel.")
                        .font(.callout)
                }
                if let error = monitor.setupError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
            }
        }
        .padding(4)
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .onAppear { executable = isClaude ? Bundle.main.executableURL : CodexClient.locate() }
    }
}
