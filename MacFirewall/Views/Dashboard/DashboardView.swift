import Charts
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedApp: AppTrafficSnapshot?

    private var topApps: [AppTrafficSnapshot] {
        appState.apps
            .sorted { lhs, rhs in
                if lhs.totalSpeed != rhs.totalSpeed {
                    return lhs.totalSpeed > rhs.totalSpeed
                }
                return lhs.allTimeTotalBytes > rhs.allTimeTotalBytes
            }
            .prefix(8)
            .map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !appState.extensionManager.status.isHealthy {
                    extensionBanner
                }

                kpiGrid
                liveThroughputCard
                topAppsCard
            }
            .padding(20)
        }
        .navigationTitle("Overview")
        .sheet(item: $selectedApp) { snapshot in
            AppDetailSheet(snapshot: snapshot)
                .environmentObject(appState)
        }
    }

    private var extensionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: bannerIcon)
                .font(.title3)
                .foregroundStyle(bannerTint)

            VStack(alignment: .leading, spacing: 2) {
                Text(bannerTitle)
                    .font(.subheadline.weight(.semibold))
                Text(bannerDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            switch appState.extensionManager.status {
            case .notInstalled, .failed:
                Button("Activate Firewall Extension") {
                    appState.extensionManager.activateAndEnableFirewall()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(appState.extensionManager.isBusy)

            case .needsUserApproval:
                Button("Open Privacy & Security") {
                    appState.extensionManager.openPrivacyAndSecuritySettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            case .installedDisabled:
                Button("Enable Filter") {
                    appState.extensionManager.setFilterEnabled(true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            case .localDevMode:
                Button("Firewall Rules") {
                    appState.selectedSection = .rules
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

            default:
                EmptyView()
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(bannerTint.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(bannerTint.opacity(0.28), lineWidth: 1)
        )
    }

    private var bannerIcon: String {
        switch appState.extensionManager.status {
        case .needsUserApproval: return "lock.shield"
        case .localDevMode: return "wrench.and.screwdriver"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "shield.lefthalf.filled"
        }
    }

    private var bannerTint: Color {
        switch appState.extensionManager.status {
        case .failed: return .red
        case .localDevMode: return .orange
        default: return .blue
        }
    }

    private var bannerTitle: String {
        switch appState.extensionManager.status {
        case .localDevMode:
            return "Running in Local Dev Mode (Network Monitoring Active)"
        case .needsUserApproval:
            return "Approve MacFirewall System Extension in macOS Settings"
        case .installedDisabled:
            return "Network Filter Extension is Paused"
        case .failed(let msg):
            return "System Extension Error: \(msg)"
        default:
            return "Activate Kernel-Level Per-App Firewall"
        }
    }

    private var bannerDescription: String {
        switch appState.extensionManager.status {
        case .localDevMode:
            return "Live per-app bandwidth and SQLite history are running. To enforce kernel-level app blocking, sign with an Apple Developer Team using the MacFirewall scheme."
        case .needsUserApproval:
            return "Open System Settings → Privacy & Security and click Allow next to MacFirewall Network Filter."
        case .installedDisabled:
            return "Re-enable the content filter to enforce your Allow and Block rules."
        default:
            return "Live bandwidth monitoring is already active. Enable the NetworkExtension System Extension to block apps at the socket layer."
        }
    }

    private var kpiGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 200), spacing: 14)],
            spacing: 14
        ) {
            StatCardView(
                title: "Download Speed",
                value: ByteFormatter.speedString(fromBytesPerSecond: appState.currentDownloadSpeed),
                subtitle: "Today: \(ByteFormatter.string(fromByteCount: appState.todayTotalIn))",
                systemImage: "arrow.down.circle.fill",
                tint: .blue
            )
            StatCardView(
                title: "Upload Speed",
                value: ByteFormatter.speedString(fromBytesPerSecond: appState.currentUploadSpeed),
                subtitle: "Today: \(ByteFormatter.string(fromByteCount: appState.todayTotalOut))",
                systemImage: "arrow.up.circle.fill",
                tint: .green
            )
            StatCardView(
                title: "Total Today",
                value: ByteFormatter.string(fromByteCount: appState.todayTotalBytes),
                subtitle: "\(appState.activeAppsCount) active apps right now",
                systemImage: "network",
                tint: .purple
            )
            StatCardView(
                title: "Blocked Apps",
                value: "\(appState.blockedAppsCount)",
                subtitle: appState.defaultPolicy.shortName,
                systemImage: "hand.raised.fill",
                tint: appState.blockedAppsCount > 0 ? .red : .secondary
            )
        }
    }

    private var liveThroughputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Real-Time Network Throughput")
                        .font(.headline)
                    Text("Live aggregate download and upload rate across all applications")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 14) {
                    Label("Download", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.blue)
                    Label("Upload", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            Chart(appState.liveThroughputHistory) { point in
                AreaMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Download", point.bytesInPerSecond)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.blue.opacity(0.28), Color.blue.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Download", point.bytesInPerSecond)
                )
                .foregroundStyle(Color.blue)
                .lineStyle(StrokeStyle(lineWidth: 2))

                AreaMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Upload", point.bytesOutPerSecond)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.green.opacity(0.24), Color.green.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Upload", point.bytesOutPerSecond)
                )
                .foregroundStyle(Color.green)
                .lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let speed = value.as(Double.self) {
                            Text(ByteFormatter.speedString(fromBytesPerSecond: speed))
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisValueLabel(format: .dateTime.hour().minute().second())
                }
            }
            .frame(height: 200)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private var topAppsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Most Active Applications")
                    .font(.headline)
                Spacer()
                Button("View All Applications") {
                    appState.selectedSection = .applications
                }
                .buttonStyle(.link)
                .font(.subheadline)
            }

            if topApps.isEmpty {
                ContentUnavailableView(
                    "Monitoring Network Activity",
                    systemImage: "waveform.path.ecg",
                    description: Text("Waiting for the first per-application traffic sample from macOS…")
                )
                .frame(height: 150)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(topApps.enumerated()), id: \.element.id) { index, snapshot in
                        dashboardAppRow(snapshot)
                        if index < topApps.count - 1 {
                            Divider()
                                .padding(.leading, 46)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func dashboardAppRow(_ snapshot: AppTrafficSnapshot) -> some View {
        let blocked = appState.isAppBlocked(snapshot.app)

        return HStack(spacing: 12) {
            AppIconView(path: snapshot.app.displayPath, isSystemApp: snapshot.app.isSystemApp, size: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.app.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(snapshot.app.identifier)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 8) {
                    Text("↓ \(ByteFormatter.speedString(fromBytesPerSecond: snapshot.bytesInPerSecond))")
                        .foregroundStyle(.blue)
                    Text("↑ \(ByteFormatter.speedString(fromBytesPerSecond: snapshot.bytesOutPerSecond))")
                        .foregroundStyle(.green)
                }
                .font(.caption.monospacedDigit())

                Text("Total: \(ByteFormatter.string(fromByteCount: snapshot.allTimeTotalBytes))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 170, alignment: .trailing)

            Button {
                appState.toggleBlock(for: snapshot.app)
            } label: {
                Label(
                    blocked ? "Blocked" : "Allow",
                    systemImage: blocked ? "hand.raised.fill" : "checkmark.shield"
                )
                .font(.caption.weight(.medium))
                .frame(width: 82)
            }
            .buttonStyle(.bordered)
            .tint(blocked ? .red : .green)
            .controlSize(.small)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedApp = snapshot
        }
    }
}
