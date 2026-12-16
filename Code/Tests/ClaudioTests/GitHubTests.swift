import Foundation
import Testing
@testable import Claudio

private struct StubGitHub: GitHubRequesting {
    let handler: @Sendable (String, String?) throws -> GitHubResponse

    func get(_ path: String, etag: String?) throws -> GitHubResponse {
        try handler(path, etag)
    }
}

private func reply(_ body: String, tag: String = "v1") throws -> GitHubResponse {
    let raw = "HTTP/2.0 200 OK\r\nEtag: \(tag)\r\n\r\n\(body)"
    return try GitHubResponse(data: Data(raw.utf8))
}

private func unchanged() throws -> GitHubResponse {
    try GitHubResponse(data: Data("HTTP/2.0 304 Not Modified\r\n\r\n".utf8))
}

private let pushSHA = String(repeating: "4a", count: 20)

private func activity(_ type: String, hash: String = pushSHA) -> String {
    """
    {"activity_type":"\(type)","timestamp":"2026-11-02T10:00:00Z","ref":"refs/heads/feat/chart","after":"\(hash)"}
    """
}

private func run(_ status: String, result: String = "null", identifier: Int = 20) -> String {
    """
    {"id":\(identifier),"workflow_id":88,"name":"Build","head_branch":"main","status":"\(status)",
     "conclusion":\(result),"updated_at":"2026-11-02T10:00:30Z",
     "head_commit":{"id":"\(pushSHA)","message":"Update dashboard\\n\\nDetails"}}
    """
}

@Suite struct GitHubRowTests {
    @Test func prefersNewestEventWhileStillTrackingAnOlderRun() {
        let stamp = Date()
        let push = GitHubPush(activityType: "push", timestamp: stamp, ref: "main", after: pushSHA)
        let running = GitHubRun(id: 1, workflowId: 2, name: "Test", headBranch: nil, status: "in_progress",
                                conclusion: nil, updatedAt: stamp.addingTimeInterval(-10))
        let recent = GitHubActivity(id: "me/project", push: push, runs: [running])
        #expect(recent.active)
        #expect(recent.latest == stamp)
        #expect(recent.latestEvent?.name == "Push to main")
        #expect(recent.latestEvent?.state.summary == "Done")
        let failed = GitHubRun(id: 2, workflowId: 3, name: "Build", headBranch: nil, status: "completed",
                               conclusion: "failure", updatedAt: stamp.addingTimeInterval(5))
        let updated = GitHubActivity(id: recent.id, push: push, runs: [running, failed])
        #expect(updated.active)
        #expect(updated.latest == failed.updatedAt)
        #expect(updated.latestEvent?.name == "Build")
        #expect(updated.latestEvent?.state.summary == "Error")
        let tied = GitHubActivity(id: recent.id, push: push, runs: [
            GitHubRun(id: 3, workflowId: 4, name: nil, headBranch: nil, status: "in_progress",
                      conclusion: nil, updatedAt: stamp)
        ])
        #expect(tied.latestEvent?.state.summary == "Running")
    }

    @Test func looksUpOnlyThePushedCommitAndCachesItsFirstLine() async throws {
        let secondSHA = String(repeating: "b8", count: 20)
        try await confirmation("One lookup per distinct push", expectedCount: 2) { requested in
            let client = StubGitHub { path, tag in
                if path.contains("/activity?") {
                    if tag == nil { return try reply("[\(activity("push"))]") }
                    if tag == "v1" { return try reply("[\(activity("push", hash: secondSHA))]", tag: "v2") }
                    return try unchanged()
                }
                if path.contains("/actions/") { return try reply("{\"workflow_runs\":[]}") }
                requested()
                let sha = path.hasSuffix(pushSHA) ? pushSHA : secondSHA
                #expect(path == "repos/me/project/git/commits/\(sha)")
                let title = sha == pushSHA ? "First change" : "Latest change"
                return try reply("""
                {"sha":"\(sha)","message":"\(title)\\r\\n\\r\\nMessage body"}
                """)
            }
            let service = GitHubService(client: client, scope: .selected(["me/project"]))
            let first = try await service.fetch(followUp: false)
            #expect(first.repositories.first?.commit?.title == "First change")
            #expect(first.repositories.first?.latestEvent?.state.summary == "Done")
            for _ in 0..<2 {
                let updated = try await service.fetch(followUp: false)
                #expect(updated.repositories.first?.commit?.title == "Latest change")
                #expect(updated.repositories.first?.commit?.sha == secondSHA)
            }
        }
    }

    @Test func unavailableTitleNeverShowsAnUnrelatedCommitOrHidesAnAction() async throws {
        let hash = String(repeating: "6c", count: 20)
        let client = StubGitHub { path, _ in
            if path.contains("/activity?") { return try reply("[\(activity("push", hash: hash))]") }
            if path.contains("/actions/") { return try reply("{\"workflow_runs\":[\(run("in_progress"))]}") }
            #expect(path == "repos/me/project/git/commits/\(hash)")
            throw GitHubError.denied
        }
        let result = try await GitHubService(client: client, scope: .selected(["me/project"])).fetch(followUp: false)
        let row = try #require(result.repositories.first)
        #expect(row.commit == nil)
        #expect(row.push?.after == hash)
        #expect(row.latestEvent?.state.summary == "Running")
        #expect(result.issue == nil)
    }
}

@Suite struct GitHubTests {
    @Test func repositoryInputIsStrictAndCaseInsensitive() throws {
        #expect(try GitHubScope.parse("  ") == .owned)
        #expect(try GitHubScope.parse("@developer") == .publicOwner("developer"))
        #expect(throws: GitHubError.invalidLogin) { try GitHubScope.parse("@../bad") }
        let scope = try GitHubScope.parse(" org/project, Org/Project \nuser/name.swift")
        #expect(scope == .selected(["org/project", "user/name.swift"]))
        for path in ["https://example.com/user/repo", "org/..", "../repo", "user/repo?x", "user/org/repo",
                     "org/-repo#tag", "-x/foo", "user/%2F", "{owner}/project"] {
            #expect(throws: GitHubError.invalidName) { try GitHubScope.parse(path) }
        }
        let excess = (0...GitHubScope.selectionLimit).map { "org/name\($0)" }.joined(separator: ",")
        #expect(throws: GitHubError.tooMany) { try GitHubScope.parse(excess) }
    }

    @Test func newRepositoryAndPushInvalidateAnOlderSurvey() async throws {
        let client = StubGitHub { path, tag in
            if path.hasPrefix("users/person/repos?type=owner") {
                let repo = tag == nil ? "old" : "new"
                return try reply("""
                [{"full_name":"person/\(repo)","pushed_at":"2026-11-02T10:00:00Z","archived":false,"disabled":false}]
                """)
            }
            if path.contains("/activity?") {
                return try reply("[\(activity("force_push"))]")
            }
            return try reply("{\"workflow_runs\":[]}")
        }
        let service = GitHubService(client: client, scope: .publicOwner("person"))
        let initial = try await service.fetch(followUp: false)
        #expect(initial.repositories.map(\.id) == ["person/old"])
        let refreshed = try await service.fetch(followUp: false)
        #expect(refreshed.repositories.map(\.id) == ["person/new"])
        #expect(refreshed.repositories.first?.latestEvent?.name == "Force push to feat/chart")
    }

    @Test func handlesPushArrivingAfterCatalogUpdate() async throws {
        let client = StubGitHub { path, tag in
            if path.hasPrefix("user/repos?") {
                return try reply("""
                [{"full_name":"me/repo","pushed_at":"2026-11-02T10:00:00Z","archived":false,"disabled":false}]
                """)
            }
            if path.contains("/activity?") {
                if tag == nil { return try reply("[]") }
                return try reply("[\(activity("push"))]")
            }
            return try reply("{\"workflow_runs\":[]}")
        }
        let service = GitHubService(client: client, scope: .owned)
        let now = try #require(ISO8601DateFormatter.standard.date(from: "2026-11-02T10:00:05Z"))
        let initial = try await service.fetch(followUp: false, now: now)
        #expect(initial.repositories.isEmpty)
        #expect(initial.needsFollowUp)
        let refreshed = try await service.fetch(followUp: true, now: now.addingTimeInterval(20))
        #expect(refreshed.repositories.first?.push?.branch == "feat/chart")
    }

    @Test func headersAndRateLimitsAreHandledBeforeDecoding() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let exhausted = "HTTP/2.0 403 Forbidden\r\nX-RateLimit-Remaining: 0\r\nx-ratelimit-reset: 1270\r\n\r\n"
        #expect(throws: GitHubError.limited(now.addingTimeInterval(270))) {
            try GitHubResponse(data: Data(exhausted.utf8), now: now)
        }
        let secondary = "HTTP/2.0 429 Too Many Requests\r\nretry-after: 195\r\n\r\n"
        #expect(throws: GitHubError.limited(now.addingTimeInterval(195))) {
            try GitHubResponse(data: Data(secondary.utf8), now: now)
        }
        #expect(throws: GitHubError.signIn) {
            try GitHubResponse(data: Data("HTTP/2.0 401 Unauthorized\r\n\r\n".utf8))
        }
        #expect(throws: GitHubError.denied) {
            try GitHubResponse(data: Data("HTTP/2.0 403 Forbidden\r\n\r\nprivate details".utf8))
        }
        #expect(throws: GitHubError.response) {
            try GitHubResponse(data: Data("invalid response".utf8))
        }
    }

    @Test func pushesSurviveUnchangedResponsesAndRunsRefreshIndependently() async throws {
        let client = StubGitHub { path, tag in
            if path.contains("/activity?") {
                if tag == "v1" { return try unchanged() }
                return try reply("[\(activity("branch_deletion")),\(activity("push"))]")
            }
            #expect(path.hasPrefix("repos/org/repo/actions/runs?"))
            switch tag {
            case "v1":
                return try reply("{\"workflow_runs\":[\(run("completed", result: "\"success\""))]}", tag: "v2")
            case "v2":
                return try unchanged()
            default:
                return try reply("{\"workflow_runs\":[\(run("in_progress"))]}")
            }
        }
        let service = GitHubService(client: client, scope: .selected(["org/repo"]))
        let first = try await service.fetch(followUp: false)
        #expect(first.activeRunState == .running)
        #expect(first.repositories.first?.push?.branch == "feat/chart")
        #expect(first.repositories.first?.commit?.title == "Update dashboard")
        #expect(first.repositories.first?.latestEvent?.state.summary == "Running")
        let second = try await service.fetch(followUp: true)
        #expect(second.activeRunState == nil)
        #expect(second.repositories.first?.runs.first?.state == .success)
        #expect(second.repositories.first?.latestEvent?.state.summary == "Done")
        let third = try await service.fetch(followUp: false)
        #expect(third.repositories.first?.push?.branch == "feat/chart")
        #expect(third.repositories.first?.runs.first?.state == .success)
    }

    @Test func failureAndOverlappingActiveRunRemainVisible() async throws {
        let client = StubGitHub { path, _ in
            if path.contains("/activity?") { return try reply("[]") }
            let failed = run("completed", result: "\"failure\"")
            return try reply("{\"workflow_runs\":[\(failed),\(run("queued", identifier: 9))]}")
        }
        let service = GitHubService(client: client, scope: .selected(["org/repo"]))
        let result = try await service.fetch(followUp: false)
        #expect(result.activeRunState == .queued)
        #expect(result.repositories.first?.runs.map(\.state) == [.queued, .failure])
        #expect(result.repositories.first?.push == nil)
        #expect(result.repositories.first?.commit?.title == "Update dashboard")
        #expect(result.repositories.first?.latestEvent?.state.summary == "Error")
    }

    @Test @MainActor func menuIconPrioritizesRunningWorkflowsAndReturnsToUsage() throws {
        let window = try #require(UsageWindow(id: "weekly", name: "Weekly", utilization: 56,
                                             reset: nil, duration: UsageWindow.week))
        let queued = GitHubRun(id: 1, workflowId: 1, name: "Test", headBranch: nil,
                               status: "queued", conclusion: nil, updatedAt: Date())
        let running = GitHubRun(id: 2, workflowId: 2, name: "Build", headBranch: nil,
                                status: "in_progress", conclusion: nil, updatedAt: Date())
        var feed = GitHubFeed()
        let idle = MenuBarLabel(window: window, action: nil).icon
        feed.repositories.append(GitHubActivity(id: "owner/a", push: nil, runs: [queued]))
        #expect(MenuBarLabel(window: window, action: feed.activeRunState).icon == "clock")
        feed.repositories.append(GitHubActivity(id: "owner/b", push: nil, runs: [running]))
        let menu = MenuBarLabel(window: window, action: feed.activeRunState)
        #expect(menu.icon == "play.circle.fill")
        #expect(menu.window?.utilization == 56)
        #expect(MenuBarLabel(window: nil, action: feed.activeRunState).icon == "play.circle.fill")
        feed.repositories = []
        #expect(MenuBarLabel(window: window, action: feed.activeRunState).icon == idle)
    }

    @Test func deniedActionsDoNotDiscardPushAndActiveRepoComesFirst() async throws {
        let client = StubGitHub { path, _ in
            if path.contains("/activity?") { return try reply("[\(activity("pr_merge"))]") }
            if path.contains("/private/") { throw GitHubError.denied }
            return try reply("{\"workflow_runs\":[\(run("in_progress"))]}")
        }
        let service = GitHubService(client: client, scope: .selected(["me/private", "me/public"]))
        let result = try await service.fetch(followUp: false)
        #expect(result.repositories.map(\.id) == ["me/public", "me/private"])
        #expect(result.repositories.last?.latestEvent?.name == "Merge into feat/chart")
        #expect(result.issue?.contains("me/private") == true)
    }

    @Test func unchangedCatalogStillFindsScheduledWorkflowsOutsideRecentRepos() async throws {
        let client = StubGitHub { path, tag in
            if path.hasPrefix("user/repos?") {
                #expect(path.contains("affiliation=owner"))
                if tag == "v1" { return try unchanged() }
                let entries = (1...9).map { index in
                    """
                    {"full_name":"sample/name\(index)","pushed_at":"2026-10-21T12:00:00Z",
                    "archived":\(index == 8),"disabled":false}
                    """
                }
                return try reply("[\(entries.joined(separator: ","))]")
            }
            #expect(!path.contains("/name8/"))
            if path.contains("/activity?") {
                #expect(tag == nil)
                return try reply("[\(activity("push"))]")
            }
            if path.contains("/name9/") { return try reply("{\"workflow_runs\":[\(run("waiting"))]}") }
            return try reply("{\"workflow_runs\":[]}")
        }
        let service = GitHubService(client: client, scope: .owned)
        let first = try await service.fetch(followUp: false)
        #expect(first.owner == "sample")
        #expect(first.activeRunState == nil)
        let second = try await service.fetch(followUp: false)
        #expect(second.repositories.first?.id == "sample/name9")
        #expect(second.activeRunState == .waiting)
    }

    @Test @MainActor func selectionAndRefreshPolicy() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let monitor = GitHubMonitor(defaults: defaults)
        monitor.start()
        monitor.opened()
        monitor.refresh()
        #expect(!monitor.enabled)
        #expect(!monitor.isLoading)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        monitor.connect(using: url, repositories: "org/repo")
        monitor.stop()
        let restored = GitHubMonitor(defaults: defaults)
        #expect(restored.scope == .selected(["org/repo"]))
        restored.connect(using: url, repositories: "invalid")
        #expect(restored.setupError != nil)
        #expect(restored.scope == .selected(["org/repo"]))
        restored.disconnect()
        #expect(GitHubMonitor(defaults: defaults).enabled == false)
        let active = GitHubMonitor.timing(recent: true, following: true, constrained: false, failures: 0, surveyAge: 10)
        let idle = GitHubMonitor.timing(recent: false, following: false, constrained: false, failures: 0, surveyAge: 10)
        let power = GitHubMonitor.timing(recent: true, following: false, constrained: true, failures: 0, surveyAge: 10)
        #expect(active.followUp && active.delay < idle.delay)
        #expect(!power.followUp && power.delay > idle.delay)
    }

    @Test func clientUsesReadOnlyGhAndBoundsPartialResponses() throws {
        let script = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "/gh")
        let content = """
        #!/bin/sh
        set -eu
        [ "$1" = 'api' ]
        [ "$3" = 'github.com' ]
        [ "$5" = 'GET' ]
        [ "$6" = '--include' ]
        case "$*" in
          *If-None-Match*) printf 'HTTP/2.0 304 Not Modified\\r\\n\\r\\n'; exit 1 ;;
          *) printf 'HTTP/2'; exec /bin/sleep 5 ;;
        esac
        """
        try LocalFiles.write(Data(content.utf8), to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let client = GitHubClient(executable: script, timeout: 0.5)
        #expect(try client.get("user/repos", etag: "v1").status == 304)
        #expect(throws: GitHubError.timeout) { try client.get("user/repos", etag: nil) }
        #expect(GitHubClient.environment["GH_TOKEN"] == nil)
        #expect(GitHubClient.environment["GITHUB_TOKEN"] == nil)
        #expect(GitHubClient.environment["GITHUB_ADMIN_TOKEN"] == nil)
    }
}
