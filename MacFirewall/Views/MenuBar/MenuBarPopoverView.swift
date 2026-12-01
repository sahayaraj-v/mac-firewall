import Charts
import SwiftUI

struct MenuBarPopoverView: View {
    @EnvironmentObject private var appState: AppState
    let onOpenDashboard: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    private var topActiveApps: [AppTrafficSnapshot] {
        appState.apps
            .sorted { lhs, rhs in
                if lhs.totalSpeed != rhs.totalSpeed {
                    return lhs.totalSpeed > rhs.totalSpeed
                }
                return lhs.sessionTotalBytes > rhs.sessionTotalBytes
            }
            .prefix(6)
            .map { $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()

            ScrollView {
                VStack(spacing: 12) {
                    speedSummaryCards
                    liveSparkline
                    topAppsSection
                }
                .padding(14)
            }

            Divider()
            footerSection
        }
        .frame(width: 360, height: 480)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(appState.isFirewallEnabled ? Color.blue.opacity(0.16) : Color.orange.opacity(0.16))
                    .frame(width: 32, height: 32)
                Image(systemName: appState.isFirewallEnabled ? "shield.lefthalf.filled" : "shield.slash")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(appState.isFirewallEnabled ? .blue : .orange)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("MacFirewall")
                    .font(.headline)
                Text(appState.extensionManager.status.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Toggle("", isOn: $appState.isFirewallEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .help("Enable or Pause Firewall")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var speedSummaryCards: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Download", systemImage: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.blue)
                Text(ByteFormatter.speedString(fromBytesPerSecond: appState.currentDownloadSpeed))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("Today: \(ByteFormatter.string(fromByteCount: appState.todayTotalIn))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))

            VStack(alignment: .leading, spacing: 4) {
                Label("Upload", systemImage: "arrow.up.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Text(ByteFormatter.speedString(fromBytesPerSecond: appState.currentUploadSpeed))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("Today: \(ByteFormatter.string(fromByteCount: appState.todayTotalOut))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private var liveSparkline: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Live Throughput")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Chart(appState.liveThroughputHistory) { point in
                AreaMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Download", point.bytesInPerSecond)
                )
                .foregroundStyle(Color.blue.opacity(0.20))

                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Download", point.bytesInPerSecond)
                )
                .foregroundStyle(Color.blue)
                .lineStyle(StrokeStyle(lineWidth: 1.5))

                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Upload", point.bytesOutPerSecond)
                )
                .foregroundStyle(Color.green)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 56)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private var topAppsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Top Applications")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(appState.blockedAppsCount) blocked")
                    .font(.caption2)
                    .foregroundStyle(appState.blockedAppsCount > 0 ? .red : .secondary)
            }

            if topActiveApps.isEmpty {
                Text("Listening for network activity…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                VStack(spacing: 6) {
                    ForEach(topActiveApps) { item in
                        popoverAppRow(item)
                    }
                }
            }
        }
    }

    private func popoverAppRow(_ item: AppTrafficSnapshot) -> some View {
        let blocked = appState.isAppBlocked(item.app)

        return HStack(spacing: 8) {
            AppIconView(path: item.app.displayPath, isSystemApp: item.app.isSystemApp, size: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.app.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("↓ \(ByteFormatter.speedString(fromBytesPerSecond: item.bytesInPerSecond))")
                        .foregroundStyle(.blue)
                    Text("↑ \(ByteFormatter.speedString(fromBytesPerSecond: item.bytesOutPerSecond))")
                        .foregroundStyle(.green)
                }
                .font(.caption2.monospacedDigit())
            }

            Spacer()

            Button {
                appState.toggleBlock(for: item.app)
            } label: {
                Image(systemName: blocked ? "hand.raised.fill" : "checkmark.shield.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(blocked ? .red : .green)
            }
            .buttonStyle(.borderless)
            .help(blocked ? "Unblock \(item.app.name)" : "Block \(item.app.name)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var footerSection: some View {
        HStack {
            Button {
                onOpenDashboard()
            } label: {
                Label("Open Dashboard", systemImage: "macwindow")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Spacer()

            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")

            Button("Quit") {
                onQuit()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .font(.caption)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
