import Foundation
import Observation

@Observable
@MainActor
final class AppViewModel {
    let claude = ProviderMonitor(.claude)
    let codex = ProviderMonitor(.codex)
    let github = GitHubMonitor()
    var selectedProvider: Provider = Provider(
        rawValue: UserDefaults.standard.string(forKey: "selectedProvider") ?? ""
    ) ?? .claude {
        didSet { UserDefaults.standard.set(selectedProvider.rawValue, forKey: "selectedProvider") }
    }

    var enabled: [Provider] { Provider.allCases.filter { monitor(for: $0).enabled } }
    var selected: ProviderMonitor {
        monitor(for: enabled.contains(selectedProvider) ? selectedProvider : enabled.first ?? selectedProvider)
    }

    func monitor(for provider: Provider) -> ProviderMonitor {
        provider == .claude ? claude : codex
    }

    func startPolling() {
        claude.start()
        codex.start()
        github.start()
    }

    func opened() {
        claude.opened()
        codex.opened()
        github.opened()
    }

    func refresh() {
        claude.refresh(manual: true)
        codex.refresh(manual: true)
        github.refresh()
    }

    func stopPolling() {
        claude.stop()
        codex.stop()
        github.stop()
    }
}

@Observable
@MainActor
final class ProviderMonitor {
    let provider: Provider
    private(set) var enabled: Bool
    private(set) var includeActivity: Bool
    private(set) var executable: URL?
    private(set) var snapshot: UsageSnapshot?
    private(set) var readings: [UsageReading] = []
    private(set) var sessions: [SessionEntry] = []
    private(set) var localTokens: TokenUsageSnapshot = .empty
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var activityError: String?
    private(set) var historyError: String?
    private(set) var observerError: String?
    var setupError: String?
    var selectedID: String? {
        didSet { defaults.set(selectedID, forKey: "\(provider.id).window") }
    }

    private let defaults: UserDefaults
    private let service = UsageService()
    private let history: UsageHistoryService
    private let sessionService = SessionService()
    private let tokenScanner = TokenScanner()
    private var observer: ClaudeStatusObserver?
    private var refreshTask: Task<Void, Never>?
    private var scheduled: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var lastOpen: Date?
    private var lastAttempt: Date?
    private var needsRefresh = false

    init(_ provider: Provider, defaults: UserDefaults = .standard) {
        self.provider = provider
        self.defaults = defaults
        history = UsageHistoryService(provider: provider)
        enabled = defaults.bool(forKey: "\(provider.id).enabled")
        includeActivity = defaults.bool(forKey: "\(provider.id).activity")
        executable = defaults.url(forKey: "\(provider.id).executable")
        selectedID = defaults.string(forKey: "\(provider.id).window")
    }

    var focused: UsageWindow? {
        guard let windows = snapshot?.windows else { return nil }
        if let chosen = windows.first(where: { $0.id == selectedID }) { return chosen }
        return windows.first { $0.duration == UsageWindow.week } ?? windows.first
    }

    var menuWindow: UsageWindow? {
        guard errorMessage == nil, let focused, focused.isCurrent(at: Date()) else { return nil }
        return focused
    }

    var settingsFile: URL { LocalFiles.claudeDirectory.appending(path: "settings.json") }

    func connect(using url: URL) {
        setupError = nil
        if provider == .claude {
            do {
                try ClaudeSettings(file: settingsFile, executable: url).setConnected(true)
            } catch {
                setupError = error.localizedDescription
                return
            }
        }
        enabled = true
        executable = url
        defaults.set(url, forKey: "\(provider.id).executable")
        defaults.set(true, forKey: "\(provider.id).enabled")
        start()
    }

    func disconnect() {
        setupError = nil
        if provider == .claude, let executable {
            do {
                try ClaudeSettings(file: settingsFile, executable: executable).setConnected(false)
            } catch {
                setupError = error.localizedDescription
                return
            }
        }
        stop()
        enabled = false
        executable = nil
        defaults.set(false, forKey: "\(provider.id).enabled")
        defaults.removeObject(forKey: "\(provider.id).executable")
        snapshot = nil
        readings = []
        errorMessage = nil
        setActivity(false)
    }

    func setActivity(_ value: Bool) {
        includeActivity = value
        defaults.set(value, forKey: "\(provider.id).activity")
        if !value {
            sessions = []
            localTokens = .empty
            snapshot?.tokens = nil
            snapshot?.sessions = []
            activityError = nil
        }
        if enabled {
            refreshTask?.cancel()
            refreshTask = nil
            refresh(manual: true)
        }
    }

    func start() {
        guard enabled, refreshTask == nil, scheduled == nil else { return }
        observerError = nil
        if provider == .claude {
            do {
                observer = try ClaudeStatusObserver { [weak self] in self?.statusChanged() }
            } catch {
                observerError = "Couldn’t watch for Claude updates. Check folder permissions."
            }
        }
        refresh()
    }

    func stop() {
        observer = nil
        debounce?.cancel()
        scheduled?.cancel()
        scheduled = nil
        refreshTask?.cancel()
        refreshTask = nil
        isLoading = false
        needsRefresh = false
    }

    func opened() {
        lastOpen = Date()
        guard enabled, refreshTask == nil else { return }
        if provider == .claude || lastAttempt.map({ Date().timeIntervalSince($0) >= 60 }) != false {
            refresh()
        } else {
            schedule()
        }
    }

    private func statusChanged() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            if refreshTask == nil {
                refresh()
            } else {
                needsRefresh = true
            }
        }
    }

    func refresh(manual: Bool = false) {
        guard enabled, refreshTask == nil else { return }
        scheduled?.cancel()
        scheduled = nil
        isLoading = true
        lastAttempt = Date()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await update(manual: manual)
            guard !Task.isCancelled else { return }
            refreshTask = nil
            isLoading = false
            if needsRefresh {
                needsRefresh = false
                refresh()
            } else {
                schedule()
            }
        }
    }

    private func update(manual: Bool) async {
        do {
            let value = try await service.fetch(provider: provider, executable: executable,
                                                includeActivity: includeActivity, manual: manual)
            try Task.checkCancellation()
            if let previous = snapshot, previous.accountScope == value.accountScope {
                notifyChanges(from: previous, to: value)
            } else {
                readings = []
            }
            snapshot = value
            errorMessage = nil
            if provider == .codex {
                sessions = value.sessions
                activityError = value.activityError
            }
            await recordHistory(value)
        } catch {
            guard !Task.isCancelled else { return }
            if let failure = error as? UsageError {
                errorMessage = failure.localizedDescription
                if failure == .signedOut || failure == .unavailable {
                    snapshot = nil
                    sessions = []
                    readings = []
                }
            } else {
                errorMessage = "Couldn’t read usage. Check file permissions."
            }
        }
        if provider == .claude && includeActivity && !Task.isCancelled {
            await updateClaudeActivity()
        }
    }

    private func recordHistory(_ value: UsageSnapshot) async {
        do {
            let saved = try await history.record(value)
            guard !Task.isCancelled else { return }
            readings = saved
            historyError = nil
        } catch {
            guard !Task.isCancelled else { return }
            historyError = "Couldn’t save usage history. Check Application Support permissions."
        }
    }

    private func updateClaudeActivity() async {
        do {
            let active = try await sessionService.getActiveSessions()
            guard !Task.isCancelled else { return }
            sessions = active
            activityError = nil
        } catch {
            guard !Task.isCancelled else { return }
            sessions = []
            activityError = "Couldn’t read Claude sessions. Check folder permissions."
        }
        let tokens = await tokenScanner.snapshot()
        if !Task.isCancelled { localTokens = tokens }
    }

    private func schedule() {
        scheduled?.cancel()
        let process = ProcessInfo.processInfo
        let interval = RefreshPolicy.interval(
            hasActiveSessions: sessions.contains { $0.active || $0.process != nil },
            lastPopoverOpen: lastOpen,
            lowPowerMode: process.isLowPowerModeEnabled,
            thermalState: process.thermalState
        )
        let reset = snapshot?.windows.compactMap(\.resetsAt).map(\.timeIntervalSinceNow).filter { $0 > 0 }.min()
        let delay = min(interval, reset.map { $0 + 1 } ?? interval)
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func notifyChanges(from previous: UsageSnapshot, to current: UsageSnapshot) {
        guard current.timestamp > previous.timestamp else { return }
        for window in current.windows where window.isCurrent(at: Date()) {
            guard let old = previous.windows.first(where: { $0.id == window.id }),
                  let percentage = window.milestone(since: old) else { continue }
            NotificationService.shared.sendUsageMilestone(provider: provider, window: window, percentage: percentage)
        }
    }
}
