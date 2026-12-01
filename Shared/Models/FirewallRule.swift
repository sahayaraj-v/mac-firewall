import Foundation

public enum RuleAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case allow
    case block

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .allow: return "Allow"
        case .block: return "Block"
        }
    }
}

public enum RuleDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    case both
    case outbound
    case inbound

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .both: return "Inbound & Outbound"
        case .outbound: return "Outbound Only"
        case .inbound: return "Inbound Only"
        }
    }

    public var shortName: String {
        switch self {
        case .both: return "Both"
        case .outbound: return "Outbound"
        case .inbound: return "Inbound"
        }
    }

    public func matches(_ flowDirection: RuleDirection) -> Bool {
        switch self {
        case .both:
            return true
        case .outbound:
            return flowDirection == .outbound || flowDirection == .both
        case .inbound:
            return flowDirection == .inbound || flowDirection == .both
        }
    }
}

public enum DefaultFirewallPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case allowByDefault
    case blockByDefault

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .allowByDefault: return "Allow by default (Blocklist)"
        case .blockByDefault: return "Block by default (Allowlist)"
        }
    }

    public var shortName: String {
        switch self {
        case .allowByDefault: return "Allow by Default"
        case .blockByDefault: return "Block by Default"
        }
    }

    public var fallbackAction: RuleAction {
        switch self {
        case .allowByDefault: return .allow
        case .blockByDefault: return .block
        }
    }
}

public struct FirewallRule: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var appIdentifier: String
    public var appName: String
    public var executablePath: String?
    public var action: RuleAction
    public var direction: RuleDirection
    public var isEnabled: Bool
    public let createdAt: Date
    public var updatedAt: Date
    public var notes: String

    public init(
        id: UUID = UUID(),
        appIdentifier: String,
        appName: String,
        executablePath: String? = nil,
        action: RuleAction,
        direction: RuleDirection = .both,
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        notes: String = ""
    ) {
        self.id = id
        self.appIdentifier = appIdentifier
        self.appName = appName
        self.executablePath = executablePath
        self.action = action
        self.direction = direction
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.notes = notes
    }
}
