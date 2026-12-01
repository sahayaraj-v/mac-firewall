import Foundation

/// Protocol exposed by the System Extension to the Host App over XPC.
@objc public protocol FirewallExtensionProtocol {
    func syncConfiguration(_ payloadData: Data, reply: @escaping (Bool) -> Void)
    func ping(reply: @escaping (String) -> Void)
    func fetchRecentEvents(reply: @escaping (Data) -> Void)
}

/// Protocol exposed by the Host App to receive asynchronous notifications from the System Extension.
@objc public protocol FirewallAppProtocol {
    func didRecordFirewallEvent(_ eventData: Data)
    func didRecordFlowMetrics(_ metricsData: Data)
}

public enum FirewallIPCConstants {
    public static let extensionVersion = "1.0.0"

    /// Resolves the Mach service name from the current bundle's Info.plist (`NEMachServiceName` or `MacFirewallMachServiceName`).
    public static func machServiceName(from bundle: Bundle = .main) -> String {
        if let neConfig = bundle.object(forInfoDictionaryKey: "NetworkExtension") as? [String: Any],
           let machName = neConfig["NEMachServiceName"] as? String,
           !machName.isEmpty {
            return machName
        }
        if let machName = bundle.object(forInfoDictionaryKey: "MacFirewallMachServiceName") as? String,
           !machName.isEmpty {
            return machName
        }
        let extID = extensionBundleIdentifier(from: bundle)
        return "\(extID).xpc"
    }

    public static func extensionBundleIdentifier(from bundle: Bundle = .main) -> String {
        if let configured = bundle.object(forInfoDictionaryKey: "MacFirewallExtensionBundleID") as? String,
           !configured.isEmpty {
            return configured
        }
        let baseID = bundle.bundleIdentifier ?? "com.macfirewall.app"
        if baseID.hasSuffix(".extension") {
            return baseID
        }
        return "\(baseID).extension"
    }
}
