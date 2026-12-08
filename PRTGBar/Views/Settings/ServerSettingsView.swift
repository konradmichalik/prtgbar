import SwiftUI

struct ServerSettingsView: View {
    @EnvironmentObject var appState: AppState
    @State private var serverURL = ""
    @State private var apiKey = ""
    @State private var loadedAPIKey = ""
    @State private var connectionStatus: ConnectionStatus = .idle

    private enum ConnectionStatus {
        case idle, testing, success, failed
    }

    var body: some View {
        Form {
            Section("Server") {
                TextField("Server URL", text: $serverURL, prompt: Text("prtg.example.com"))
                    .onSubmit(applyChanges)
                SecureField("API Key", text: $apiKey, prompt: Text("API token from PRTG"))
                    .onSubmit(applyChanges)
                if ServerAddress(serverURL)?.scheme == "http" {
                    Text("This address uses http://. The API key is sent unencrypted.")
                        .font(.caption).foregroundStyle(.orange)
                }
                testRow
                if let error = appState.keychainError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                if connectionStatus == .failed, let error = appState.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Polling") {
                Picker("Poll interval", selection: $appState.refreshInterval) {
                    ForEach(SettingsMigration.allowedIntervals, id: \.self) { interval in
                        Text(Self.intervalLabel(interval)).tag(interval)
                    }
                }
                .onChange(of: appState.refreshInterval) { _, _ in appState.startPolling() }
            }
            Section("Security") {
                Toggle("Store the API key via the macOS security tool", isOn: Binding(
                    get: { appState.usesSecurityTool }, set: { appState.setUsesSecurityTool($0) }
                ))
                Text("No Keychain prompt after an update. Any app running under your user account can then read the API key "
                     + "without asking. Use the key of a read-only PRTG user.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Trust a self-signed certificate", isOn: $appState.acceptSelfSignedCerts)
                Text("Enable this if your PRTG server uses a self-signed certificate. "
                    + "You confirm its fingerprint once, then only that certificate is accepted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                certificateRows
            }
        }
        .formStyle(.grouped)
        .onAppear {
            serverURL = appState.serverURL
            apiKey = appState.apiKey
            loadedAPIKey = apiKey
        }
        .onChange(of: appState.keychainLocked) { _, locked in
            guard !locked, apiKey == loadedAPIKey else { return }
            apiKey = appState.apiKey
            loadedAPIKey = apiKey
        }
        .onDisappear(perform: applyChanges)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in applyChanges() }
        .onChange(of: serverURL) { _, _ in connectionStatus = .idle }
        .onChange(of: apiKey) { _, _ in connectionStatus = .idle }
        .onChange(of: appState.acceptSelfSignedCerts) { _, accepted in
            if !accepted { appState.forgetCertificate() }
        }
    }

    /// The field is empty while the Keychain is locked, so an unedited field must not clear the stored key.
    static func keyToApply(field: String, loaded: String, current: String) -> String {
        field == loaded ? current : field
    }

    private func applyChanges() {
        let key = Self.keyToApply(field: apiKey, loaded: loadedAPIKey, current: appState.apiKey)
        guard serverURL != appState.serverURL || key != appState.apiKey || appState.keychainError != nil else { return }
        appState.applyCredentials(serverURL: serverURL, apiKey: key)
    }

    @ViewBuilder
    private var certificateRows: some View {
        if appState.acceptSelfSignedCerts {
            if let fingerprint = appState.untrustedFingerprint {
                Text("Server certificate, SHA-256: \(CertificateFingerprint.display(fingerprint))")
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Button("Trust this certificate") {
                    // Commit the address first, a server change drops the old pin.
                    applyChanges()
                    appState.trustCertificate(fingerprint)
                    testConnection()
                }
            } else if !appState.pinnedCertificate.isEmpty {
                Text("Trusted certificate, SHA-256: \(CertificateFingerprint.display(appState.pinnedCertificate))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var testRow: some View {
        HStack {
            Button("Test Connection", action: testConnection)
                .disabled(serverURL.isEmpty || apiKey.isEmpty || connectionStatus == .testing)
            Spacer()
            switch connectionStatus {
            case .idle:
                EmptyView()
            case .testing:
                ProgressView().controlSize(.small)
            case .success:
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
            case .failed:
                Label("Failed", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
    }

    private static func intervalLabel(_ seconds: Double) -> String {
        seconds < 60 ? MenuText.count(Int(seconds), "second") : MenuText.count(Int(seconds) / 60, "minute")
    }

    private func testConnection() {
        connectionStatus = .testing
        let (testedURL, testedKey) = (serverURL, apiKey)
        Task {
            let success = await appState.testConnection(serverURL: testedURL, apiKey: testedKey)
            guard testedURL == serverURL, testedKey == apiKey else { return }
            connectionStatus = success ? .success : .failed
            if success {
                appState.applyCredentials(serverURL: testedURL, apiKey: testedKey)
            }
        }
    }
}
