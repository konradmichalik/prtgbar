import Foundation

/// Counts consecutive failed polls so a lost connection is announced once, and its return only if it was.
struct ConnectionWatch: Equatable, Sendable {
    enum Event: Equatable, Sendable {
        case lost(failures: Int)
        case restored
    }

    private(set) var failures = 0
    private var announced = false

    /// Muting (snooze or disabled notifications) defers the announcement instead of dropping it.
    mutating func recordFailure(threshold: Int, isMuted: Bool) -> Event? {
        failures += 1
        guard failures >= threshold, !announced, !isMuted else { return nil }
        announced = true
        return .lost(failures: failures)
    }

    mutating func recordSuccess(isMuted: Bool) -> Event? {
        defer {
            failures = 0
            announced = false
        }
        return announced && !isMuted ? .restored : nil
    }
}
