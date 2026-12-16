import Foundation

enum GitHubScope: Equatable, Sendable {
    case owned
    case publicOwner(String)
    case selected([String])

    static let selectionLimit = 8

    static func parse(_ input: String) throws -> Self {
        let names = input.components(separatedBy: .init(charactersIn: ", \n\t"))
            .filter { !$0.isEmpty }
        guard !names.isEmpty else { return .owned }
        if names.count == 1, let name = names.first, name.hasPrefix("@") {
            let login = String(name.dropFirst())
            guard isLogin(login) else { throw GitHubError.invalidLogin }
            return .publicOwner(login)
        }
        var selected: [String] = []
        for name in names {
            guard isRepository(name) else { throw GitHubError.invalidName }
            if !selected.contains(where: { $0.lowercased() == name.lowercased() }) {
                selected.append(name)
            }
        }
        guard selected.count <= selectionLimit else { throw GitHubError.tooMany }
        return .selected(selected)
    }

    static func isLogin(_ name: String) -> Bool {
        name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9-]{0,38}/) != nil
    }

    static func isRepository(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1] != ".", parts[1] != ".." else { return false }
        return isLogin(String(parts[0]))
            && parts[1].wholeMatch(of: /[a-zA-Z0-9_.-]{1,100}/) != nil
    }

    var text: String {
        switch self {
        case .owned: ""
        case .publicOwner(let login): "@\(login)"
        case .selected(let names): names.joined(separator: ", ")
        }
    }
}

struct GitHubRepository: Decodable, Sendable {
    let fullName: String
    let pushedAt: Date?
    let archived: Bool
    let disabled: Bool
}

struct GitHubPush: Decodable, Sendable {
    let activityType: String
    let timestamp: Date
    let ref: String
    let after: String

    var isPush: Bool {
        ["push", "force_push", "pr_merge", "merge_queue_merge", "branch_creation"].contains(activityType)
            && GitHubCommit.isValidSHA(after)
    }

    var branch: String {
        let prefix = "refs/heads/"
        return ref.hasPrefix(prefix) ? String(ref.dropFirst(prefix.count)) : ref
    }

    var eventName: String {
        switch activityType {
        case "branch_creation": "Create \(branch)"
        case "pr_merge", "merge_queue_merge": "Merge into \(branch)"
        case "force_push": "Force push to \(branch)"
        default: "Push to \(branch)"
        }
    }
}

struct GitHubCommit: Decodable, Sendable {
    let sha: String
    let title: String?

    static func isValidSHA(_ value: String) -> Bool {
        [40, 64].contains(value.count) && value.allSatisfy(\.isHexDigit) && value.contains { $0 != "0" }
    }

    private enum CodingKeys: String, CodingKey { case sha, id, message }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // The Git database calls this field "sha", Actions calls it "id".
        sha = try fields.decodeIfPresent(String.self, forKey: .sha) ?? fields.decode(String.self, forKey: .id)
        let message = try fields.decodeIfPresent(String.self, forKey: .message)
        title = message?.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(maxSplits: 1, whereSeparator: \.isNewline).first.map { String($0.prefix(256)) }
    }
}

enum RunState: String, Sendable {
    case running = "Running"
    case queued = "Queued"
    case waiting = "Waiting"
    case success = "Passed"
    case failure = "Failed"
    case cancelled = "Cancelled"
    case skipped = "Skipped"
    case timedOut = "Timed out"
    case actionRequired = "Needs action"
    case neutral = "Neutral"
    case unknown = "Unknown"

    var active: Bool { self == .running || self == .queued || self == .waiting }
    var failed: Bool { self == .failure || self == .timedOut || self == .actionRequired }

    var summary: String {
        if self == .success { return "Done" }
        if failed { return "Error" }
        return rawValue
    }
}

struct GitHubRun: Decodable, Identifiable, Sendable {
    struct Page: Decodable, Sendable {
        let workflowRuns: [GitHubRun]
    }

    let id: Int
    let workflowId: Int
    let name: String?
    let headBranch: String?
    let status: String
    let conclusion: String?
    let updatedAt: Date
    var headCommit: GitHubCommit?

    var state: RunState {
        switch status {
        case "in_progress": return .running
        case "queued", "requested", "pending": return .queued
        case "waiting": return .waiting
        case "completed":
            switch conclusion {
            case "success": return .success
            case "failure", "startup_failure": return .failure
            case "cancelled", "stale": return .cancelled
            case "timed_out": return .timedOut
            case "action_required": return .actionRequired
            case "skipped": return .skipped
            case "neutral": return .neutral
            default: return .unknown
            }
        default: return .unknown
        }
    }

    var title: String { name ?? "Run #\(id)" }
}

enum GitHubEvent: Sendable {
    case commit(GitHubPush)
    case action(GitHubRun)

    var name: String {
        switch self {
        case .commit(let push): push.eventName
        case .action(let run): run.title
        }
    }

    var date: Date {
        switch self {
        case .commit(let push): push.timestamp
        case .action(let run): run.updatedAt
        }
    }

    var state: RunState {
        switch self {
        case .commit: .success
        case .action(let run): run.state
        }
    }
}

struct GitHubActivity: Identifiable, Sendable {
    let id: String
    let push: GitHubPush?
    let runs: [GitHubRun]
    let commit: GitHubCommit?
    let latestEvent: GitHubEvent?

    var active: Bool { runs.contains { $0.state.active } }
    var latest: Date { latestEvent?.date ?? .distantPast }

    init(id: String, push: GitHubPush?, runs: [GitHubRun], commit: GitHubCommit? = nil) {
        self.id = id
        self.push = push
        let newest = runs.max { $0.updatedAt < $1.updatedAt }
        if let newest, newest.updatedAt >= (push?.timestamp ?? .distantPast) {
            latestEvent = .action(newest)
        } else {
            latestEvent = push.map(GitHubEvent.commit)
        }
        self.commit = push == nil ? newest?.headCommit : commit
        // An overlapping run must not hide a still-running job. For completed
        // runs, keep the latest result for each workflow.
        var seen = Set<Int>()
        self.runs = runs.sorted { $0.updatedAt > $1.updatedAt }
            .filter { seen.insert($0.workflowId).inserted || $0.state.active }
            .sorted { $0.state.active && !$1.state.active }
    }
}

struct GitHubFeed: Sendable {
    var owner: String?
    var repositories: [GitHubActivity] = []
    var issue: String?
    var needsFollowUp = false

    var activeRunState: RunState? {
        var pending: RunState?
        for repository in repositories {
            for run in repository.runs where run.state.active {
                if run.state == .running { return .running }
                if pending == nil || run.state == .queued { pending = run.state }
            }
        }
        return pending
    }
}
