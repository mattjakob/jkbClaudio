import Foundation
import Testing
@testable import Claudio

@Suite struct ClaudeSettingsTests {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let executable = URL(fileURLWithPath: "/Applications/Claudio's test.app/Contents/MacOS/Claudio")

    @Test func editOnlyStatusCommandAndRestoreThroughSymlink() throws {
        let target = root.appending(path: "shared-settings.json")
        let link = root.appending(path: "settings.json")
        let original = Data(#"""
        {
          "model": "default",
          "hooks": { "Stop": [ { "hooks": [ { "command": "other" } ] } ] },
          "statusLine": { "type": "command", "padding": 2, "command": "input=$(cat); printf '%s' \"$input\"" }
        }
        """#.utf8)
        try LocalFiles.write(original, to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let settings = ClaudeSettings(file: link, executable: executable)
        try settings.setConnected(true)
        let edited = try Data(contentsOf: link)
        let object = try #require(JSONSerialization.jsonObject(with: edited) as? [String: Any])
        let entry = try #require(object["statusLine"] as? [String: Any])
        #expect(entry["padding"] as? Int == 2)
        let command = try #require(entry["command"] as? String)
        #expect(command.contains("--claude-status"))
        #expect(command.contains(#"Claudio'\''s test.app"#))
        #expect(try execute(command, input: #"{"key":"$(echo hello)"}"#) == #"{"key":"$(echo hello)"}"#)
        try settings.setConnected(true)
        #expect(try Data(contentsOf: link) == edited)
        try settings.setConnected(false)
        #expect(try Data(contentsOf: target) == original)
        #expect(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
    }

    @Test(arguments: ["{}", "{\n  \"model\": \"x\"\n}"])
    func installsAndRemovesEntry(original: String) throws {
        let settings = ClaudeSettings(file: root, executable: executable)
        let data = Data(original.utf8)
        let edited = try settings.edit(data, connect: true)
        #expect(edited != data)
        #expect(try settings.edit(edited, connect: false) == data)
    }

    @Test func doesNotOverwriteModifiedOrUnknownSettings() throws {
        let settings = ClaudeSettings(file: root, executable: executable)
        let modified = Data(#"{"statusLine":{"type":"command","command":"new"}}"#.utf8)
        #expect(throws: ClaudeSettings.EditError.modified) { try settings.edit(modified, connect: false) }
        let invalid = Data(#"{"statusLine":{"type":"unknown"}}"#.utf8)
        #expect(throws: ClaudeSettings.EditError.invalid) { try settings.edit(invalid, connect: true) }
    }

    @Test func safelyCreatesAnAbsentSettingsFile() throws {
        try LocalFiles.prepare(root)
        let file = root.appending(path: "settings.json")
        let settings = ClaudeSettings(file: file, executable: executable)
        try settings.setConnected(true)
        let contents = try Data(contentsOf: file)
        #expect(throws: CocoaError.self) {
            try LocalFiles.write(Data("{}".utf8), to: file, createOnly: true)
        }
        #expect(try Data(contentsOf: file) == contents)
        try settings.setConnected(false)
        #expect(try Data(contentsOf: file) == Data("{}".utf8))
    }

    @Test func concurrentSettingsChangeIsNotOverwritten() throws {
        let file = root.appending(path: "settings.json")
        let current = Data(#"{"model":"new"}"#.utf8)
        try LocalFiles.write(current, to: file)
        #expect(throws: CocoaError.self) {
            try LocalFiles.write(Data("{}".utf8), to: file, replacing: Data(#"{"model":"old"}"#.utf8))
        }
        #expect(try Data(contentsOf: file) == current)
    }

    private func execute(_ command: String, input: String) throws -> String {
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return try #require(String(data: output, encoding: .utf8))
    }
}
