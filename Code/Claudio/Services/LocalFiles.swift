import Foundation

enum LocalFiles {
    static let root = URL.applicationSupportDirectory.appending(path: "Claudio", directoryHint: .isDirectory)
    static let status = root.appending(path: "Status/claude.json")
    static var claudeDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude", directoryHint: .isDirectory)
    }

    static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    /// Create a private inode before writing any bytes. Rename in the same directory
    /// to make the replacement atomic, including when the settings file is a symlink.
    static func write(_ data: Data, to file: URL, replacing expected: Data? = nil, createOnly: Bool = false) throws {
        let directory = file.deletingLastPathComponent()
        try prepare(directory)
        let temporary = directory.appending(path: ".\(UUID().uuidString)")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try handle.write(contentsOf: data)
        try handle.close()
        if let expected {
            guard try Data(contentsOf: file) == expected else { throw CocoaError(.fileWriteFileExists) }
        }
        if createOnly {
            guard renamex_np(temporary.path, file.path, UInt32(RENAME_EXCL)) == 0 else {
                throw CocoaError(.fileWriteFileExists)
            }
        } else if rename(temporary.path, file.path) != 0 {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

extension URL {
    var isRegularLocalFile: Bool {
        guard let info = try? resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return info.isRegularFile == true && info.isSymbolicLink == false
    }
}
