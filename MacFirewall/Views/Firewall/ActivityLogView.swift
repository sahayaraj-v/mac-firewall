import SwiftUI

private enum EventActionFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case blocked = "Blocked"
    case allowed = "Allowed"

    var id: String { rawValue }
}

struct ActivityLogView: View {
    @EnvironmentObject private var appState: AppState
    @State private var searchText = ""
    @State private var actionFilter: EventActionFilter = .all

    private var filteredEvents: [FirewallEvent] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return appState.firewallEvents.filter { event in
            switch actionFilter {
            case .all: break
            case .blocked:
                if event.action != .block { return false }
            case .allowed:
                if event.action != .allow { return false }
            }

            guard !query.isEmpty else { return true }
            return event.appName.lowercased().contains(query)
                || event.appIdentifier.lowercased().contains(query)
                || event.remoteHost.lowercased().contains(query)
                || "\(event.remotePort)".contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbarBar
            Divider()

            if filteredEvents.isEmpty {
                ContentUnavailableView(
                    "No Firewall Events Recorded",
                    systemImage: "list.bullet.rectangle",
                    description: Text(
                        appState.extensionManager.status == .active
                            ? "Connection decisions made by the MacFirewall System Extension will appear here in real time."
                            : "Activate the MacFirewall Network Extension to log and enforce per-connection Allow/Block events."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredEvents) { event in
                    eventRow(event)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Activity Log")
    }

    private var toolbarBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search app, host, or port…", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .frame(maxWidth: 280)

            Picker("Filter", selection: $actionFilter) {
                ForEach(EventActionFilter.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 210)

            Spacer()

            Button(role: .destructive) {
                appState.clearActivityLog()
            } label: {
                Label("Clear Log", systemImage: "trash")
            }
            .disabled(appState.firewallEvents.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func eventRow(_ event: FirewallEvent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: event.action == .block ? "hand.raised.fill" : "checkmark.shield.fill")
                .foregroundStyle(event.action == .block ? .red : .green)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(event.appName)
                    .font(.subheadline.weight(.medium))
                Text(event.appIdentifier)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 180, alignment: .leading)

            Text(event.endpointDescription)
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(event.protocolName)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.secondary.opacity(0.14)))

            Text(event.direction.shortName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .trailing)

            Text(event.timestamp, format: .dateTime.hour().minute().second())
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 75, alignment: .trailing)
        }
    }
}
