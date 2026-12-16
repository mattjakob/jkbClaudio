import CryptoKit
import Foundation

/// Stable v2 account/rateLimits/read response. Durations describe the
/// windows. The ordinal alone does not imply either five hours or a week.
struct CodexUsage: Decodable, Sendable {
    struct Window: Decodable, Sendable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Double?

        func usage(bucket: String, label: String?, position: String) -> UsageWindow? {
            let minutes = windowDurationMins.flatMap { $0 > 0 ? $0 : nil }
            let duration = minutes.map { Double($0) * 60 }
            let period: String
            if duration == UsageWindow.week {
                period = "Weekly"
            } else if let minutes {
                period = Duration.seconds(Double(minutes) * 60).formatted(
                    .units(allowed: [.days, .hours, .minutes], width: .abbreviated)
                )
            } else {
                period = position.capitalized
            }
            let name = [label, period].compactMap { $0 }.joined(separator: " · ")
            return UsageWindow(id: "\(bucket)/\(position)/\(minutes.map(String.init) ?? "")", name: name,
                               utilization: usedPercent, reset: resetsAt, duration: duration)
        }
    }

    struct Bucket: Decodable, Sendable {
        let limitId: String?
        let limitName: String?
        let primary: Window?
        let secondary: Window?
        let planType: String?
        let credits: Credits?
        let individualLimit: Spend?
    }

    struct Credits: Decodable, Sendable {
        let unlimited: Bool
        let balance: String?
    }

    struct Spend: Decodable, Sendable {
        let used: String
        let limit: String
        let unit: String?
        let remainingPercent: Double
        let resetsAt: Double
    }

    let accountId: String?
    let ordinaryUsageAllowed: Bool?
    let rateLimits: Bucket
    let rateLimitsByLimitId: [String: Bucket]?

    private var accountDetails: [String] {
        var details: [String] = []
        if ordinaryUsageAllowed == false { details.append("Included usage unavailable") }
        if let plan = rateLimits.planType {
            details.append(plan.replacingOccurrences(of: "_", with: " ").capitalized)
        }
        if let credits = rateLimits.credits {
            if credits.unlimited {
                details.append("Unlimited credits")
            } else if let balance = credits.balance {
                details.append("\(balance) credits")
            }
        }
        return details
    }

    func snapshot(at date: Date) throws -> UsageSnapshot {
        var windows: [UsageWindow] = []
        var details = accountDetails
        let mainID = rateLimits.limitId ?? "codex"
        var buckets = rateLimitsByLimitId ?? [:]
        if buckets[mainID] == nil { buckets[mainID] = rateLimits }
        for key in [mainID] + buckets.keys.filter({ $0 != mainID }).sorted() {
            guard let bucket = buckets[key] else { continue }
            let label = key == mainID ? nil : bucket.limitName ?? key
            let primary = bucket.primary?.usage(bucket: key, label: label, position: "primary")
            let secondary = bucket.secondary?.usage(bucket: key, label: label, position: "secondary")
            windows.append(contentsOf: [primary, secondary].compactMap { $0 })
            if let spend = bucket.individualLimit {
                let unit = spend.unit == "usd" ? "USD" : "credits"
                let name = label.map { "\($0) spend" } ?? "Spend limit"
                if spend.limit == "unlimited" {
                    details.append("\(spend.used) \(unit) used · Uncapped")
                } else {
                    details.append("\(spend.used) of \(spend.limit) \(unit)")
                    if let window = UsageWindow(id: "\(key)/spend", name: name,
                                                utilization: 100 - spend.remainingPercent,
                                                reset: spend.resetsAt, duration: nil) {
                        windows.append(window)
                    }
                }
            }
        }
        guard !windows.isEmpty || rateLimits.individualLimit != nil || rateLimits.credits?.balance != nil
              || rateLimits.credits?.unlimited == true || ordinaryUsageAllowed == false else {
            throw UsageError.unavailable
        }
        let scope = accountId.map { Data(SHA256.hash(data: Data($0.utf8))).base64EncodedString() }
        return UsageSnapshot(timestamp: date, windows: windows, details: details, accountScope: scope)
    }
}

struct CodexActivity: Decodable, Sendable {
    struct Summary: Decodable, Sendable {
        let lifetimeTokens: Int?
        let peakDailyTokens: Int?
    }

    struct Day: Decodable, Sendable {
        let startDate: String
        let tokens: Int
    }

    let summary: Summary
    let dailyUsageBuckets: [Day]?

    func tokens(at date: Date) -> AccountTokens {
        let today = TokenLineParser.day(from: date, calendar: .current)
        return AccountTokens(today: dailyUsageBuckets?.first { $0.startDate == today }?.tokens,
                             lifetime: summary.lifetimeTokens, peakDay: summary.peakDailyTokens)
    }
}

struct CodexThreads: Decodable, Sendable {
    struct Thread: Decodable, Sendable {
        let id: String
        let cwd: String
        let updatedAt: Double
        let model: String?
        let gitInfo: GitInfo?
        let status: Status
    }

    struct GitInfo: Decodable, Sendable { let branch: String? }
    struct Status: Decodable, Sendable { let type: String }

    let data: [Thread]

    var sessions: [SessionEntry] {
        data.prefix(5).map { thread in
            SessionEntry(id: thread.id, projectName: URL(fileURLWithPath: thread.cwd).lastPathComponent,
                         updatedAt: Date(timeIntervalSince1970: thread.updatedAt),
                         model: thread.model, gitBranch: thread.gitInfo?.branch,
                         active: thread.status.type == "active")
        }
    }
}
