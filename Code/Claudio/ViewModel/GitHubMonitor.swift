import Foundation
import Observation

@Observable
@MainActor
final class GitHubMonitor {
    private(set) var executable: URL?
    private(set) var scope: GitHubScope = .owned
    private(set) var feed = GitHubFeed()
    private(set) var lastUpdate: Date?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var setupError: String?

    private let defaults: UserDefaults
    private var service: GitHubService?
    private var task: Task<Void, Never>?
    private var scheduled: Task<Void, Never>?
    private var lastOpen: Date?
    private var lastSurvey: Date?
    private var failures = 0
    private static let executableKey = "github.executable"
    private static let scopeKey = "github.repositories"
    private static let cooldownKey = "github.retryAfter"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        do {
            scope = try GitHubScope.parse(defaults.string(forKey: Self.scopeKey) ?? "")
            executable = defaults.url(forKey: Self.executableKey)
        } catch {
            setupError = error.localizedDescription
        }
    }

    var enabled: Bool { executable != nil }

    func connect(using url: URL, repositories: String) {
        do {
            let selected = try GitHubScope.parse(repositories)
            disconnect()
            setupError = nil
            scope = selected
            executable = url
            defaults.set(url, forKey: Self.executableKey)
            defaults.set(selected.text, forKey: Self.scopeKey)
            start()
        } catch {
            setupError = error.localizedDescription
        }
    }

    func disconnect() {
        stop()
        defaults.removeObject(forKey: Self.executableKey)
        defaults.removeObject(forKey: Self.scopeKey)
        executable = nil
        scope = .owned
        feed = GitHubFeed()
        setupError = nil
        errorMessage = nil
        lastUpdate = nil
        lastSurvey = nil
        failures = 0
    }

    func start() {
        guard let executable, service == nil else { return }
        service = GitHubService(client: GitHubClient(executable: executable), scope: scope)
        refresh()
    }

    func stop() {
        scheduled?.cancel()
        scheduled = nil
        task?.cancel()
        task = nil
        service = nil
        isLoading = false
    }

    func opened() {
        lastOpen = Date()
        guard service != nil, !isLoading else { return }
        if lastSurvey.map({ Date().timeIntervalSince($0) >= 30 }) != false {
            refresh()
        } else if failures == 0 {
            finish()
        }
    }

    func refresh(followUp: Bool = false) {
        guard let service, task == nil else { return }
        scheduled?.cancel()
        if let until = defaults.object(forKey: Self.cooldownKey) as? Date, until > Date() {
            errorMessage = GitHubError.limited(until).localizedDescription
            schedule(after: until.timeIntervalSinceNow, followUp: false)
            return
        }
        isLoading = true
        task = Task { [weak self] in
            do {
                let result = try await service.fetch(followUp: followUp)
                guard !Task.isCancelled, let self else { return }
                feed = result
                lastUpdate = Date()
                if !followUp { lastSurvey = lastUpdate }
                failures = 0
                errorMessage = nil
                finish()
            } catch {
                guard !Task.isCancelled, let self else { return }
                if let failure = error as? GitHubError {
                    if case .limited(let date) = failure { defaults.set(date, forKey: Self.cooldownKey) }
                    if failure == .signIn { feed = GitHubFeed() }
                    errorMessage = failure.localizedDescription
                } else {
                    errorMessage = GitHubError.unavailable.localizedDescription
                }
                failures += 1
                finish()
            }
        }
    }

    private func finish() {
        isLoading = false
        task = nil
        let process = ProcessInfo.processInfo
        let constrained = process.isLowPowerModeEnabled || [.serious, .critical].contains(process.thermalState)
        let now = Date()
        let recent = lastOpen.map { now.timeIntervalSince($0) < RefreshPolicy.popoverRecency } == true
        let timing = Self.timing(recent: recent, following: feed.needsFollowUp,
                                 constrained: constrained, failures: failures,
                                 surveyAge: lastSurvey.map { now.timeIntervalSince($0) } ?? .infinity)
        schedule(after: timing.delay, followUp: timing.followUp)
    }

    static func timing(recent: Bool, following: Bool, constrained: Bool, failures: Int,
                       surveyAge: TimeInterval) -> (delay: TimeInterval, followUp: Bool) {
        if failures > 0 { return (min(1800, 60 * pow(2, Double(failures - 1))), false) }
        // The menu bar status remains live even with the dashboard closed.
        let survey: TimeInterval = constrained ? 300 : (recent ? 30 : 60)
        let remaining = max(1, survey - surveyAge)
        let quick: TimeInterval = constrained ? 60 : (recent ? 10 : 15)
        if following && remaining > quick { return (quick, true) }
        return (remaining, false)
    }

    private func schedule(after delay: TimeInterval, followUp: Bool) {
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, delay)))
            guard !Task.isCancelled else { return }
            self?.refresh(followUp: followUp)
        }
    }
}
