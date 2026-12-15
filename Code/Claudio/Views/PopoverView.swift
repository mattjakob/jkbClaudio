import SwiftUI

struct PopoverView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false

    private var monitor: ProviderMonitor { viewModel.selected }

    private var enabledProviders: [Provider] {
        Provider.allCases.filter { viewModel.monitor(for: $0).enabled }
    }

    var body: some View {
        Group {
            if showSettings {
                SettingsView(viewModel: viewModel) {
                    showSettings = false
                }
            } else {
                mainView
            }
        }
        .onChange(of: enabledProviders, initial: true) { _, providers in
            if !monitor.enabled, let first = providers.first {
                viewModel.selectedProvider = first
            }
        }
        .onAppear { monitor.opened() }
        .onChange(of: viewModel.selectedProvider) { _, _ in monitor.opened() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                showSettings = false
                monitor.opened()
            }
        }
    }

    private var mainView: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        if enabledProviders.isEmpty {
                            ForEach(Provider.allCases) { provider in
                                ConnectionView(monitor: viewModel.monitor(for: provider))
                            }
                        } else {
                            dashboard
                        }
                    }
                    .padding(16)
                    .id(true)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        proxy.scrollTo(true, anchor: .top)
                    }
                }
                .onChange(of: viewModel.selectedProvider) { _, _ in
                    proxy.scrollTo(true, anchor: .top)
                }
            }

            Spacer(minLength: 0)

            footerSection
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .padding(.top, 12)
        }
    }

    @ViewBuilder private var dashboard: some View {
        if let error = monitor.errorMessage {
            errorSection(error)
        }
        if let issue = monitor.historyError ?? monitor.observerError {
            errorSection(issue)
        }
        if let snapshot = monitor.snapshot, let focused = monitor.focused {
            let others = snapshot.windows.filter { $0.id != focused.id }
            @Bindable var bound = monitor
            TimelineView(.everyMinute) { context in
                UsageChartCard(readings: monitor.readings, window: focused, alternate: others.first,
                               now: context.date, selectedID: $bound.selectedID)
            }
            .help("Updated \(snapshot.timestamp.formatted()). Click to switch usage windows.")
        } else if monitor.isLoading {
            ProgressView().controlSize(.small)
        }

        if monitor.includeActivity {
            if monitor.provider == .claude && monitor.localTokens.todayTotal.total > 0 {
                TokenStatsCard(usage: monitor.localTokens)
            } else if let tokens = monitor.snapshot?.tokens,
                      tokens.today != nil || tokens.lifetime != nil || tokens.peakDay != nil {
                AccountTokensCard(tokens: tokens)
            }
        }
        if let snapshot = monitor.snapshot {
            let extra = snapshot.windows.filter { $0.id != monitor.focused?.id }.dropFirst()
            if !extra.isEmpty || !snapshot.details.isEmpty {
                scopedWindowsSection(extra, details: snapshot.details)
            }
        }
        if monitor.includeActivity {
            if let issue = monitor.activityError { errorSection(issue) }
            SessionCard(sessions: monitor.sessions)
        }
    }

    private func scopedWindowsSection(_ windows: ArraySlice<UsageWindow>, details: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(windows) { window in
                Button {
                    monitor.selectedID = window.id
                } label: {
                    HStack {
                        Text(window.chartLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(window.isCurrent(at: Date()) ? "\(Int(window.utilization))%" : "—")
                            .font(.caption2.monospacedDigit())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !details.isEmpty {
                Text(details.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
    }

    private func errorSection(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.widgetYellow)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
    }

    private var footerSection: some View {
        HStack {
            Button("Refresh") {
                monitor.refresh(manual: true)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .keyboardShortcut("r")
            .disabled(!monitor.enabled || monitor.isLoading)

            Spacer()

            if enabledProviders.count > 1 {
                Picker("Provider", selection: $viewModel.selectedProvider) {
                    ForEach(enabledProviders) { provider in
                        Text(provider.name).tag(provider)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .accessibilityLabel("Settings")

            Button("Quit") {
                viewModel.stopPolling()
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .keyboardShortcut("q")
        }
    }
}
