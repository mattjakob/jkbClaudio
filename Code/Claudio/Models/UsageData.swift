import Foundation

enum Provider: String, CaseIterable, Identifiable, Sendable {
    case claude, codex

    var id: String { rawValue }
    var name: String { self == .claude ? "Claude" : "Codex" }
    var vendor: String { self == .claude ? "Anthropic" : "OpenAI" }
    var symbol: String { self == .claude ? "sun.max.fill" : "chevron.left.forwardslash.chevron.right" }
}

struct UsageWindow: Codable, Identifiable, Equatable, Sendable {
    static let fiveHours: TimeInterval = 5 * 3600
    static let week: TimeInterval = 7 * 86400

    let id: String
    let name: String
    let utilization: Double
    let resetsAt: Date?
    let duration: TimeInterval?

    init?(id: String, name: String, utilization: Double, reset: Double?, duration: TimeInterval?) {
        guard (0...100).contains(utilization) else { return nil }
        self.id = id
        self.name = name
        self.utilization = utilization
        self.resetsAt = reset.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        self.duration = duration.flatMap { $0 > 0 ? $0 : nil }
    }

    func isCurrent(at date: Date) -> Bool {
        guard let resetsAt else { return true }
        return resetsAt > date
    }

    var percent: String {
        (utilization / 100).formatted(.percent.precision(.fractionLength(0...1)))
    }

    func milestone(since previous: UsageWindow) -> Int? {
        guard id == previous.id, duration == previous.duration, resetsAt == previous.resetsAt else { return nil }
        let levels = duration == Self.week ? Array(stride(from: 10, through: 100, by: 10)) : [80, 90]
        return levels.last { previous.utilization < Double($0) && utilization >= Double($0) }
    }
}

struct UsageSnapshot: Sendable {
    let timestamp: Date
    let windows: [UsageWindow]
    var details: [String] = []
    var accountScope: String?
    var tokens: AccountTokens?
    var sessions: [SessionEntry] = []
    var activityError: String?
}

struct AccountTokens: Sendable {
    let today: Int?
    let lifetime: Int?
    let peakDay: Int?
}

enum UsageError: LocalizedError, Equatable {
    case waiting
    case malformed
    case missingCLI
    case launchFailed
    case signedOut
    case unavailable
    case timeout
    case rateLimited
    case service
    case backoff(Date)

    var errorDescription: String? {
        switch self {
        case .waiting: "Waiting for Claude Code. Start a terminal session and send a message to update limits."
        case .malformed: "Couldn’t read usage data. Check for updates to the provider’s app."
        case .missingCLI: "Install Codex CLI or the ChatGPT desktop app, then refresh."
        case .launchFailed: "Couldn’t start Codex. Check the CLI installation and permissions."
        case .signedOut: "Sign in with ChatGPT using codex login, then refresh."
        case .unavailable: "This account hasn’t reported any plan limits."
        case .timeout: "Codex took too long to respond. Try refreshing."
        case .rateLimited: "Codex is rate limited. Claudio will retry automatically."
        case .service: "Codex couldn’t fetch usage. Check your connection and sign-in."
        case .backoff(let date): "Next retry at \(date.formatted(date: .omitted, time: .shortened))."
        }
    }
}

extension ISO8601DateFormatter {
    nonisolated(unsafe) static let withFractionalSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) static let standard = ISO8601DateFormatter()
}
