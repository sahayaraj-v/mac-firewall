import Charts
import SwiftUI

struct UsageHistoryView: View {
    @EnvironmentObject private var appState: AppState

    private var totalDownload: UInt64 {
        appState.historyBuckets.reduce(0) { $0 &+ $1.bytesIn }
    }

    private var totalUpload: UInt64 {
        appState.historyBuckets.reduce(0) { $0 &+ $1.bytesOut }
    }

    private var combinedTotal: UInt64 {
        totalDownload &+ totalUpload
    }

    private var peakBucketBytes: UInt64 {
        appState.historyBuckets.map(\.totalBytes).max() ?? 0
    }

    private var maxSummaryBytes: UInt64 {
        max(1, appState.historyAppSummaries.first?.totalBytes ?? 1)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                controlsBar
                summaryCards
                timelineChartCard
                appBreakdownCard
            }
            .padding(20)
        }
        .navigationTitle("Usage History")
        .onAppear {
            appState.refreshHistory()
        }
        .onChange(of: appState.selectedHistoryRange) { _, _ in
            appState.refreshHistory()
        }
        .onChange(of: appState.selectedHistoryAppID) { _, _ in
            appState.refreshHistory()
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 12) {
            Picker("Time Range", selection: $appState.selectedHistoryRange) {
                ForEach(HistoryTimeRange.allCases) { range in
                    Text(range.shortTitle).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 260)

            Picker("Application", selection: $appState.selectedHistoryAppID) {
                Text("All Applications").tag(Optional<String>.none)
                Divider()
                ForEach(appState.historyAppSummaries) { summary in
                    Text(summary.appName).tag(Optional<String>.some(summary.appIdentifier))
                }
            }
            .frame(maxWidth: 260)

            Spacer()

            Button {
                appState.refreshHistory()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }

            Button {
                appState.exportHistoryCSV(range: appState.selectedHistoryRange)
            } label: {
                Label("Export CSV", systemImage: "square.and.arrow.up")
            }
        }
    }

    private var summaryCards: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 190), spacing: 14)],
            spacing: 14
        ) {
            StatCardView(
                title: "Downloaded",
                value: ByteFormatter.string(fromByteCount: totalDownload),
                subtitle: appState.selectedHistoryRange.displayName,
                systemImage: "arrow.down.circle.fill",
                tint: .blue
            )
            StatCardView(
                title: "Uploaded",
                value: ByteFormatter.string(fromByteCount: totalUpload),
                subtitle: appState.selectedHistoryRange.displayName,
                systemImage: "arrow.up.circle.fill",
                tint: .green
            )
            StatCardView(
                title: "Combined Traffic",
                value: ByteFormatter.string(fromByteCount: combinedTotal),
                subtitle: "\(appState.historyAppSummaries.count) applications recorded",
                systemImage: "chart.bar.fill",
                tint: .purple
            )
            StatCardView(
                title: "Peak Interval",
                value: ByteFormatter.string(fromByteCount: peakBucketBytes),
                subtitle: "Highest single bucket",
                systemImage: "bolt.fill",
                tint: .orange
            )
        }
    }

    private var timelineChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Traffic Over Time")
                        .font(.headline)
                    Text(
                        appState.selectedHistoryAppID == nil
                            ? "Aggregate network usage across all apps"
                            : "Filtered to selected application"
                    )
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

            if appState.historyBuckets.isEmpty {
                ContentUnavailableView(
                    "No Usage History Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("MacFirewall continuously records per-application usage into its local SQLite database.")
                )
                .frame(height: 220)
            } else {
                Chart(appState.historyBuckets) { bucket in
                    BarMark(
                        x: .value("Time", bucket.timestamp),
                        y: .value("Download", Double(bucket.bytesIn))
                    )
                    .foregroundStyle(Color.blue.gradient)

                    BarMark(
                        x: .value("Time", bucket.timestamp),
                        y: .value("Upload", Double(bucket.bytesOut))
                    )
                    .foregroundStyle(Color.green.gradient)
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let bytes = value.as(Double.self) {
                                Text(ByteFormatter.string(fromByteCount: UInt64(max(0, bytes))))
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 230)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private var appBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Per-Application Breakdown (\(appState.selectedHistoryRange.displayName))")
                    .font(.headline)
                Spacer()
                if appState.selectedHistoryAppID != nil {
                    Button("Show All Apps") {
                        appState.selectedHistoryAppID = nil
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            if appState.historyAppSummaries.isEmpty {
                Text("No application traffic recorded in this period.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 10) {
                    ForEach(appState.historyAppSummaries) { summary in
                        breakdownRow(summary)
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func breakdownRow(_ summary: AppUsageSummary) -> some View {
        let ratio = min(1.0, Double(summary.totalBytes) / Double(maxSummaryBytes))
        let isSelected = appState.selectedHistoryAppID == summary.appIdentifier

        return VStack(spacing: 6) {
            HStack(spacing: 10) {
                AppIconView(path: summary.displayPath, isSystemApp: summary.isSystemApp, size: 24)

                VStack(alignment: .leading, spacing: 1) {
                    Text(summary.appName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(summary.appIdentifier)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 12) {
                    Text("↓ \(ByteFormatter.string(fromByteCount: summary.totalBytesIn))")
                        .foregroundStyle(.blue)
                    Text("↑ \(ByteFormatter.string(fromByteCount: summary.totalBytesOut))")
                        .foregroundStyle(.green)
                    Text(ByteFormatter.string(fromByteCount: summary.totalBytes))
                        .fontWeight(.semibold)
                        .frame(minWidth: 74, alignment: .trailing)
                }
                .font(.caption.monospacedDigit())
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(isSelected ? Color.purple : Color.accentColor)
                        .frame(width: max(4, geo.size.width * ratio))
                }
            }
            .frame(height: 5)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelected {
                appState.selectedHistoryAppID = nil
            } else {
                appState.selectedHistoryAppID = summary.appIdentifier
            }
        }
    }
}
