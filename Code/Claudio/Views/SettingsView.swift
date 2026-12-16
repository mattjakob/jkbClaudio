import SwiftUI

struct SettingsView: View {
    let viewModel: AppViewModel
    var onBack: () -> Void
    private let alerts = NotificationService.shared

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).frame(height: 46)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(Provider.allCases) { provider in
                        ConnectionView(monitor: viewModel.monitor(for: provider))
                    }
                    GitHubSettingsView(monitor: viewModel.github)
                    alertSettings
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .task { await alerts.checkPermission() }
    }

    private var alertSettings: some View {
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
                .font(.caption)
                .foregroundStyle(.secondary)
            if alerts.denied {
                Text("Allow Claudio in System Settings → Notifications, then turn on alerts here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = alerts.errorMessage { PanelMessage(text: error) }
        }
        .dashboardPanel()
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
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Back to dashboard")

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
                    .font(.panelTitle)
                Spacer()
                if monitor.enabled {
                    Button("Disconnect") { monitor.disconnect() }
                        .panelAction()
                        .help(isClaude ? "Restore the previous status line" : "Stop polling Codex")
                }
            }
            if monitor.enabled {
                activityRow
            } else {
                setup
            }
            if let error = monitor.setupError {
                PanelMessage(text: error)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .dashboardPanel()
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
                .foregroundStyle(.secondary)
            Button("Connect \(monitor.provider.name)") {
                monitor.connect(using: executable)
            }
            .panelAction()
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
                    .font(.scaleLabel)
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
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
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct GitHubSettingsView: View {
    private enum Source {
        case owned, publicOwner, selected
    }

    let monitor: GitHubMonitor
    @State private var source: Source = .owned
    @State private var login = ""
    @State private var repositories = ""
    @State private var executable: URL?

    private var selection: String {
        switch source {
        case .owned: ""
        case .publicOwner: login.hasPrefix("@") ? login : "@\(login)"
        case .selected: repositories
        }
    }

    private var validationError: String? {
        do {
            switch (try GitHubScope.parse(selection), source) {
            case (.owned, .owned), (.publicOwner, .publicOwner), (.selected, .selected): return nil
            default: return GitHubError.invalidName.localizedDescription
            }
        } catch {
            return error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("GitHub")
                    .font(.panelTitle)
                if let login = monitor.feed.owner {
                    Text("@\(login)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if monitor.enabled {
                    Button("Disconnect") {
                        monitor.disconnect()
                        source = .owned
                        login = ""
                        repositories = ""
                    }
                    .panelAction()
                }
            }

            if let executable {
                Picker("Watch", selection: $source) {
                    Text("My repositories").tag(Source.owned)
                    Text("Public account").tag(Source.publicOwner)
                    Text("Selected repositories").tag(Source.selected)
                }
                .controlSize(.small)
                sourceFields
                if let error = validationError, !selection.isEmpty, selection != "@" {
                    PanelMessage(text: error)
                }
                Text(executable.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if !monitor.enabled || selection != monitor.scope.text || executable != monitor.executable {
                    Button(monitor.enabled ? "Apply changes" : "Connect GitHub") {
                        monitor.connect(using: executable, repositories: selection)
                        syncScope()
                    }
                    .panelAction()
                    .disabled(validationError != nil)
                }
            } else {
                Text(GitHubError.missingCLI.localizedDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let message = monitor.setupError ?? monitor.errorMessage ?? monitor.feed.issue {
                PanelMessage(text: message)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .dashboardPanel()
        .onAppear {
            executable = GitHubClient.locate()
            syncScope()
        }
    }

    @ViewBuilder private var sourceFields: some View {
        Group {
            switch source {
            case .owned:
                Text("Read pushes and Actions for up to 100 recent repositories owned by your GitHub CLI account.")
            case .publicOwner:
                TextField("GitHub username", text: $login)
                Text("Watch up to 100 public repositories using your GitHub CLI sign-in.")
            case .selected:
                TextField("owner/repository, owner/repository", text: $repositories, axis: .vertical)
                    .lineLimit(1...3)
                Text("Enter up to \(GitHubScope.selectionLimit) repositories your GitHub CLI account can read.")
            }
        }
        .textFieldStyle(.roundedBorder)
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func syncScope() {
        switch monitor.scope {
        case .owned:
            source = .owned
        case .publicOwner(let account):
            source = .publicOwner
            login = account
        case .selected:
            source = .selected
            repositories = monitor.scope.text
        }
    }
}
