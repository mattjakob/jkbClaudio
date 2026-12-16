import Foundation

struct TokenCounts: Equatable, Codable, Sendable {
    var input = 0
    var output = 0
    var cacheCreate = 0
    var cacheRead = 0

    var total: Int { input + output + cacheCreate + cacheRead }

    mutating func add(_ other: TokenCounts) {
        input += other.input
        output += other.output
        cacheCreate += other.cacheCreate
        cacheRead += other.cacheRead
    }
}

struct TokenUsageSnapshot: Equatable, Sendable {
    let today: [String: TokenCounts]
    let todayTotal: TokenCounts

    static let empty = TokenUsageSnapshot(today: [:], todayTotal: TokenCounts())
}

struct ParsedTokenUsage: Equatable, Codable, Sendable {
    let dedupKey: String
    let model: String
    let day: String
    let counts: TokenCounts
}

/// Parses one transcript JSONL line. Lines are only JSON-decoded after the
/// byte-level `quickFilter` matches, keeping full-directory scans cheap.
enum TokenLineParser {
    private static let typeMarker = Data(#""type":"assistant""#.utf8)
    private static let usageMarker = Data(#""usage""#.utf8)
    static let maxLineBytes = 512 * 1024

    static func quickFilter(_ line: Data) -> Bool {
        line.count <= maxLineBytes
            && line.range(of: typeMarker) != nil
            && line.range(of: usageMarker) != nil
    }

    private struct Line: Decodable {
        let type: String?
        let timestamp: String?
        let requestId: String?
        let message: Message?
    }

    private struct Message: Decodable {
        let id: String?
        let model: String?
        let usage: Usage?
    }

    private struct Usage: Decodable {
        let inputTokens: Int?
        let outputTokens: Int?
        let cacheCreationInputTokens: Int?
        let cacheReadInputTokens: Int?
    }

    static func parse(_ line: Data, calendar: Calendar) -> ParsedTokenUsage? {
        guard quickFilter(line) else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let decoded = try? decoder.decode(Line.self, from: line),
              decoded.type == "assistant",
              let message = decoded.message,
              let model = message.model,
              let usage = message.usage,
              let timestamp = decoded.timestamp else { return nil }

        let date = ISO8601DateFormatter.withFractionalSeconds.date(from: timestamp)
            ?? ISO8601DateFormatter.standard.date(from: timestamp)
        guard let date else { return nil }

        // Claude Code emits synthetic assistant lines (model "<synthetic>")
        // with zero usage; they are not API calls.
        guard model != "<synthetic>" else { return nil }

        // Streaming chunks of one API call share message.id + requestId;
        // the caller overwrites by key so the final cumulative chunk wins.
        let dedupKey: String
        if message.id != nil || decoded.requestId != nil {
            dedupKey = "\(message.id ?? "-")|\(decoded.requestId ?? "-")"
        } else {
            dedupKey = "line|\(UUID().uuidString)"
        }

        return ParsedTokenUsage(
            dedupKey: dedupKey,
            model: model,
            day: day(from: date, calendar: calendar),
            counts: TokenCounts(
                input: usage.inputTokens ?? 0,
                output: usage.outputTokens ?? 0,
                cacheCreate: usage.cacheCreationInputTokens ?? 0,
                cacheRead: usage.cacheReadInputTokens ?? 0
            )
        )
    }

    static func day(from date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// Integer percentage shares of `values` that always sum to exactly 100,
/// via largest-remainder rounding. Empty or all-zero input returns zeros.
func percentageShares(_ values: [Int]) -> [Int] {
    let total = values.reduce(0, +)
    guard total > 0 else { return values.map { _ in 0 } }

    let exact = values.map { Double($0) * 100 / Double(total) }
    var shares = exact.map { Int($0) }
    var remainder = 100 - shares.reduce(0, +)

    let byRemainder = exact.indices.sorted {
        (exact[$0] - exact[$0].rounded(.down)) > (exact[$1] - exact[$1].rounded(.down))
    }
    for index in byRemainder where remainder > 0 {
        shares[index] += 1
        remainder -= 1
    }
    return shares
}

func compactTokens(_ count: Int) -> String {
    switch count {
    case ..<1000: return "\(count)"
    case ..<1_000_000: return String(format: "%.1fK", Double(count) / 1000)
    default: return String(format: "%.1fM", Double(count) / 1_000_000)
    }
}
