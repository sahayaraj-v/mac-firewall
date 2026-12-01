import Foundation
import os.log

/// XPC listener hosted inside the System Extension to receive rule updates and push live events to the Host App.
final class IPCServer: NSObject, NSXPCListenerDelegate, FirewallExtensionProtocol {
    private let logger = Logger(subsystem: "com.macfirewall.extension", category: "IPCServer")
    private let lock = NSLock()
    private var listener: NSXPCListener?
    private var activeConnections: [NSXPCConnection] = []
    private var recentEvents: [FirewallEvent] = []
    private let maxBufferedEvents = 300

    private let onConfigurationUpdated: (FirewallConfigurationPayload) -> Void

    init(onConfigurationUpdated: @escaping (FirewallConfigurationPayload) -> Void) {
        self.onConfigurationUpdated = onConfigurationUpdated
        super.init()
    }

    func start() {
        let serviceName = FirewallIPCConstants.machServiceName()
        logger.info("Starting XPC listener on Mach service: \(serviceName, privacy: .public)")

        let xpcListener = NSXPCListener(machServiceName: serviceName)
        xpcListener.delegate = self
        xpcListener.resume()
        self.listener = xpcListener
    }

    func stop() {
        listener?.invalidate()
        listener = nil

        lock.lock()
        let conns = activeConnections
        activeConnections.removeAll()
        lock.unlock()

        conns.forEach { $0.invalidate() }
    }

    func broadcastEvent(_ event: FirewallEvent) {
        lock.lock()
        recentEvents.append(event)
        if recentEvents.count > maxBufferedEvents {
            recentEvents.removeFirst(recentEvents.count - maxBufferedEvents)
        }
        let connections = activeConnections
        lock.unlock()

        guard !connections.isEmpty,
              let data = try? JSONEncoder().encode(event) else {
            return
        }

        for connection in connections {
            let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
                self?.logger.error("Failed to push event to host app: \(error.localizedDescription, privacy: .public)")
            } as? FirewallAppProtocol
            proxy?.didRecordFirewallEvent(data)
        }
    }

    func broadcastFlowMetrics(_ metrics: [FlowMetricReport]) {
        guard !metrics.isEmpty else { return }

        lock.lock()
        let connections = activeConnections
        lock.unlock()

        guard !connections.isEmpty,
              let data = try? JSONEncoder().encode(metrics) else {
            return
        }

        for connection in connections {
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in } as? FirewallAppProtocol
            proxy?.didRecordFlowMetrics(data)
        }
    }

    // MARK: - NSXPCListenerDelegate

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: FirewallExtensionProtocol.self)
        newConnection.exportedObject = self
        newConnection.remoteObjectInterface = NSXPCInterface(with: FirewallAppProtocol.self)

        newConnection.invalidationHandler = { [weak self, weak newConnection] in
            guard let self, let conn = newConnection else { return }
            self.removeConnection(conn)
        }
        newConnection.interruptionHandler = { [weak self, weak newConnection] in
            guard let self, let conn = newConnection else { return }
            self.removeConnection(conn)
        }

        lock.lock()
        activeConnections.append(newConnection)
        lock.unlock()

        newConnection.resume()
        logger.info("Accepted XPC connection from host app.")
        return true
    }

    private func removeConnection(_ connection: NSXPCConnection) {
        lock.lock()
        activeConnections.removeAll { $0 === connection }
        lock.unlock()
    }

    // MARK: - FirewallExtensionProtocol

    func syncConfiguration(_ payloadData: Data, reply: @escaping (Bool) -> Void) {
        do {
            let payload = try JSONDecoder().decode(FirewallConfigurationPayload.self, from: payloadData)
            onConfigurationUpdated(payload)
            logger.info("Synchronized \(payload.rules.count) firewall rules (enabled=\(payload.isFirewallEnabled)).")
            reply(true)
        } catch {
            logger.error("Failed to decode FirewallConfigurationPayload: \(error.localizedDescription, privacy: .public)")
            reply(false)
        }
    }

    func ping(reply: @escaping (String) -> Void) {
        reply("MacFirewallExtension \(FirewallIPCConstants.extensionVersion)")
    }

    func fetchRecentEvents(reply: @escaping (Data) -> Void) {
        lock.lock()
        let snapshot = recentEvents
        lock.unlock()

        let data = (try? JSONEncoder().encode(snapshot)) ?? Data()
        reply(data)
    }
}
