import Foundation

/// Only runs when the user connects or disconnects Claude in Settings.
/// Leave existing command text in the user's file, never in Claudio's defaults.
struct ClaudeSettings {
    enum EditError: LocalizedError {
        case invalid, conflict, modified, missing

        var errorDescription: String? {
            switch self {
            case .invalid: "Can’t safely edit this Claude settings file. Check its JSON and statusLine command."
            case .conflict: "Another copy of Claudio is configured. Disconnect it before changing the app path."
            case .modified: "The status line has changed. Review the Claudio command in Claude settings."
            case .missing: "Start Claude Code first to create its configuration directory."
            }
        }
    }

    let file: URL
    let executable: URL

    init(file: URL, executable: URL) {
        self.file = file.resolvingSymlinksInPath()
        self.executable = executable
    }

    private var helper: String {
        let path = executable.path.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(path)' --claude-status"
    }

    // Claude Code continues to run the original command itself. Even when
    // Claudio moves or is uninstalled, stdin still reaches the original.
    private var prefix: String {
        """
        __claudio_input=$(/bin/cat)
        printf '%s' "$__claudio_input" | \(helper) >/dev/null 2>&1
        printf '%s' "$__claudio_input" | (

        """
    }

    func setConnected(_ connect: Bool) throws {
        guard FileManager.default.fileExists(atPath: file.path) else {
            guard connect else { return }
            guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else {
                throw EditError.missing
            }
            let data = try edit(Data("{}".utf8), connect: true)
            try LocalFiles.write(data, to: file, createOnly: true)
            return
        }
        guard file.isRegularLocalFile else { throw EditError.invalid }
        let data = try Data(contentsOf: file)
        let updated = try edit(data, connect: connect)
        guard updated != data else { return }
        try LocalFiles.write(updated, to: file, replacing: data)
    }

    func edit(_ data: Data, connect: Bool) throws -> Data {
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var json = String(data: data, encoding: .utf8),
              let opening = json.firstIndex(of: "{") else { throw EditError.invalid }
        guard let original = object["statusLine"] else {
            guard connect else { return data }
            return try insertingEntry(in: json, after: opening, settings: object)
        }
        guard var entry = original as? [String: Any], entry["type"] as? String == "command",
              let current = entry["command"] as? String, !current.isEmpty else { throw EditError.invalid }
        let next: String
        if connect {
            if current == helper || current.hasPrefix(prefix) { return data }
            guard !current.contains("--claude-status") else { throw EditError.conflict }
            next = prefix + current + "\n)"
        } else if current == helper {
            guard entry.count == 2 else { throw EditError.modified }
            object.removeValue(forKey: "statusLine")
            return try removingEntry(in: json, expected: object)
        } else {
            guard current.hasPrefix(prefix), current.hasSuffix("\n)") else { throw EditError.modified }
            next = String(current.dropFirst(prefix.count).dropLast(2))
        }
        entry["command"] = next
        object["statusLine"] = entry
        json = try replacingCommand(in: json, current: current, next: next)
        return try verified(json, expected: object)
    }

    private func insertingEntry(in source: String, after opening: String.Index,
                                settings: [String: Any]) throws -> Data {
        var object = settings
        var json = source
        let entry = ["type": "command", "command": helper]
        let encoded = try JSONSerialization.data(withJSONObject: entry,
                                                  options: [.sortedKeys, .withoutEscapingSlashes])
        guard let value = String(data: encoded, encoding: .utf8) else { throw EditError.invalid }
        json.insert(contentsOf: "\n  \"statusLine\": \(value)\(object.isEmpty ? "" : ",")",
                    at: json.index(after: opening))
        object["statusLine"] = entry
        return try verified(json, expected: object)
    }

    // Update a single JSON string without reformatting unrelated settings.
    // Ambiguous matches fail closed. Verify the complete JSON before writing.
    private func replacingCommand(in json: String, current: String, next: String) throws -> String {
        let pattern = #""command"\s*:\s*("(?:[^"\\]|\\.)*")"#
        let regex = try NSRegularExpression(pattern: pattern)
        let matches = regex.matches(in: json, range: NSRange(json.startIndex..., in: json))
        let ranges = matches.compactMap { Range($0.range(at: 1), in: json) }.filter { range in
            (try? JSONDecoder().decode(String.self, from: Data(json[range].utf8))) == current
        }
        guard ranges.count == 1, let range = ranges.first else { throw EditError.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let encoded = try encoder.encode(next)
        guard let replacement = String(data: encoded, encoding: .utf8) else { throw EditError.invalid }
        return json.replacingCharacters(in: range, with: replacement)
    }

    private func removingEntry(in json: String, expected: [String: Any]) throws -> Data {
        let pattern = #"\s*"statusLine"\s*:\s*\{(?:[^"{}]|"(?:[^"\\]|\\.)*")*\},?"#
        guard let range = json.range(of: pattern, options: .regularExpression) else { throw EditError.modified }
        return try verified(json.replacingCharacters(in: range, with: ""), expected: expected)
    }

    private func verified(_ json: String, expected: [String: Any]) throws -> Data {
        let result = Data(json.utf8)
        guard let check = try JSONSerialization.jsonObject(with: result) as? NSDictionary,
              check.isEqual(to: expected) else { throw EditError.invalid }
        return result
    }
}
