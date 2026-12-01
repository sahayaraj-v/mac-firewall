import Foundation
import NetworkExtension
import os.log

/// Kernel-connected NetworkExtension content filter provider that enforces per-app firewall rules
/// and reports flow byte counters back to the MacFirewall host application.
final class FilterDataProvider: NEFilterDataProvider {
    private let logger = Logger(subsystem: "com.macfirewall.extension", category: "FilterDataProvider")
    private let ruleEngine = FirewallRuleEngine()
    private var ipcServer: IPCServer?

    private let flowCountersLock = NSLock()
    private var lastReportedBytesByFlowID: [UUID: (inBytes: UInt64, outBytes: UInt64)] = [:]

    private static let cachedConfigKey = "com.macfirewall.extension.cachedConfiguration"

    override init() {
        super.init()
        loadCachedConfiguration()
    }

    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        logger.info("Starting MacFirewall NEFilterDataProvider...")

        let server = IPCServer { [weak self] payload in
            guard let self else { return }
            self.ruleEngine.update(configuration: payload)
            self.persistCachedConfiguration(payload)
        }
        server.start()
        self.ipcServer = server

        // Filter all TCP & UDP socket flows (both inbound and outbound).
        let anyTrafficRule = NENetworkRule(
            remoteNetwork: nil,
            remotePrefix: 0,
            localNetwork: nil,
            localPrefix: 0,
            protocol: .any,
            direction: .any
        )
        let filterRule = NEFilterRule(networkRule: anyTrafficRule, action: .filterData)
        let settings = NEFilterSettings(rules: [filterRule], defaultAction: .allow)

        apply(settings) { [weak self] error in
            if let error {
                self?.logger.error("Failed to apply NEFilterSettings: \(error.localizedDescription, privacy: .public)")
            } else {
                self?.logger.info("MacFirewall NEFilterSettings applied successfully.")
            }
            completionHandler(error)
        }
    }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        logger.info("Stopping MacFirewall NEFilterDataProvider (reason=\(reason.rawValue)).")
        ipcServer?.stop()
        ipcServer = nil

        flowCountersLock.lock()
        lastReportedBytesByFlowID.removeAll()
        flowCountersLock.unlock()

        completionHandler()
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        let resolvedApp = AuditTokenResolver.resolve(
            auditTokenData: flow.sourceAppAuditToken,
            fallbackSourceIdentifier: flow.sourceAppIdentifier
        )

        let flowDirection: RuleDirection = (flow.direction == .inbound) ? .inbound : .outbound
        let decision = ruleEngine.evaluate(
            appIdentifier: resolvedApp.appIdentifier,
            executablePath: resolvedApp.executablePath,
            direction: flowDirection
        )

        let (remoteHost, remotePort, protoName) = extractEndpointDetails(from: flow)

        let event = FirewallEvent(
            timestamp: Date(),
            appIdentifier: resolvedApp.appIdentifier,
            appName: resolvedApp.appName,
            executablePath: resolvedApp.executablePath,
            remoteHost: remoteHost,
            remotePort: remotePort,
            protocolName: protoName,
            direction: flowDirection,
            action: decision.action
        )
        ipcServer?.broadcastEvent(event)

        switch decision.action {
        case .block:
            logger.notice("BLOCKED \(resolvedApp.appName, privacy: .public) -> \(remoteHost, privacy: .public):\(remotePort)")
            return .drop()

        case .allow:
            let verdict = NEFilterNewFlowVerdict.allow()
            verdict.statisticsReportFrequency = .medium
            return verdict
        }
    }

    override func handle(_ report: NEFilterReport) {
        guard let flow = report.flow else { return }

        let flowID = flow.identifier
        let totalIn = UInt64(report.bytesInboundCount)
        let totalOut = UInt64(report.bytesOutboundCount)

        flowCountersLock.lock()
        let previous = lastReportedBytesByFlowID[flowID] ?? (0, 0)
        let deltaIn = totalIn >= previous.inBytes ? (totalIn - previous.inBytes) : totalIn
        let deltaOut = totalOut >= previous.outBytes ? (totalOut - previous.outBytes) : totalOut

        if report.event == .flowClosed {
            lastReportedBytesByFlowID.removeValue(forKey: flowID)
        } else {
            lastReportedBytesByFlowID[flowID] = (totalIn, totalOut)
        }
        flowCountersLock.unlock()

        guard deltaIn > 0 || deltaOut > 0 else { return }

        let resolvedApp = AuditTokenResolver.resolve(
            auditTokenData: flow.sourceAppAuditToken,
            fallbackSourceIdentifier: flow.sourceAppIdentifier
        )

        let metric = FlowMetricReport(
            appIdentifier: resolvedApp.appIdentifier,
            appName: resolvedApp.appName,
            executablePath: resolvedApp.executablePath,
            bytesInDelta: deltaIn,
            bytesOutDelta: deltaOut,
            timestamp: Date()
        )
        ipcServer?.broadcastFlowMetrics([metric])
    }

    // MARK: - Helpers

    private func extractEndpointDetails(from flow: NEFilterFlow) -> (host: String, port: Int, protocolName: String) {
        if let socketFlow = flow as? NEFilterSocketFlow {
            let protoName: String
            switch socketFlow.socketProtocol {
            case IPPROTO_TCP: protoName = "TCP"
            case IPPROTO_UDP: protoName = "UDP"
            case IPPROTO_ICMP, IPPROTO_ICMPV6: protoName = "ICMP"
            default: protoName = "IP(\(socketFlow.socketProtocol))"
            }

            if let hostEndpoint = socketFlow.remoteEndpoint as? NWHostEndpoint {
                let port = Int(hostEndpoint.port) ?? 0
                return (hostEndpoint.hostname, port, protoName)
            }
            if let remoteHostname = socketFlow.remoteHostname, !remoteHostname.isEmpty {
                return (remoteHostname, 0, protoName)
            }
            return ("Unknown", 0, protoName)
        }

        if let url = flow.url {
            return (url.host ?? url.absoluteString, url.port ?? 443, "HTTP")
        }

        return ("Unknown", 0, "Other")
    }

    private func loadCachedConfiguration() {
        guard let data = UserDefaults.standard.data(forKey: Self.cachedConfigKey),
              let payload = try? JSONDecoder().decode(FirewallConfigurationPayload.self, from: data) else {
            return
        }
        ruleEngine.update(configuration: payload)
    }

    private func persistCachedConfiguration(_ payload: FirewallConfigurationPayload) {
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: Self.cachedConfigKey)
        }
    }
}
