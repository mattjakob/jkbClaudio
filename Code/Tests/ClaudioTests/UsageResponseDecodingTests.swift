import Foundation
import Testing
@testable import Claudio

@Suite struct UsageResponseDecodingTests {
    let date = Date(timeIntervalSince1970: 1_805_000_000)

    private func codex(_ json: String) throws -> UsageSnapshot {
        try JSONDecoder().decode(CodexUsage.self, from: Data(json.utf8)).snapshot(at: date)
    }

    @Test func distinctDurationsAndBuckets() throws {
        let json = """
        {"accountId":"account-A","rateLimits":{"limitId":"codex","planType":"plus",
          "primary":{"usedPercent":42,"windowDurationMins":15,"resetsAt":1805000060},
          "secondary":{"usedPercent":77,"windowDurationMins":10080}},
         "rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":42,"windowDurationMins":15,"resetsAt":1805000060},
          "secondary":{"usedPercent":77,"windowDurationMins":10080}},
          "extra":{"limitName":"Review","primary":{"usedPercent":24,"windowDurationMins":60}}}}
        """
        let snapshot = try codex(json)
        #expect(snapshot.accountScope != "account-A")
        #expect(snapshot.accountScope != nil)
        #expect(snapshot.windows.count == 3)
        #expect(snapshot.windows.map(\.duration) == [900, UsageWindow.week, 3600])
        #expect(snapshot.windows.map(\.utilization) == [42, 77, 24])
        #expect(snapshot.windows.first?.resetsAt == date.addingTimeInterval(60))
        #expect(snapshot.windows.last?.name.contains("Review") == true)
        #expect(snapshot.details == ["Plus"])
    }

    @Test func oneWindowWithoutDurationOrResetIsNotAFiveHourLimit() throws {
        let snapshot = try codex(#"{"rateLimits":{"primary":{"usedPercent":0},"secondary":null}}"#)
        #expect(snapshot.windows.count == 1)
        #expect(snapshot.windows.first?.duration == nil)
        #expect(snapshot.windows.first?.resetsAt == nil)
        #expect(snapshot.windows.first?.utilization == 0)
    }

    @Test func spendAndCredits() throws {
        let json = """
        {"rateLimits":{"individualLimit":{"unit":"usd","used":"3.40","limit":"10",
         "remainingPercent":66,"resetsAt":1805000060},"credits":{"unlimited":false,"balance":"15"}}}
        """
        let snapshot = try codex(json)
        #expect(snapshot.windows.first?.utilization == 34)
        #expect(snapshot.details == ["15 credits", "3.40 of 10 USD"])
        let unlimited = try codex(json.replacingOccurrences(of: #""10""#, with: #""unlimited""#))
        #expect(unlimited.windows.isEmpty)
        #expect(unlimited.details.contains("3.40 USD used · Uncapped"))
    }

    @Test func missingAndInvalidLimitsAreNotZero() {
        #expect(throws: UsageError.unavailable) { try codex(#"{"rateLimits":{}}"#) }
        #expect(throws: UsageError.unavailable) {
            try codex(#"{"rateLimits":{"primary":{"usedPercent":-5}}}"#)
        }
    }

    @Test func claudeStatusKeepsOnlyQuotaData() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "/status.json")
        let data = Data("""
        {"session_id":"private","cwd":"private","rate_limits":{
         "five_hour":{"used_percentage":23.5,"resets_at":1805000060},
         "seven_day":{"used_percentage":60,"resets_at":1805050000},
         "spend_limit":{"used_percentage":40,"limit_usd":10,"used_usd":4,"period":"monthly"}},
         "transcript_path":"private"}
        """.utf8)
        _ = try ClaudeStatus.capture(data, to: file)
        let snapshot = try ClaudeStatus.read(from: file)
        #expect(snapshot.windows.map(\.utilization) == [60, 23.5, 40])
        #expect(snapshot.windows[1].resetsAt == date.addingTimeInterval(60))
        #expect(snapshot.details.count == 1)
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("private"))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        // A status update before the first response has no limits.
        #expect(try ClaudeStatus.capture(Data("{}".utf8), to: file).isEmpty)
        #expect(try ClaudeStatus.read(from: file).timestamp == snapshot.timestamp)
    }

    @Test func missingClaudeStatusAsksForFirstResponse() {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        #expect(throws: UsageError.waiting) { try ClaudeStatus.read(from: missing) }
    }
}
