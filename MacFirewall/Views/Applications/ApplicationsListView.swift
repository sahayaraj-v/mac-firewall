import SwiftUI

private enum AppFilterMode: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active Now"
    case blocked = "Blocked"
    case userApps = "User Apps"
    case system = "System"

    var id: String { rawValue }
}

private enum AppSortMode: String, CaseIterable, Identifiable {
    case liveSpeed = "Live Speed"
    case sessionTotal = "Session Total"
    case allTimeTotal = "All-Time Usage"
    case name = "Name"

    var id: String { rawValue }
}

struct ApplicationsListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var searchText = ""
    @State private var filterMode: AppFilterMode = .all
    @State private var sortMode: AppSortMode = .liveSpeed
    @State private var selectedApp: AppTrafficSnapshot?

    private var filteredApps: [AppTrafficSnapshot] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = appState.apps.filter { snapshot in
            if !query.isEmpty {
                let matchesName = snapshot.app.name.lowercased().contains(query)
                let matchesID = snapshot.app.identifier.lowercased().contains(query)
                let matchesPath = snapshot.app.executablePath?.lowercased().contains(query) ?? false
                if !(matchesName || matchesID || matchesPath) {
                    return false
                }
            }

            switch filterMode {
            case .all:
                return true
            case .active:
                return snapshot.isCurrentlyActive
            case .blocked:
                return appState.isAppBlocked(snapshot.app)
            case .userApps:
                return !snapshot.app.isSystemApp
            case .system:
                return snapshot.app.isSystemApp
            }
        }

        return filtered.sorted { lhs, rhs in
            switch sortMode {
            case .liveSpeed:
                if lhs.totalSpeed != rhs.totalSpeed { return lhs.totalSpeed > rhs.totalSpeed }
                if lhs.sessionTotalBytes != rhs.sessionTotalBytes { return lhs.sessionTotalBytes > rhs.sessionTotalBytes }
                return lhs.allTimeTotalBytes > rhs.allTimeTotalBytes
            case .sessionTotal:
                if lhs.sessionTotalBytes != rhs.sessionTotalBytes { return lhs.sessionTotalBytes > rhs.sessionTotalBytes }
                return lhs.allTimeTotalBytes > rhs.allTimeTotalBytes
            case .allTimeTotal:
                if lhs.allTimeTotalBytes != rhs.allTimeTotalBytes { return lhs.allTimeTotalBytes > rhs.allTimeTotalBytes }
                return lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name) == .orderedAscending
            case .name:
                return lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name) == .orderedAscending
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterHeader
            Divider()
            columnHeaders
            Divider()

            if filteredApps.isEmpty {
                ContentUnavailableView(
                    "No Matching Applications",
                    systemImage: "magnifyingglass",
                    description: Text(searchText.isEmpty ? "No applications observed in this category yet." : "Try adjusting your search query or filter.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredApps) { snapshot in
                    applicationRow(snapshot)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Applications")
        .sheet(item: $selectedApp) { snapshot in
            AppDetailSheet(snapshot: snapshot)
                .environmentObject(appState)
        }
    }

    private var filterHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search apps, bundle IDs, or paths…", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .frame(maxWidth: 300)

            Picker("Filter", selection: $filterMode) {
                ForEach(AppFilterMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Spacer()

            Picker("Sort", selection: $sortMode) {
                ForEach(AppSortMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .frame(width: 150)

            Button {
                appState.presentAddApplicationRulePanel()
            } label: {
                Label("Add App", systemImage: "plus")
            }
            .controlSize(.regular)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var columnHeaders: some View {
        HStack(spacing: 12) {
            Text("Application")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Download / Upload")
                .frame(width: 160, alignment: .trailing)
            Text("Session")
                .frame(width: 90, alignment: .trailing)
            Text("All-Time")
                .frame(width: 95, alignment: .trailing)
            Text("Network Access")
                .frame(width: 112, alignment: .center)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    private func applicationRow(_ snapshot: AppTrafficSnapshot) -> some View {
        let blocked = appState.isAppBlocked(snapshot.app)

        return HStack(spacing: 12) {
            HStack(spacing: 10) {
                AppIconView(path: snapshot.app.displayPath, isSystemApp: snapshot.app.isSystemApp, size: 30)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(snapshot.app.name)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if snapshot.activeConnections > 0 {
                            Text("\(snapshot.activeConnections) conn")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(snapshot.app.identifier)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 2) {
                Text("↓ \(ByteFormatter.speedString(fromBytesPerSecond: snapshot.bytesInPerSecond))")
                    .foregroundStyle(snapshot.bytesInPerSecond > 0.5 ? .blue : .secondary)
                Text("↑ \(ByteFormatter.speedString(fromBytesPerSecond: snapshot.bytesOutPerSecond))")
                    .foregroundStyle(snapshot.bytesOutPerSecond > 0.5 ? .green : .secondary)
            }
            .font(.caption.monospacedDigit())
            .frame(width: 160, alignment: .trailing)

            Text(ByteFormatter.string(fromByteCount: snapshot.sessionTotalBytes))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .trailing)

            Text(ByteFormatter.string(fromByteCount: snapshot.allTimeTotalBytes))
                .font(.caption.monospacedDigit().weight(.medium))
                .frame(width: 95, alignment: .trailing)

            HStack(spacing: 6) {
                Button {
                    appState.toggleBlock(for: snapshot.app)
                } label: {
                    Label(
                        blocked ? "Blocked" : "Allowed",
                        systemImage: blocked ? "hand.raised.fill" : "checkmark.shield.fill"
                    )
                    .font(.caption.weight(.medium))
                    .frame(width: 86)
                }
                .buttonStyle(.bordered)
                .tint(blocked ? .red : .green)
                .controlSize(.small)

                Button {
                    selectedApp = snapshot
                } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.borderless)
                .help("Inspect app usage history & rule details")
            }
            .frame(width: 112, alignment: .center)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            selectedApp = snapshot
        }
        .contextMenu {
            Button(blocked ? "Unblock Network Access" : "Block Network Access") {
                appState.toggleBlock(for: snapshot.app)
            }
            Button("Inspect Usage History & Rule…") {
                selectedApp = snapshot
            }
            if let path = snapshot.app.displayPath {
                Divider()
                Button("Reveal in Finder") {
                    appState.revealInFinder(path: path)
                }
            }
        }
    }
}
