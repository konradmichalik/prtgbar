import Foundation

extension AppState {
    /// The server answering with an error still counts as reachable, so only transport failures reach this.
    /// `alertExtraChecks` is the wait before alerting, so the connection alert follows the same setting.
    func connectionFailed(_ reason: String) {
        let event = connectionWatch.recordFailure(
            threshold: alertExtraChecks + 1, isMuted: activeSnoozeEnd(now: Date()) != nil || !notifyOnDown
        )
        deliver(event, reason: reason)
    }

    func connectionSucceeded() {
        let event = connectionWatch.recordSuccess(isMuted: activeSnoozeEnd(now: Date()) != nil || !notifyOnRecovery)
        deliver(event, reason: "")
    }

    private func deliver(_ event: ConnectionWatch.Event?, reason: String) {
        guard let event, !DemoData.isEnabled else { return }
        let host = ServerAddress(serverURL)?.host ?? serverURL
        NotificationDispatcher.deliver(connection: event, host: host, reason: reason, soundEnabled: notificationSound)
    }
}
