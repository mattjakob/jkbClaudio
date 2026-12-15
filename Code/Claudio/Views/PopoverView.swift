import SwiftUI

struct PopoverView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false

    private var monitor: ProviderMonitor { viewModel.selected }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(spacing: 12) {
                    if showSettings {
                        SettingsView(monitor: monitor)
                    } else if monitor.enabled {
                        dashboard
                    } else {
                        ConnectionView(monitor: monitor)
                    }
                }
                .padding(14)
            }
            .id("\(viewModel.selectedProvider.id)-\(showSettings)")
            Divider()
            footer
        }
        .onAppear { monitor.opened() }
        .onChange(of: viewModel.selectedProvider) { _, _ in
            monitor.opened()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { monitor.opened() }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            ForEach(Provider.allCases) { provider in
                let selected = provider == viewModel.selectedProvider
                Button {
                    viewModel.selectedProvider = provider
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: provider.symbol).foregroundStyle(provider.accent)
                        Text(provider.name).fontWeight(.semibold)
                        Spacer()
                        if let window = viewModel.monitor(for: provider).menuWindow {
                            Text("\(Int(window.utilization))%").font(.callout.monospacedDigit())
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(selected ? provider.accent.opacity(0.16) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(12)
    }

    @ViewBuilder private var dashboard: some View {
        if let error = monitor.errorMessage {
            Label(error, systemImage: "info.circle").font(.callout).card()
        }
        if let snapshot = monitor.snapshot {
            HStack {
                Text("\(monitor.provider.vendor) · \(monitor.provider == .claude ? "Claude Code" : "Codex")")
                Spacer()
                Text(snapshot.timestamp, style: .relative)
                    .help(snapshot.timestamp.formatted())
                Text("ago")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            TimelineView(.everyMinute) { context in
                @Bindable var bound = monitor
                UsageChartCard(provider: monitor.provider, readings: monitor.readings,
                               selectedID: $bound.selectedID, snapshot: snapshot, now: context.date)
            }
        } else if monitor.isLoading {
            ProgressView("Reading \(monitor.provider.name) usage…")
                .controlSize(.small).padding()
        }
        if let issue = monitor.historyError ?? monitor.observerError {
            Text(issue).font(.caption).foregroundStyle(.secondary)
        }
        if monitor.includeActivity {
            if let issue = monitor.activityError {
                Label(issue, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
            }
            if monitor.provider == .claude && monitor.localTokens.todayTotal.total > 0 {
                TokenStatsCard(usage: monitor.localTokens)
            } else if let tokens = monitor.snapshot?.tokens,
                      tokens.today != nil || tokens.lifetime != nil || tokens.peakDay != nil {
                AccountTokensCard(tokens: tokens)
            }
            SessionCard(sessions: monitor.sessions, provider: monitor.provider)
        } else {
            Button {
                showSettings = true
            } label: {
                Label("Set up token and session details", systemImage: "plus.circle")
            }
            .buttonStyle(.plain)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if showSettings {
                Button("Done") { showSettings = false }.keyboardShortcut(.defaultAction)
            } else {
                Button {
                    showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                if monitor.enabled {
                    Button {
                        monitor.refresh(manual: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh \(monitor.provider.name)")
                    .help(monitor.provider == .claude ? "Read the latest Claude Code status" : "Refresh Codex limits")
                    .keyboardShortcut("r")
                    .disabled(monitor.isLoading)
                }
            }
            Spacer()
            if monitor.isLoading { ProgressView().controlSize(.small) }
            Button("Quit") {
                viewModel.stopPolling()
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .padding(14)
    }
}
