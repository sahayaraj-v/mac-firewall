import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var appState: AppState
    let onMinimizeToMenuBar: () -> Void

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 250)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ExtensionStatusBadge(
                    status: appState.extensionManager.status,
                    isFirewallEnabled: appState.isFirewallEnabled
                )

                Toggle(isOn: $appState.isFirewallEnabled) {
                    Label(
                        appState.isFirewallEnabled ? "Firewall On" : "Firewall Off",
                        systemImage: appState.isFirewallEnabled ? "shield.lefthalf.filled" : "shield.slash"
                    )
                }
                .toggleStyle(.switch)
                .help("Toggle Firewall Protection")

                Button {
                    onMinimizeToMenuBar()
                } label: {
                    Label("Minimize to Menu Bar", systemImage: "menubar.arrow.up.rectangle")
                }
                .help("Hide window and keep monitoring in the menu bar (⇧⌘M)")
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(SidebarSection.allCases, selection: $appState.selectedSection) { section in
                NavigationLink(value: section) {
                    HStack {
                        Label(section.title, systemImage: section.systemImage)
                        Spacer()
                        if section == .applications && appState.blockedAppsCount > 0 {
                            Text("\(appState.blockedAppsCount)")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.red.opacity(0.18)))
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Live Traffic")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                }

                HStack {
                    Label(
                        ByteFormatter.speedString(fromBytesPerSecond: appState.currentDownloadSpeed),
                        systemImage: "arrow.down"
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.blue)
                    Spacer()
                    Label(
                        ByteFormatter.speedString(fromBytesPerSecond: appState.currentUploadSpeed),
                        systemImage: "arrow.up"
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.green)
                }

                HStack {
                    Text("Today")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(ByteFormatter.string(fromByteCount: appState.todayTotalBytes))
                        .font(.caption2.monospacedDigit().weight(.medium))
                }
            }
            .padding(12)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch appState.selectedSection {
        case .overview:
            DashboardView()
        case .applications:
            ApplicationsListView()
        case .history:
            UsageHistoryView()
        case .rules:
            FirewallRulesView()
        case .activityLog:
            ActivityLogView()
        case .settings:
            SettingsView()
        }
    }
}
