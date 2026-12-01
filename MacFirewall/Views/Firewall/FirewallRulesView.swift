import SwiftUI

struct FirewallRulesView: View {
    @EnvironmentObject private var appState: AppState
    @State private var searchText = ""

    private var filteredRules: [FirewallRule] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return appState.rules }
        return appState.rules.filter { rule in
            rule.appName.lowercased().contains(query)
                || rule.appIdentifier.lowercased().contains(query)
                || rule.notes.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            policyHeader
            Divider()
            rulesToolbar
            Divider()

            if filteredRules.isEmpty {
                ContentUnavailableView(
                    "No Custom Firewall Rules",
                    systemImage: "shield.lefthalf.filled",
                    description: Text("Add an application here or toggle Block next to any app in the Applications tab.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredRules) { rule in
                    ruleRow(rule)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Firewall Rules")
    }

    private var policyHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Firewall Engine & Default Policy")
                        .font(.headline)
                    Text("Status: \(appState.extensionManager.status.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                extensionActionButton
            }

            HStack(spacing: 20) {
                Toggle("Firewall Active", isOn: $appState.isFirewallEnabled)
                    .toggleStyle(.switch)

                Picker("Default Policy:", selection: $appState.defaultPolicy) {
                    ForEach(DefaultFirewallPolicy.allCases) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                .frame(maxWidth: 320)

                Toggle("Protect Essential macOS Daemons", isOn: $appState.protectEssentialSystemProcesses)
                    .help("Keeps mDNSResponder, configd, and trustd allowed when using Block by Default.")

                Spacer()
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
    }

    @ViewBuilder
    private var extensionActionButton: some View {
        switch appState.extensionManager.status {
        case .active:
            HStack(spacing: 8) {
                Label("Kernel Filter Active", systemImage: "checkmark.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                Button("Pause Filter") {
                    appState.extensionManager.setFilterEnabled(false)
                }
                .controlSize(.small)
            }

        case .needsUserApproval:
            Button("Open Privacy & Security") {
                appState.extensionManager.openPrivacyAndSecuritySettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

        case .installedDisabled:
            Button("Resume Filter") {
                appState.extensionManager.setFilterEnabled(true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

        case .localDevMode:
            Label("Local Dev Build (Sign with Developer Team to Activate)", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.orange)

        default:
            Button("Activate System Extension") {
                appState.extensionManager.activateAndEnableFirewall()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(appState.extensionManager.isBusy)
        }
    }

    private var rulesToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter rules…", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .frame(maxWidth: 280)

            Spacer()

            Text("\(filteredRules.count) rule\(filteredRules.count == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                appState.presentAddApplicationRulePanel()
            } label: {
                Label("Add Application…", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func ruleRow(_ rule: FirewallRule) -> some View {
        HStack(spacing: 12) {
            Toggle(
                "",
                isOn: Binding(
                    get: { rule.isEnabled },
                    set: { newValue in
                        var copy = rule
                        copy.isEnabled = newValue
                        appState.updateRule(copy)
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.checkbox)

            AppIconView(path: rule.executablePath, isSystemApp: false, size: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(rule.appName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                Text(rule.appIdentifier)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !rule.notes.isEmpty {
                    Text(rule.notes)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Picker(
                "Direction",
                selection: Binding(
                    get: { rule.direction },
                    set: { newDir in
                        var copy = rule
                        copy.direction = newDir
                        appState.updateRule(copy)
                    }
                )
            ) {
                ForEach(RuleDirection.allCases) { dir in
                    Text(dir.shortName).tag(dir)
                }
            }
            .labelsHidden()
            .frame(width: 105)

            Picker(
                "Action",
                selection: Binding(
                    get: { rule.action },
                    set: { newAction in
                        var copy = rule
                        copy.action = newAction
                        appState.updateRule(copy)
                    }
                )
            ) {
                ForEach(RuleAction.allCases) { act in
                    Text(act.displayName).tag(act)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 130)

            Button(role: .destructive) {
                appState.removeRule(forAppIdentifier: rule.appIdentifier)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete Rule")
        }
    }
}
