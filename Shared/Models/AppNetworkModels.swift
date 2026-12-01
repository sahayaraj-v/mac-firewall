import Foundation

public struct AppIdentity: Codable, Hashable, Sendable {
    /// Canonical identifier: bundle identifier when available, otherwise executable path or process name.
    public let identifier: String
    public let name: String
    public let bundleIdentifier: String?
    public let executablePath: String?
    public let bundlePath: String?
    public let isSystemApp: Bool

    public init(
        identifier: String,
        name: String,
        bundleIdentifier: String? = nil,
        executablePath: String? = nil,
        bundlePath: String? = nil,
        isSystemApp: Bool = false
    ) {
        self.identifier = identifier
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.executablePath = executablePath
        self.bundlePath = bundlePath
        self.isSystemApp = isSystemApp
    }

    /// Best file path to use for resolving an icon or revealing in Finder.
    public var displayPath: String? {
        bundlePath ?? executablePath
    }
}

public struct AppTrafficSnapshot: Identifiable, Codable, Hashable, Sendable {
    public var id: String { app.identifier }
    public let app: AppIdentity
    public var bytesInPerSecond: Double
    public var bytesOutPerSecond: Double
    public var sessionBytesIn: UInt64
    public var sessionBytesOut: UInt64
    public var totalHistoricalBytesIn: UInt64
    public var totalHistoricalBytesOut: UInt64
    public var activePids: [Int32]
    public var activeConnections: Int
    public var lastSeen: Date

    public init(
        app: AppIdentity,
        bytesInPerSecond: Double = 0,
        bytesOutPerSecond: Double = 0,
        sessionBytesIn: UInt64 = 0,
        sessionBytesOut: UInt64 = 0,
        totalHistoricalBytesIn: UInt64 = 0,
        totalHistoricalBytesOut: UInt64 = 0,
        activePids: [Int32] = [],
        activeConnections: Int = 0,
        lastSeen: Date = Date()
    ) {
        self.app = app
        self.bytesInPerSecond = bytesInPerSecond
        self.bytesOutPerSecond = bytesOutPerSecond
        self.sessionBytesIn = sessionBytesIn
        self.sessionBytesOut = sessionBytesOut
        self.totalHistoricalBytesIn = totalHistoricalBytesIn
        self.totalHistoricalBytesOut = totalHistoricalBytesOut
        self.activePids = activePids
        self.activeConnections = activeConnections
        self.lastSeen = lastSeen
    }

    public var totalSpeed: Double {
        bytesInPerSecond + bytesOutPerSecond
    }

    public var sessionTotalBytes: UInt64 {
        sessionBytesIn &+ sessionBytesOut
    }

    public var allTimeTotalBytes: UInt64 {
        totalHistoricalBytesIn &+ totalHistoricalBytesOut
    }

    public var isCurrentlyActive: Bool {
        totalSpeed > 0.5 || !activePids.isEmpty
    }
}

public struct ThroughputPoint: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let bytesInPerSecond: Double
    public let bytesOutPerSecond: Double

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        bytesInPerSecond: Double,
        bytesOutPerSecond: Double
    ) {
        self.id = id
        self.timestamp = timestamp
        self.bytesInPerSecond = bytesInPerSecond
        self.bytesOutPerSecond = bytesOutPerSecond
    }
}

public struct UsageHistoryBucket: Identifiable, Codable, Hashable, Sendable {
    public var id: String {
        "\(Int64(timestamp.timeIntervalSince1970))_\(appIdentifier ?? "all")"
    }
    public let timestamp: Date
    public let appIdentifier: String?
    public let appName: String?
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public init(
        timestamp: Date,
        appIdentifier: String? = nil,
        appName: String? = nil,
        bytesIn: UInt64,
        bytesOut: UInt64
    ) {
        self.timestamp = timestamp
        self.appIdentifier = appIdentifier
        self.appName = appName
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }

    public var totalBytes: UInt64 {
        bytesIn &+ bytesOut
    }
}

public struct AppUsageSummary: Identifiable, Codable, Hashable, Sendable {
    public var id: String { appIdentifier }
    public let appIdentifier: String
    public let appName: String
    public let bundlePath: String?
    public let executablePath: String?
    public let isSystemApp: Bool
    public let totalBytesIn: UInt64
    public let totalBytesOut: UInt64
    public let firstSeen: Date
    public let lastSeen: Date

    public init(
        appIdentifier: String,
        appName: String,
        bundlePath: String? = nil,
        executablePath: String? = nil,
        isSystemApp: Bool = false,
        totalBytesIn: UInt64,
        totalBytesOut: UInt64,
        firstSeen: Date,
        lastSeen: Date
    ) {
        self.appIdentifier = appIdentifier
        self.appName = appName
        self.bundlePath = bundlePath
        self.executablePath = executablePath
        self.isSystemApp = isSystemApp
        self.totalBytesIn = totalBytesIn
        self.totalBytesOut = totalBytesOut
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
    }

    public var totalBytes: UInt64 {
        totalBytesIn &+ totalBytesOut
    }

    public var displayPath: String? {
        bundlePath ?? executablePath
    }
}

public struct FirewallEvent: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let appIdentifier: String
    public let appName: String
    public let executablePath: String?
    public let remoteHost: String
    public let remotePort: Int
    public let protocolName: String
    public let direction: RuleDirection
    public let action: RuleAction
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        appIdentifier: String,
        appName: String,
        executablePath: String? = nil,
        remoteHost: String,
        remotePort: Int,
        protocolName: String,
        direction: RuleDirection,
        action: RuleAction,
        bytesIn: UInt64 = 0,
        bytesOut: UInt64 = 0
    ) {
        self.id = id
        self.timestamp = timestamp
        self.appIdentifier = appIdentifier
        self.appName = appName
        self.executablePath = executablePath
        self.remoteHost = remoteHost
        self.remotePort = remotePort
        self.protocolName = protocolName
        self.direction = direction
        self.action = action
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }

    public var endpointDescription: String {
        if remotePort > 0 {
            return "\(remoteHost):\(remotePort)"
        }
        return remoteHost
    }
}

public struct FlowMetricReport: Codable, Hashable, Sendable {
    public let appIdentifier: String
    public let appName: String
    public let executablePath: String?
    public let bytesInDelta: UInt64
    public let bytesOutDelta: UInt64
    public let timestamp: Date

    public init(
        appIdentifier: String,
        appName: String,
        executablePath: String? = nil,
        bytesInDelta: UInt64,
        bytesOutDelta: UInt64,
        timestamp: Date = Date()
    ) {
        self.appIdentifier = appIdentifier
        self.appName = appName
        self.executablePath = executablePath
        self.bytesInDelta = bytesInDelta
        self.bytesOutDelta = bytesOutDelta
        self.timestamp = timestamp
    }
}

public enum HistoryTimeRange: String, CaseIterable, Identifiable, Sendable {
    case lastHour
    case last24Hours
    case last7Days
    case last30Days
    case allTime

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .lastHour: return "1H"
        case .last24Hours: return "24H"
        case .last7Days: return "7D"
        case .last30Days: return "30D"
        case .allTime: return "All"
        }
    }

    public var displayName: String {
        switch self {
        case .lastHour: return "Last Hour"
        case .last24Hours: return "Last 24 Hours"
        case .last7Days: return "Last 7 Days"
        case .last30Days: return "Last 30 Days"
        case .allTime: return "All Time"
        }
    }

    public var bucketIntervalSeconds: Int64 {
        switch self {
        case .lastHour: return 60           // 1-minute buckets
        case .last24Hours: return 3600      // 1-hour buckets
        case .last7Days: return 21600       // 6-hour buckets
        case .last30Days: return 86400      // 1-day buckets
        case .allTime: return 86400         // 1-day buckets
        }
    }

    public func startDate(relativeTo now: Date = Date()) -> Date? {
        switch self {
        case .lastHour:
            return now.addingTimeInterval(-3600)
        case .last24Hours:
            return now.addingTimeInterval(-86400)
        case .last7Days:
            return now.addingTimeInterval(-7 * 86400)
        case .last30Days:
            return now.addingTimeInterval(-30 * 86400)
        case .allTime:
            return nil
        }
    }
}
