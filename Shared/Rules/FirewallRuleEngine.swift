import Foundation

public struct RuleDecision: Equatable, Sendable {
    public let action: RuleAction
    public let matchedRuleID: UUID?
    public let reason: String

    public init(action: RuleAction, matchedRuleID: UUID? = nil, reason: String) {
        self.action = action
        self.matchedRuleID = matchedRuleID
        self.reason = reason
    }
}

/// Thread-safe, pure rule evaluation engine shared between the System Extension and Host App.
public final class FirewallRuleEngine: @unchecked Sendable {
    /// Critical macOS daemons that keep local DNS, networking, and IPC functional.
    public static let essentialSystemIdentifiers: Set<String> = [
        "com.apple.mDNSResponder",
        "com.apple.configd",
        "com.apple.networkd",
        "com.apple.nesessionmanager",
        "com.apple.nehelper",
        "com.apple.trustd",
        "com.apple.securityd",
        "/usr/sbin/mDNSResponder",
        "/usr/libexec/configd",
        "/usr/libexec/trustd"
    ]

    private let lock = NSLock()
    private var configuration: FirewallConfigurationPayload
    private var rulesByIdentifier: [String: [FirewallRule]] = [:]
    private var rulesByExecutablePath: [String: [FirewallRule]] = [:]

    public init(configuration: FirewallConfigurationPayload = FirewallConfigurationPayload()) {
        self.configuration = configuration
        rebuildIndexLocked()
    }

    public func update(configuration: FirewallConfigurationPayload) {
        lock.lock()
        defer { lock.unlock() }
        self.configuration = configuration
        rebuildIndexLocked()
    }

    public func currentConfiguration() -> FirewallConfigurationPayload {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    public func evaluate(
        appIdentifier: String,
        executablePath: String? = nil,
        direction: RuleDirection = .outbound
    ) -> RuleDecision {
        lock.lock()
        defer { lock.unlock() }

        guard configuration.isFirewallEnabled else {
            return RuleDecision(action: .allow, reason: "Firewall disabled")
        }

        let normalizedID = appIdentifier.lowercased()
        let normalizedPath = executablePath?.lowercased()

        // 1. Explicit rules always take precedence (match by identifier first, then executable path).
        if let matchedRule = matchingRule(in: rulesByIdentifier[normalizedID], for: direction) {
            return RuleDecision(
                action: matchedRule.action,
                matchedRuleID: matchedRule.id,
                reason: "Matched rule for \(matchedRule.appName)"
            )
        }

        if let path = normalizedPath,
           let matchedRule = matchingRule(in: rulesByExecutablePath[path], for: direction) {
            return RuleDecision(
                action: matchedRule.action,
                matchedRuleID: matchedRule.id,
                reason: "Matched path rule for \(matchedRule.appName)"
            )
        }

        // 2. Safety guard for critical system daemons when in block-by-default mode.
        if configuration.protectEssentialSystemProcesses {
            if Self.essentialSystemIdentifiers.contains(appIdentifier) ||
                (executablePath.map { Self.essentialSystemIdentifiers.contains($0) } ?? false) {
                return RuleDecision(
                    action: .allow,
                    reason: "Protected essential macOS system process"
                )
            }
        }

        // 3. Fall back to default policy.
        return RuleDecision(
            action: configuration.defaultPolicy.fallbackAction,
            reason: "Default policy (\(configuration.defaultPolicy.shortName))"
        )
    }

    private func matchingRule(in candidates: [FirewallRule]?, for direction: RuleDirection) -> FirewallRule? {
        guard let candidates = candidates, !candidates.isEmpty else { return nil }
        // Prefer more specific directional rule over `.both`, and `.block` over `.allow` on tie.
        let matching = candidates.filter { $0.isEnabled && $0.direction.matches(direction) }
        return matching.sorted { lhs, rhs in
            let lhsSpecific = lhs.direction != .both
            let rhsSpecific = rhs.direction != .both
            if lhsSpecific != rhsSpecific {
                return lhsSpecific
            }
            if lhs.action != rhs.action {
                return lhs.action == .block
            }
            return lhs.updatedAt > rhs.updatedAt
        }.first
    }

    private func rebuildIndexLocked() {
        var byID: [String: [FirewallRule]] = [:]
        var byPath: [String: [FirewallRule]] = [:]

        for rule in configuration.rules where rule.isEnabled {
            let idKey = rule.appIdentifier.lowercased()
            byID[idKey, default: []].append(rule)

            if let path = rule.executablePath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
                let pathKey = path.lowercased()
                byPath[pathKey, default: []].append(rule)
            }
        }

        self.rulesByIdentifier = byID
        self.rulesByExecutablePath = byPath
    }
}
