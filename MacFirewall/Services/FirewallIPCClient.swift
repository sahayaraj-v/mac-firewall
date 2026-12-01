import Foundation
import os.log

/// XPC client in the Host App that pushes firewall rule updates to `MacFirewallExtension`
/// and receives real-time connection events and flow byte reports.
final class FirewallIPCClient: NSObject, FirewallAppProtocol {
    private let logger = Logger(subsystem: "com.macfirewall.app", category: "FirewallIPCClient")
    private let queue = DispatchQueue(label: "com.macfirewall.ipc.client")
    private var connection: NSXPCConnection?

    var onFirewallEvent: ((FirewallEvent) -> Void)?
    var onFlowMetrics: (([FlowMetricReport]) -> Void)?
    var onConnectionStateChanged: ((Bool) -> Void)?

    private var isConnected = false {
        didSet {
            if isConnected != oldValue {
                let connected = isConnected
                DispatchQueue.main.async { [weak self] in
                    self?.onConnectionStateChanged?(connected)
                }
            }
        }
    }

    func connect() {
        #if LOCAL_DEV
        return
        #else
        queue.async { [weak self] in
            self?.ensureConnectionLocked()
            self?.pingLocked()
        }
        #endif
    }

    func disconnect() {
        queue.async { [weak self] in
            self?.connection?.invalidate()
            self?.connection = nil
            self?.isConnected = false
        }
    }

    func syncConfiguration(_ payload: FirewallConfigurationPayload) {
        #if LOCAL_DEV
        return
        #else
        guard let data = try? JSONEncoder().encode(payload) else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.ensureConnectionLocked()
            let proxy = self.connection?.remoteObjectProxyWithErrorHandler { [weak self] error in
                self?.logger.error("XPC syncConfiguration error: \(error.localizedDescription, privacy: .public)")
                self?.isConnected = false
            } as? FirewallExtensionProtocol

            proxy?.syncConfiguration(data) { [weak self] success in
                self?.isConnected = success
            }
        }
        #endif
    }

    func fetchRecentEvents(completion: @escaping ([FirewallEvent]) -> Void) {
        #if LOCAL_DEV
        completion([])
        return
        #else
        queue.async { [weak self] in
            guard let self else {
                completion([])
                return
            }
            self.ensureConnectionLocked()
            let proxy = self.connection?.remoteObjectProxyWithErrorHandler { _ in
                completion([])
            } as? FirewallExtensionProtocol

            proxy?.fetchRecentEvents { data in
                let events = (try? JSONDecoder().decode([FirewallEvent].self, from: data)) ?? []
                completion(events)
            }
        }
        #endif
    }

    // MARK: - Private Connection Handling

    private func ensureConnectionLocked() {
        if connection != nil { return }

        let serviceName = FirewallIPCConstants.machServiceName()
        let xpc = NSXPCConnection(machServiceName: serviceName, options: [])
        xpc.remoteObjectInterface = NSXPCInterface(with: FirewallExtensionProtocol.self)
        xpc.exportedInterface = NSXPCInterface(with: FirewallAppProtocol.self)
        xpc.exportedObject = self

        xpc.invalidationHandler = { [weak self] in
            self?.queue.async {
                self?.connection = nil
                self?.isConnected = false
            }
        }
        xpc.interruptionHandler = { [weak self] in
            self?.queue.async {
                self?.isConnected = false
            }
        }

        xpc.resume()
        self.connection = xpc
    }

    private func pingLocked() {
        let proxy = connection?.remoteObjectProxyWithErrorHandler { [weak self] _ in
            self?.isConnected = false
        } as? FirewallExtensionProtocol

        proxy?.ping { [weak self] version in
            self?.logger.info("Connected to System Extension: \(version, privacy: .public)")
            self?.isConnected = true
        }
    }

    // MARK: - FirewallAppProtocol

    func didRecordFirewallEvent(_ eventData: Data) {
        guard let event = try? JSONDecoder().decode(FirewallEvent.self, from: eventData) else { return }
        onFirewallEvent?(event)
    }

    func didRecordFlowMetrics(_ metricsData: Data) {
        guard let metrics = try? JSONDecoder().decode([FlowMetricReport].self, from: metricsData) else { return }
        onFlowMetrics?(metrics)
    }
}
