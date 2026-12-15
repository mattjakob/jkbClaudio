import Foundation

actor UsageService {
    private let gates = RefreshGates()

    func fetch(provider: Provider, executable: URL?, includeActivity: Bool,
               manual: Bool) throws -> UsageSnapshot {
        try Task.checkCancellation()
        if provider == .claude {
            return try ClaudeStatus.read()
        }
        guard let executable else { throw UsageError.missingCLI }
        if let until = gates.rateLimitedUntil() { throw UsageError.backoff(until) }
        if !manual, let until = gates.transientBlockedUntil() { throw UsageError.backoff(until) }
        do {
            let snapshot = try CodexClient(executable: executable).fetch(includeActivity: includeActivity)
            gates.clearRateLimit()
            gates.clearFailures()
            return snapshot
        } catch UsageError.rateLimited {
            // The app-server error does not carry HTTP headers.
            gates.recordRateLimit(retryAfterHeader: nil)
            throw UsageError.rateLimited
        } catch let error as UsageError {
            if error == .service || error == .timeout { gates.recordTransientFailure() }
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            gates.recordTransientFailure()
            throw UsageError.malformed
        }
    }
}

/// A rename into the dedicated status directory wakes Claudio without polling
/// the Claude config directory or opening a network listener.
final class ClaudeStatusObserver {
    private let source: DispatchSourceFileSystemObject

    init(onChange: @escaping @MainActor @Sendable () -> Void) throws {
        let directory = LocalFiles.status.deletingLastPathComponent()
        try LocalFiles.prepare(directory)
        let descriptor = open(directory.path, O_EVTONLY | O_DIRECTORY)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoPermission) }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: .write, queue: .main
        )
        source.setEventHandler { MainActor.assumeIsolated { onChange() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit { source.cancel() }
}
