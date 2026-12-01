import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showClearHistoryConfirmation = false

    var body: some View {
        Form {
            generalSection
            monitoringSection
            storageSection
            systemExtensionSection
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .confirmationDialog(
            "Clear All Network Usage History?",
            isPresented: $showClearHistoryConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) {
                appState.clearUsageHistory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes all historical bandwidth samples from the local SQLite database. Your firewall rules will be preserved.")
        }
    }

    private var generalSection: some View {
        Section("General & Menu Bar") {
            Toggle(
                "Launch MacFirewall at Login",
                isOn: Binding(
                    get: { appState.launchAtLogin.isEnabled },
                    set: { appState.launchAtLogin.setEnabled($0) }
                )
            )

            if let error = appState.launchAtLogin.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Toggle("Start Minimized to Menu Bar", isOn: $appState.startMinimizedToMenuBar)

            Picker("Menu Bar Display", selection: $appState.menuBarDisplayMode) {
                ForEach(MenuBarDisplayMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
        }
    }

    private var monitoringSection: some View {
        Section("Network Monitoring") {
            Picker("Sampling Interval", selection: $appState.samplingIntervalSeconds) {
                Text("1 second (High Detail)").tag(1)
                Text("2 seconds (Recommended)").tag(2)
                Text("5 seconds (Low CPU)").tag(5)
            }

            Toggle("Group Helper Processes Under Parent App", isOn: $appState.groupHelperProcesses)
            Text("Combines browser tabs, WebKit networking, and Electron helpers under their main application.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var storageSection: some View {
        Section("Usage History & Storage") {
            Picker("Keep Usage History For", selection: $appState.retentionDays) {
                Text("7 Days").tag(7)
                Text("30 Days").tag(30)
                Text("90 Days").tag(90)
                Text("365 Days").tag(365)
            }

            LabeledContent("Database Location") {
                Text(appState.database.databasePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            LabeledContent("Database Size") {
                Text(ByteFormatter.string(fromByteCount: appState.database.databaseFileSizeBytes()))
                    .monospacedDigit()
            }

            HStack {
                Button("Export All-Time CSV…") {
                    appState.exportHistoryCSV(range: .allTime)
                }

                Spacer()

                Button("Clear Usage History…", role: .destructive) {
                    showClearHistoryConfirmation = true
                }
            }
        }
    }

    private var systemExtensionSection: some View {
        Section("Firewall System Extension") {
            LabeledContent("Status") {
                Text(appState.extensionManager.status.title)
                    .foregroundStyle(appState.extensionManager.status.isHealthy ? .green : .secondary)
            }

            LabeledContent("Extension Bundle ID") {
                Text(FirewallIPCConstants.extensionBundleIdentifier())
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            LabeledContent("IPC Connection") {
                Text(appState.isExtensionConnected ? "Connected" : "Not Connected")
                    .foregroundStyle(appState.isExtensionConnected ? .green : .secondary)
            }

            HStack(spacing: 10) {
                Button("Activate / Reinstall Extension") {
                    appState.extensionManager.activateAndEnableFirewall()
                }
                .disabled(appState.extensionManager.isLocalDevBuild || appState.extensionManager.isBusy)

                Button("Open Privacy & Security") {
                    appState.extensionManager.openPrivacyAndSecuritySettings()
                }

                Spacer()

                Button("Uninstall Extension", role: .destructive) {
                    appState.extensionManager.deactivateExtension()
                }
                .disabled(appState.extensionManager.isLocalDevBuild || appState.extensionManager.isBusy)
            }
        }
    }
}
