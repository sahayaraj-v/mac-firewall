import Foundation

/// Serializable configuration payload pushed from the host app to the NetworkExtension.
public struct FirewallConfigurationPayload: Codable, Hashable, Sendable {
    public var isFirewallEnabled: Bool
    public var defaultPolicy: DefaultFirewallPolicy
    public var protectEssentialSystemProcesses: Bool
    public var rules: [FirewallRule]
    public var updatedAt: Date

    public init(
        isFirewallEnabled: Bool = true,
        defaultPolicy: DefaultFirewallPolicy = .allowByDefault,
        protectEssentialSystemProcesses: Bool = true,
        rules: [FirewallRule] = [],
        updatedAt: Date = Date()
    ) {
        self.isFirewallEnabled = isFirewallEnabled
        self.defaultPolicy = defaultPolicy
        self.protectEssentialSystemProcesses = protectEssentialSystemProcesses
        self.rules = rules
        self.updatedAt = updatedAt
    }
}
