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
            && [40, 64].contains(after.count) && after.allSatisfy(\.isHexDigit)
            && after.contains(where: { $0 != "0" })
    }

    var branch: String {
        let prefix = "refs/heads/"
        return ref.hasPrefix(prefix) ? String(ref.dropFirst(prefix.count)) : ref
    }

    var verb: String {
        switch activityType {
        case "branch_creation": "Created"
        case "pr_merge", "merge_queue_merge": "Merged"
        case "force_push": "Force pushed"
        default: "Pushed"
        }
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

struct GitHubActivity: Identifiable, Sendable {
    let id: String
    let push: GitHubPush?
    let runs: [GitHubRun]

    var active: Bool { runs.contains { $0.state.active } }
    var latest: Date {
        max(push?.timestamp ?? .distantPast, runs.map(\.updatedAt).max() ?? .distantPast)
    }

    init(id: String, push: GitHubPush?, runs: [GitHubRun]) {
        self.id = id
        self.push = push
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
