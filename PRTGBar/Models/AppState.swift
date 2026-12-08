import SwiftUI
import Combine
import UserNotifications
import os

/// Separate from AppState, so an open menu can show the spinner without being rebuilt.
@MainActor
final class RefreshActivity: ObservableObject {
    @Published fileprivate(set) var isRefreshing = false
}

@MainActor
final class AppState: ObservableObject {

    // MARK: - Published State

    @Published var treeNodes: [TreeNode] = []
    @Published var lastError: String?
    /// Fingerprint of the certificate the last connection test rejected, offered to the user for review.
    @Published var untrustedFingerprint: String?
    @Published var actionError: String?
    @Published var lastUpdated: Date?
    @Published private(set) var menuModel = MenuModel.make(MenuModel.Input())

    let activity = RefreshActivity()
    let history = StatusHistory(fileURL: DemoData.isEnabled ? nil : StatusHistory.defaultFileURL)

    // MARK: - Settings (persisted)

    @AppStorage("serverURL") var serverURL = ""
    @AppStorage("refreshInterval") var refreshInterval: Double = 60
    @AppStorage("notificationSound") var notificationSound = true
    @AppStorage("notifyOnDown") var notifyOnDown = true
    @AppStorage("notifyOnWarning") var notifyOnWarning = false
    @AppStorage("showBadgeCount") var showBadgeCount = true
    @AppStorage("acceptSelfSignedCerts") var acceptSelfSignedCerts = false
    @AppStorage("pinnedCertificate") var pinnedCertificate = ""
    @AppStorage("showWarningIndicator") var showWarningIndicator = false
    @AppStorage("problemSort") var problemSort = ProblemSort.newestFirst.rawValue
    @AppStorage("projectLevel") var projectLevel = 1
    @AppStorage("showHistory") var showHistory = true
    @AppStorage("notifyOnRecovery") var notifyOnRecovery = true
    @AppStorage("alertExtraChecks") var alertExtraChecks = 1
    @AppStorage("combineAlerts") var combineAlerts = CombineMode.perDevice.rawValue
    @AppStorage("muteFlapping") var muteFlapping = true
    @AppStorage("skipAcknowledgedAndPaused") var skipAcknowledgedAndPaused = true
    @AppStorage("reminderInterval") var reminderInterval: Double = 0
    @AppStorage("snoozedUntil") var snoozedUntil: Double = 0

    // MARK: - API Key (Keychain)

    /// Set when the last save to the Keychain failed. The key then only lives in memory until the app quits.
    @Published var keychainError: String?
    var cachedAPIKey: String?
    /// The key exists but a read would need the user, so the menu offers to unlock instead of asking at launch.
    @Published var keychainLocked = false

    // MARK: - Lifecycle

    func onLaunch() {
        SettingsMigration.run(.standard)
        do {
            try history.load()
        } catch {
            Logger.history.error("Loading status history failed: \(error.localizedDescription)")
        }
        if DemoData.isEnabled {
            loadDemoData()
            return
        }
        if notifyOnDown || notifyOnWarning || notifyOnRecovery {
            requestNotificationPermission()
        }
        scheduleSnoozeEnd()
        startPolling()
    }

    private func loadDemoData() {
        treeNodes = DemoData.buildTree()
        problemTimestamps = DemoData.problemTimestamps
        lastUpdated = Date()
        DemoData.seedHistory(history, now: Date())
        recordHistory(sensorStates(in: treeNodes))
        updateMenuModel()
    }

    // MARK: - Polling

    private var timerCancellable: AnyCancellable?
    private var refreshTask: Task<Void, Never>?
    private var snoozeEndTask: Task<Void, Never>?
    private var activeServerURL: String?
    /// Bumped on a server change so a fetch still running for the old server is discarded.
    private var serverGeneration = 0
    private var alertEngine = AlertEngine()
    var connectionWatch = ConnectionWatch()
    private(set) var problemTimestamps: [Int: Date] = [:]

    func startPolling() {
        stopPolling()
        resetIfServerChanged()
        updateMenuModel()
        guard !serverURL.isEmpty, !apiKey.isEmpty else { return }

        Task { await refresh() }

        timerCancellable = Timer.publish(every: refreshInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.refresh() }
            }
    }

    func stopPolling() {
        timerCancellable?.cancel()
        timerCancellable = nil
    }

    /// Alert state, problem times and history are keyed by object id, and another server reuses those ids.
    private func resetIfServerChanged() {
        defer { activeServerURL = serverURL }
        guard let activeServerURL, !ServerAddress.areSame(activeServerURL, serverURL) else { return }
        serverGeneration += 1
        refreshTask = nil
        activity.isRefreshing = false
        alertEngine = AlertEngine()
        connectionWatch = ConnectionWatch()
        problemTimestamps = [:]
        history.removeAll()
        history.saveIfNeeded(now: Date())
        treeNodes = []
        lastUpdated = nil
        lastError = nil
    }

    /// Called once the user commits the Server tab, never per keystroke, so no half-typed host receives the token.
    func applyCredentials(serverURL: String, apiKey: String) {
        if !ServerAddress.areSame(serverURL, self.serverURL) {
            pinnedCertificate = ""
            untrustedFingerprint = nil
        }
        if serverURL != self.serverURL { self.serverURL = serverURL }
        if apiKey != self.apiKey || keychainError != nil {
            self.apiKey = apiKey
            // A fetch still running with the old key must not answer for the new one.
            serverGeneration += 1
            refreshTask = nil
            activity.isRefreshing = false
        }
        startPolling()
    }

    func refresh() async {
        guard !DemoData.isEnabled, !serverURL.isEmpty, !apiKey.isEmpty else { return }
        // One fetch at a time, so an older response can never reach AlertEngine after a newer one.
        if let running = refreshTask { return await running.value }
        let task = Task { await fetchAndApply() }
        refreshTask = task
        activity.isRefreshing = true
        await task.value
        if refreshTask == task {
            refreshTask = nil
            activity.isRefreshing = false
        }
    }

    private func fetchAndApply() async {
        let generation = serverGeneration
        lastError = nil

        do {
            await pinLegacyCertificateIfNeeded()
            let trust = tlsTrust
            let objects = try await Task.detached { [serverURL, apiKey] in
                try await PrtgClient.fetchObjects(
                    serverURL: serverURL, token: apiKey, trust: trust
                )
            }.value
            guard generation == serverGeneration else { return }
            apply(objects)
            connectionSucceeded()
        } catch {
            guard generation == serverGeneration else { return }
            lastError = error.localizedDescription
            noteCertificateError(error)
            if case PrtgClientError.networkError = error {
                connectionFailed(error.localizedDescription)
            } else {
                connectionSucceeded()
            }
        }

        updateMenuModel()
    }

    private func apply(_ objects: [PrtgObject]) {
        let tree = TreeBuilder.buildTree(from: objects)

        updateProblemTimestamps(objects: objects)
        deliverAlerts(for: tree)
        recordHistory(sensorStates(in: tree))

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            treeNodes = tree
            lastUpdated = Date()
            lastError = nil
            actionError = nil
        }
    }

    func testConnection(serverURL: String, apiKey: String) async -> Bool {
        untrustedFingerprint = nil
        do {
            let trust = tlsTrust
            return try await Task.detached {
                try await PrtgClient.testConnection(
                    serverURL: serverURL, token: apiKey, trust: trust
                )
            }.value
        } catch {
            lastError = error.localizedDescription
            noteCertificateError(error)
            return false
        }
    }

    // MARK: - Write Actions

    func acknowledge(ids: [Int], message: String?) async {
        await performWrite { serverURL, apiKey, trust in
            try await PrtgClient.acknowledgeAlarm(
                objectIds: ids, message: message,
                serverURL: serverURL, token: apiKey, trust: trust
            )
        }
    }

    func pause(id: Int, minutes: Int?) async {
        await performWrite { serverURL, apiKey, trust in
            try await PrtgClient.pauseObject(
                objectId: id, minutes: minutes,
                serverURL: serverURL, token: apiKey, trust: trust
            )
        }
    }

    /// Failures surface through `actionError`, not `lastError`, so a read-only key does not look like an unreachable server.
    private func performWrite(_ write: @escaping @Sendable (String, String, TLSTrust) async throws -> Void) async {
        guard !DemoData.isEnabled else { return }
        do {
            let trust = tlsTrust
            try await Task.detached { [serverURL, apiKey] in
                try await write(serverURL, apiKey, trust)
            }.value
            actionError = nil
            // A fetch already in flight may predate the write, so wait for it and fetch again.
            if let running = refreshTask {
                await running.value
                if refreshTask == running { refreshTask = nil }
            }
            await refresh()
        } catch {
            actionError = error.localizedDescription
            noteCertificateError(error)
            updateMenuModel()
        }
    }

    // MARK: - Menu

    func snooze(until date: Date?) {
        snoozedUntil = date?.timeIntervalSince1970 ?? 0
        scheduleSnoozeEnd()
        updateMenuModel()
    }

    /// The status item shows the snooze, so it has to update when the snooze runs out on its own.
    private func scheduleSnoozeEnd() {
        snoozeEndTask?.cancel()
        snoozeEndTask = nil
        guard let end = activeSnoozeEnd(now: Date()) else { return }
        snoozeEndTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            self?.updateMenuModel()
        }
    }

    func updateMenuModel(now: Date = Date()) {
        // Reading the key updates `keychainLocked`, so it has to run before the flag is read below.
        let hasAPIKey = DemoData.isEnabled || !apiKey.isEmpty
        menuModel = MenuModel.make(MenuModel.Input(
            roots: treeNodes,
            timestamps: problemTimestamps,
            sort: ProblemSort(rawValue: problemSort) ?? .newestFirst,
            projectLevel: projectLevel,
            serverURL: DemoData.isEnabled ? DemoData.serverURL : serverURL,
            hasAPIKey: hasAPIKey,
            keychainLocked: keychainLocked,
            lastUpdated: lastUpdated,
            error: lastError,
            actionError: actionError,
            snoozedUntil: activeSnoozeEnd(now: now),
            showHistory: showHistory
        ))
    }

    private func recordHistory(_ states: [Int: SensorStatus]) {
        let now = Date()
        history.record(states, at: now)
        history.saveIfNeeded(now: now)
    }

    func onTerminate() {
        do {
            try history.save()
        } catch {
            Logger.history.error("Saving status history failed: \(error.localizedDescription)")
        }
    }

    private func sensorStates(in nodes: [TreeNode]) -> [Int: SensorStatus] {
        nodes.reduce(into: [:]) { states, node in
            if node.kind == .sensor { states[node.id] = node.status }
            states.merge(sensorStates(in: node.children)) { first, _ in first }
        }
    }

    // MARK: - Notifications

    func requestNotificationPermission() {
        Task {
            try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    private func updateProblemTimestamps(objects: [PrtgObject]) {
        var timestamps = problemTimestamps
        for sensor in objects where sensor.kind == .sensor {
            guard let status = sensor.status else { continue }
            if SensorStatus.problemStatuses.contains(status) {
                if timestamps[sensor.id] == nil { timestamps[sensor.id] = Date() }
            } else {
                timestamps.removeValue(forKey: sensor.id)
            }
        }
        problemTimestamps = timestamps
    }

    private func makeAlertConfig(now: Date) -> AlertConfig {
        var config = AlertConfig()
        config.alertOnDown = notifyOnDown
        config.alertOnWarning = notifyOnWarning
        config.alertOnRecovery = notifyOnRecovery
        config.extraChecks = alertExtraChecks
        config.combine = CombineMode(rawValue: combineAlerts) ?? .perDevice
        config.muteFlapping = muteFlapping
        config.skipAcknowledgedAndPaused = skipAcknowledgedAndPaused
        config.reminderInterval = reminderInterval > 0 ? reminderInterval : nil
        config.snoozedUntil = activeSnoozeEnd(now: now)
        return config
    }

    private func deliverAlerts(for tree: [TreeNode]) {
        guard !DemoData.isEnabled else { return }
        let now = Date()
        alertEngine.config = makeAlertConfig(now: now)
        let alerts = alertEngine.process(SensorSnapshot.collect(in: tree, projectLevel: projectLevel), at: now)
        NotificationDispatcher.deliver(
            alerts, soundEnabled: notificationSound, server: NotificationDispatcher.serverKey(serverURL))
    }
}
