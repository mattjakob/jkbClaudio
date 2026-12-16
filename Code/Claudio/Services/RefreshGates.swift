import Foundation

/// Persist Codex backoff across launches. Claude status updates are local.
struct RefreshGates: Sendable {
    /// UserDefaults is documented thread-safe; it just lacks a Sendable
    /// annotation in the SDK.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let now: @Sendable () -> Date

    private static let rateLimitKey = "codex.gates.rateLimitedUntil"
    private static let transientUntilKey = "codex.gates.transientBlockedUntil"
    private static let transientCountKey = "codex.gates.transientFailureCount"

    private static let defaultRateLimitCooldown: TimeInterval = 300
    private static let transientBase: TimeInterval = 300
    private static let transientCap: TimeInterval = 21_600

    init(defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    // MARK: - 429 gate

    func recordRateLimit(retryAfterHeader: String?) {
        let interval = Self.parseRetryAfter(retryAfterHeader, now: now())
        defaults.set(now().addingTimeInterval(interval).timeIntervalSince1970,
                     forKey: Self.rateLimitKey)
    }

    /// Non-nil while the 429 cooldown is in the future.
    func rateLimitedUntil() -> Date? {
        let timestamp = defaults.double(forKey: Self.rateLimitKey)
        guard timestamp > 0 else { return nil }
        let until = Date(timeIntervalSince1970: timestamp)
        return until > now() ? until : nil
    }

    func clearRateLimit() {
        defaults.removeObject(forKey: Self.rateLimitKey)
    }

    /// Retry-After per RFC 9110: delta-seconds or HTTP-date. Defaults to
    /// 300 s when absent or unparseable.
    static func parseRetryAfter(_ value: String?, now: Date) -> TimeInterval {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            return defaultRateLimitCooldown
        }
        if let seconds = TimeInterval(value), seconds > 0 {
            return seconds
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: value), date > now {
            return date.timeIntervalSince(now)
        }
        return defaultRateLimitCooldown
    }

    /// Transient failure: exponential backoff 5 min doubling to 6 h cap.
    @discardableResult
    func recordTransientFailure() -> Date {
        let count = defaults.integer(forKey: Self.transientCountKey) + 1
        defaults.set(count, forKey: Self.transientCountKey)
        let interval = min(Self.transientBase * pow(2, Double(count - 1)), Self.transientCap)
        let until = now().addingTimeInterval(interval)
        defaults.set(until.timeIntervalSince1970, forKey: Self.transientUntilKey)
        return until
    }

    func transientBlockedUntil() -> Date? {
        let timestamp = defaults.double(forKey: Self.transientUntilKey)
        guard timestamp > 0 else { return nil }
        let until = Date(timeIntervalSince1970: timestamp)
        return until > now() ? until : nil
    }

    /// Cleared on any successful refresh or credential change.
    func clearFailures() {
        defaults.removeObject(forKey: Self.transientUntilKey)
        defaults.removeObject(forKey: Self.transientCountKey)
    }
}
