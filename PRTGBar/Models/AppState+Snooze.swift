import Foundation

extension AppState {
    func activeSnoozeEnd(now: Date) -> Date? {
        let end = Date(timeIntervalSince1970: snoozedUntil)
        return snoozedUntil > 0 && end > now ? end : nil
    }
}
