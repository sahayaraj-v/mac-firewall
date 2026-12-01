import Charts
import SwiftUI

struct AppDetailSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let snapshot: AppTrafficSnapshot

    @State private var selectedRange: HistoryTimeRange = .last24Hours
    @State private var buckets: [UsageHistoryBucket] = []
    @State private var recentEvents: [FirewallEvent] = []
    @State private var ruleAction: RuleAction = .allow
    @State private var ruleDirection: RuleDirection = .both
    @State private var ruleNotes: String = ""
    @State private var hasCustomRule: Bool = false

    private var rangeTotalIn: UInt64 {
        buckets.reduce(0) { $0 &+ $1.bytesIn }
    }

    private var rangeTotalOut: UInt64 {
        buckets.reduce(0) { $0 &+ $1.bytesOut }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    firewallRuleSection
                    historyChartSection
                    recentEventsSection
                }
                .padding(20)
            }
        }
        .frame(width: 680, height: 600)
        .onAppear {
            loadRuleState()
            reloadAnalytics()
        }
        .onChange(of: selectedRange) { _, _ in
            reloadAnalytics()
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            AppIconView(path: snapshot.app.displayPath, isSystemApp: snapshot.app.isSystemApp, size: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.app.name)
                    .font(.title3.weight(.semibold))
                Text(snapshot.app.identifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if let path = snapshot.app.executablePath {
                    Text(path)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }

            Spacer()

            if let path = snapshot.app.displayPath {
                Button("Reveal in Finder") {
                    appState.revealInFinder(path: path)
                }
                .controlSize(.small)
            }

            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(16)
    }

    private var firewallRuleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Firewall Policy")
                    .font(.headline)
                Spacer()
                if hasCustomRule {
                    Button("Remove Custom Rule", role: .destructive) {
                        appState.removeRule(forAppIdentifier: snapshot.app.identifier)
                        loadRuleState()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            HStack(spacing: 14) {
                Picker("Action", selection: $ruleAction) {
                    ForEach(RuleAction.allCases) { action in
                        Text(action.displayName).tag(action)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 190)

                Picker("Direction", selection: $ruleDirection) {
                    ForEach(RuleDirection.allCases) { dir in
                        Text(dir.shortName).tag(dir)
                    }
                }
                .frame(width: 160)

                Spacer()

                Button("Save Rule") {
                    appState.setRule(
                        for: snapshot.app,
                        action: ruleAction,
                        direction: ruleDirection,
                        isEnabled: true,
                        notes: ruleNotes
                    )
                    loadRuleState()
                }
                .buttonStyle(.borderedProminent)
                .tint(ruleAction == .block ? .red : .blue)
            }

            TextField("Optional notes (e.g. Block telemetry or background updates)", text: $ruleNotes)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var historyChartSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Network Usage History")
                        .font(.headline)
                    Text("↓ \(ByteFormatter.string(fromByteCount: rangeTotalIn))  •  ↑ \(ByteFormatter.string(fromByteCount: rangeTotalOut))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Picker("Range", selection: $selectedRange) {
                    ForEach(HistoryTimeRange.allCases) { range in
                        Text(range.shortTitle).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }

            if buckets.isEmpty {
                ContentUnavailableView(
                    "No Traffic Recorded",
                    systemImage: "chart.bar",
                    description: Text("No network data recorded for \(snapshot.app.name) during \(selectedRange.displayName.lowercased()).")
                )
                .frame(height: 160)
            } else {
                Chart(buckets) { bucket in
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
                .frame(height: 170)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var recentEventsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent Firewall Events")
                .font(.headline)

            if recentEvents.isEmpty {
                Text("No kernel firewall events logged for this application yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 6) {
                    ForEach(recentEvents.prefix(15)) { event in
                        HStack {
                            Image(systemName: event.action == .block ? "hand.raised.fill" : "checkmark.circle.fill")
                                .foregroundStyle(event.action == .block ? .red : .green)
                                .font(.caption)
                            Text(event.endpointDescription)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                            Spacer()
                            Text("\(event.protocolName) • \(event.direction.shortName)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(event.timestamp, style: .time)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func loadRuleState() {
        if let existing = appState.rule(for: snapshot.app.identifier) {
            hasCustomRule = true
            ruleAction = existing.action
            ruleDirection = existing.direction
            ruleNotes = existing.notes
        } else {
            hasCustomRule = false
            ruleAction = appState.effectiveAction(for: snapshot.app)
            ruleDirection = .both
            ruleNotes = ""
        }
    }

    private func reloadAnalytics() {
        buckets = appState.fetchAppHistory(appIdentifier: snapshot.app.identifier, range: selectedRange)
        recentEvents = appState.fetchEvents(forAppIdentifier: snapshot.app.identifier)
    }
}
