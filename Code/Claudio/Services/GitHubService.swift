import Foundation

/// A typed, memory-only validator cache. Never retain whole API responses
/// (which may also contain message bodies, emails and actor details).
private struct GitHubPage<Value: Decodable & Sendable> {
    private(set) var value: Value?
    private var etag: String?

    mutating func update(_ path: String, using client: any GitHubRequesting) throws {
        let response = try client.get(path, etag: etag)
        if response.status == 304 {
            guard value != nil else { throw GitHubError.response }
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            value = try decoder.decode(Value.self, from: response.body)
            etag = response.etag
        } catch {
            throw GitHubError.response
        }
    }
}

private struct RepositoryCache {
    var activity = GitHubPage<[GitHubPush]>()
    var actions = GitHubPage<GitHubRun.Page>()
    var commit: GitHubCommit?
    private var failedLookup: (sha: String, retryAt: Date)?
    var lastPushStamp: Date?
    var checkedRuns: Date?
    var activityIssue: String?
    var actionsIssue: String?

    var push: GitHubPush? { activity.value?.first(where: \.isPush) }
    var runs: [GitHubRun] { actions.value?.workflowRuns ?? [] }

    mutating func updateCommit(_ name: String, now: Date, using client: any GitHubRequesting) throws {
        guard let sha = push?.after else {
            failedLookup = nil
            commit = nil
            return
        }
        if commit?.sha == sha { return }
        // A workflow can be for a different branch, or an older revision.
        commit = runs.lazy.compactMap(\.headCommit).first { $0.sha == sha && $0.title != nil }
        guard commit == nil else { return }
        if let failedLookup, failedLookup.sha == sha, now < failedLookup.retryAt { return }
        do {
            let response = try client.get("repos/\(name)/git/commits/\(sha)", etag: nil)
            guard let result = try? JSONDecoder().decode(GitHubCommit.self, from: response.body),
                  result.sha == sha else { throw GitHubError.response }
            commit = result
            failedLookup = nil
        } catch GitHubError.denied {
            failedLookup = (sha, .distantFuture)
        } catch GitHubError.response, GitHubError.unavailable, GitHubError.timeout {
            failedLookup = (sha, now.addingTimeInterval(300))
        }
    }

    func activityPending(at now: Date) -> Bool {
        guard let lastPushStamp, now.timeIntervalSince(lastPushStamp) < 120 else { return false }
        return lastPushStamp.timeIntervalSince(push?.timestamp ?? .distantPast) > 2
    }

    func needsFollowUp(at now: Date) -> Bool {
        if runs.contains(where: { $0.state.active }) || activityPending(at: now) { return true }
        // A push can become visible slightly before the corresponding CI run.
        guard let push else { return false }
        return now.timeIntervalSince(push.timestamp) < 120
    }
}

actor GitHubService {
    private let client: any GitHubRequesting
    private let scope: GitHubScope
    private var catalog = GitHubPage<[GitHubRepository]>()
    private var cache: [String: RepositoryCache] = [:]
    private var owner: String?

    init(client: any GitHubRequesting, scope: GitHubScope) {
        self.client = client
        self.scope = scope
    }

    func fetch(followUp: Bool, now: Date = Date()) throws -> GitHubFeed {
        if followUp {
            let active = cache.filter { $0.value.needsFollowUp(at: now) }.keys.sorted()
            for name in active {
                guard let repo = cache[name] else { continue }
                try check(name, now: now, checkActivity: repo.activityPending(at: now), stamp: repo.lastPushStamp)
            }
        } else {
            switch scope {
            case .owned:
                try refreshCatalog("user/repos?affiliation=owner", now: now)
            case .publicOwner(let login):
                guard GitHubScope.isLogin(login) else { throw GitHubError.invalidLogin }
                try refreshCatalog("users/\(login)/repos?type=owner", now: now)
            case .selected(let names):
                for name in names {
                    try check(name, now: now, checkActivity: true)
                }
            }
        }
        return feed(now: now)
    }

    private func refreshCatalog(_ endpoint: String, now: Date) throws {
        let path = endpoint + "&sort=pushed&direction=desc&per_page=100"
        let previous = (catalog.value ?? []).reduce(into: [String: Date]()) { $0[$1.fullName] = $1.pushedAt }
        try catalog.update(path, using: client)
        let repos = (catalog.value ?? []).filter {
            !$0.archived && !$0.disabled && $0.pushedAt != nil && GitHubScope.isRepository($0.fullName)
        }
        let login = repos.first?.fullName.components(separatedBy: "/").first
        let sameOwner = login == owner
        owner = login
        let names = Set(repos.map(\.fullName))
        cache = cache.filter { names.contains($0.key) }
        // Always check changed repositories and active runs. Rotate through
        // quieter repos too, so schedules and manual runs need no new push.
        let recent = Set(repos.prefix(6).map(\.fullName))
        let rotation = repos.dropFirst(2).sorted {
            (cache[$0.fullName]?.checkedRuns ?? .distantPast) < (cache[$1.fullName]?.checkedRuns ?? .distantPast)
        }
        let survey = Set((repos.prefix(2) + rotation.prefix(4)).map(\.fullName))
        for repo in repos {
            let name = repo.fullName
            let entry = cache[name]
            let changed = entry?.lastPushStamp != repo.pushedAt
            let pushed = sameOwner && previous[name] != repo.pushedAt
            let checkActivity = pushed || entry?.activityPending(at: now) == true
                || (recent.contains(name) && (changed || entry?.activity.value == nil))
            guard checkActivity || survey.contains(name) || entry?.needsFollowUp(at: now) == true else { continue }
            try check(name, now: now, checkActivity: checkActivity, stamp: repo.pushedAt)
        }
    }

    private func check(_ name: String, now: Date, checkActivity: Bool, stamp: Date? = nil) throws {
        try Task.checkCancellation()
        guard GitHubScope.isRepository(name) else { throw GitHubError.invalidName }
        var entry = cache[name] ?? RepositoryCache()
        do {
            try entry.actions.update("repos/\(name)/actions/runs?per_page=10", using: client)
            entry.actionsIssue = nil
        } catch GitHubError.denied {
            entry.actions = GitHubPage()
            entry.actionsIssue = "Check access to \(name) and its workflows."
        } catch GitHubError.response {
            entry.actionsIssue = "Couldn’t read workflow runs for \(name)."
        }
        // A scheduled workflow can be the first activity we see in a quiet repository.
        if checkActivity || (!entry.runs.isEmpty && entry.activity.value == nil && entry.activityIssue == nil) {
            do {
                try entry.activity.update("repos/\(name)/activity?per_page=10", using: client)
                entry.lastPushStamp = stamp
                entry.activityIssue = nil
            } catch GitHubError.denied {
                entry.activity = GitHubPage()
                entry.activityIssue = "Can’t read pushes for \(name)."
            } catch GitHubError.response {
                entry.activityIssue = "Couldn’t read activity for \(name)."
            }
        }
        try entry.updateCommit(name, now: now, using: client)
        entry.checkedRuns = now
        cache[name] = entry
    }

    private func feed(now: Date) -> GitHubFeed {
        let activities = cache.compactMap { name, entry -> GitHubActivity? in
            guard entry.push != nil || !entry.runs.isEmpty else { return nil }
            return GitHubActivity(id: name, push: entry.push, runs: entry.runs, commit: entry.commit)
        }.sorted { left, right in
            if left.active != right.active { return left.active }
            if left.latest != right.latest { return left.latest > right.latest }
            return left.id < right.id
        }
        let issue = cache.values.compactMap { $0.activityIssue ?? $0.actionsIssue }.sorted().first
        return GitHubFeed(owner: owner, repositories: activities, issue: issue,
                          needsFollowUp: cache.values.contains { $0.needsFollowUp(at: now) })
    }
}
