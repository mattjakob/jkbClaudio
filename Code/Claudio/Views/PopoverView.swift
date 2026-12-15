import SwiftUI

struct PopoverView: View {
    let viewModel: AppViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var contentHeight: CGFloat = 600

    private var maxHeight: CGFloat {
        min(720, (NSScreen.main?.visibleFrame.height ?? 720) - 24)
    }

    var body: some View {
        Group {
            if showSettings {
                SettingsView(viewModel: viewModel) {
                    showSettings = false
                }
                .frame(height: min(640, maxHeight))
            } else {
                mainView
            }
        }
        .frame(width: 384)
        .tint(.primary)
        .onAppear { viewModel.opened() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                showSettings = false
                viewModel.opened()
            }
        }
    }

    private var mainView: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    TimelineView(.everyMinute) { _ in
                        dashboard(now: Date())
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 2)
                            .id(true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                contentHeight = $0.rounded(.up)
                            }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { proxy.scrollTo(true, anchor: .top) }
                }
                .frame(height: min(contentHeight, maxHeight - 42))
            }

            footer
                .padding(.horizontal, 16)
                .frame(height: 42)
        }
    }

    private func dashboard(now: Date) -> some View {
        VStack(spacing: 8) {
            if viewModel.enabled.isEmpty && !viewModel.github.enabled {
                ForEach(Provider.allCases) { provider in
                    ConnectionView(monitor: viewModel.monitor(for: provider))
                }
                GitHubSettingsView(monitor: viewModel.github)
            } else {
                ForEach(viewModel.enabled) { provider in
                    UsageCard(monitor: viewModel.monitor(for: provider), now: now,
                              pinned: viewModel.selected.provider == provider) {
                        viewModel.selectedProvider = provider
                    }
                }
                if viewModel.github.enabled {
                    GitHubPanel(monitor: viewModel.github, now: now)
                } else {
                    Button {
                        showSettings = true
                    } label: {
                        HStack {
                            Label("Connect GitHub", systemImage: "arrow.triangle.branch")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                viewModel.refresh()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r")
            .disabled(viewModel.enabled.isEmpty && !viewModel.github.enabled)
            if viewModel.claude.isLoading || viewModel.codex.isLoading || viewModel.github.isLoading {
                ProgressView().controlSize(.mini)
            }
            Spacer()
            Button {
                showSettings = true
            } label: {
                Label("Settings", systemImage: "gearshape")
                    .labelStyle(.iconOnly)
            }
            .help("Settings")
            .keyboardShortcut(",")

            Button("Quit") {
                viewModel.stopPolling()
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .buttonStyle(.plain)
        .font(.readout)
        .foregroundStyle(.secondary)
        .controlSize(.small)
    }
}
