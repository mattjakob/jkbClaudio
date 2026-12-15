import SwiftUI

struct SettingsView: View {
    let viewModel: AppViewModel
    var onBack: () -> Void
    private let alerts = NotificationService.shared

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                header
                    .padding(.bottom, 8)

                ForEach(Provider.allCases) { provider in
                    ConnectionView(monitor: viewModel.monitor(for: provider))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Usage alerts", isOn: Binding(
                        get: { alerts.enabled },
                        set: { value in Task { await alerts.setEnabled(value) } }
                    ))
                    .font(.callout.weight(.medium))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(alerts.requesting)
                    Text("Every 10% for weekly limits and at 80% and 90% for other windows.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    if alerts.denied {
                        Text("Allow Claudio in System Settings → Notifications, then turn on alerts here.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let error = alerts.errorMessage {
                        Text(error).font(.caption2).foregroundStyle(Color.widgetYellow)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(16)
        }
        .task { await alerts.checkPermission() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                onBack()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Settings")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)

            Spacer()
        }
    }
}

struct ConnectionView: View {
    let monitor: ProviderMonitor
    @State private var executable: URL?

    private var isClaude: Bool { monitor.provider == .claude }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isClaude ? "Claude Code" : "Codex")
                    .font(.callout.weight(.medium))
                Spacer()
                if monitor.enabled {
                    Button("Disconnect") { monitor.disconnect() }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(.blue)
                        .help(isClaude ? "Restore the previous status line" : "Stop polling Codex")
                }
            }
            if monitor.enabled {
                activityRow
            } else {
                setup
            }
            if let error = monitor.setupError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(Color.widgetYellow)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
        .onAppear { executable = isClaude ? Bundle.main.executableURL : CodexClient.locate() }
    }

    @ViewBuilder private var setup: some View {
        Text(isClaude
             ? "Add Claudio to the Claude Code status line. Your existing command stays in place. " +
               "Plan limits update after a terminal response."
             : "Use this local Codex CLI to read plan limits. Sign in with ChatGPT through Codex.")
            .font(.caption2)
            .foregroundStyle(.secondary)
        if let executable {
            Text(isClaude ? monitor.settingsFile.resolvingSymlinksInPath().path : executable.path)
                .font(.caption2.monospaced())
                .textSelection(.enabled)
                .foregroundStyle(.tertiary)
            Button("Connect \(monitor.provider.name)") {
                monitor.connect(using: executable)
            }
            .font(.caption.weight(.medium))
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
        } else if !isClaude {
            Text("Install the Codex CLI or ChatGPT desktop app, then reopen this panel.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var activityRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let executable = monitor.executable {
                Text(executable.path)
                    .font(.caption2)
                    .textSelection(.enabled)
                    .foregroundStyle(.tertiary)
            }
            Toggle("Token and session details", isOn: Binding(
                get: { monitor.includeActivity },
                set: { monitor.setActivity($0) }
            ))
            .font(.caption)
            .toggleStyle(.switch)
            .controlSize(.mini)
            Text(isClaude
                 ? "Read local Claude transcripts, session files and registered process statistics."
                 : "Read account token totals and the five most recent OpenAI threads on this Mac.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
