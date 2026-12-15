import Foundation
import Testing
@testable import Claudio

@Suite struct CodexClientTests {
    private func stub(_ replies: String, timeout: TimeInterval = 2) throws -> CodexClient {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let script = root.appending(path: "codex")
        let server = """
        #!/bin/sh
        set -eu
        [ "$*" = 'app-server --stdio' ]
        IFS= read -r request
        case "$request" in *'"initialize"'*) ;; *) exit 1 ;; esac
        printf '%s\\n' '{"id":0,"result":{"userAgent":"test"}}'
        IFS= read -r notice
        case "$notice" in *'"initialized"'*) ;; *) exit 1 ;; esac
        IFS= read -r request
        case "$request" in *rateLimits*read*) ;; *) exit 1 ;; esac
        \(replies)
        """
        try LocalFiles.write(Data(server.utf8), to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return CodexClient(executable: script, timeout: timeout)
    }

    @Test func handlesOutOfOrderRepliesAndNotifications() throws {
        let today = TokenLineParser.day(from: Date(), calendar: .current)
        let client = try stub("""
        IFS= read -r stats
        case "$stats" in *usage*read*) ;; *) exit 1 ;; esac
        IFS= read -r threads
        case "$threads" in *currentAccountOnly*true*) ;; *) exit 1 ;; esac
        cat <<'END'
        {"method":"account/rateLimits/updated","params":{}}
        {"id":3,"result":{"data":[{"id":"123","cwd":"/src/project","model":"model-X","updatedAt":1234,\
        "gitInfo":{"branch":"work"},"status":{"type":"idle"},"preview":"private"}]}}
        {"id":44,"result":{}}
        {"id":2,"result":{"summary":{"lifetimeTokens":1200},"dailyUsageBuckets":[{"startDate":"\(today)","tokens":45}]}}
        {"id":1,"result":{"rateLimits":{"primary":{"usedPercent":28,"windowDurationMins":300}}}}
        END
        """)
        let result = try client.fetch(includeActivity: true)
        #expect(result.windows.first?.utilization == 28)
        #expect(result.tokens?.today == 45)
        #expect(result.tokens?.lifetime == 1200)
        #expect(result.sessions.first?.projectName == "project")
        #expect(result.sessions.first?.gitBranch == "work")
        #expect(result.sessions.first?.active == false)
        #expect(result.activityError == nil)
    }

    @Test func activityFailureDoesNotDiscardLimits() throws {
        let client = try stub("""
        IFS= read -r stats
        IFS= read -r threads
        echo '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":35}}}}'
        echo '{"id":2,"error":{"code":-1,"message":"private"}}'
        echo '{"id":3,"result":{"data":[]}}'
        """)
        let result = try client.fetch(includeActivity: true)
        #expect(result.windows.first?.utilization == 35)
        #expect(result.activityError != nil)
        #expect(result.activityError?.contains("private") == false)
    }

    @Test func signedOutReturnsActionableError() throws {
        let client = try stub("""
        echo '{"id":1,"error":{"code":-32600,"message":"codex account authentication required to read rate limits"}}'
        """)
        #expect(throws: UsageError.signedOut) { try client.fetch(includeActivity: false) }
    }

    @Test func rateLimited() throws {
        let client = try stub("""
        echo '{"id":1,"error":{"code":-32001,"message":"HTTP 429"}}'
        """)
        #expect(throws: UsageError.rateLimited) { try client.fetch(includeActivity: false) }
    }

    @Test func timesOutOnPartialLine() throws {
        let client = try stub("printf '{'; IFS= read -r stalled", timeout: 0.3)
        #expect(throws: UsageError.timeout) { try client.fetch(includeActivity: false) }
    }

    @Test func passesNoAmbientCredentials() {
        let environment = CodexClient.launchEnvironment()
        #expect(environment["OPENAI_API_KEY"] == nil)
        #expect(environment["ANTHROPIC_API_KEY"] == nil)
        #expect(environment["GITHUB_TOKEN"] == nil)
        #expect(environment["NODE_OPTIONS"] == nil)
    }

    @Test func installedCLIWithEmptyHome() throws {
        guard let executable = CodexClient.locate() else { return }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try LocalFiles.prepare(root)
        var client = CodexClient(executable: executable)
        client.environment["CODEX_HOME"] = root.path
        client.environment["HOME"] = root.path
        client.environment["CFFIXED_USER_HOME"] = root.path
        #expect(throws: UsageError.signedOut) { try client.fetch(includeActivity: false) }
    }
}
