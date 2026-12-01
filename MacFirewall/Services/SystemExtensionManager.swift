import AppKit
import Foundation
import NetworkExtension
import SystemExtensions
import os.log

enum ExtensionStatus: Equatable {
    case unknown
    case localDevMode
    case notInstalled
    case installing
    case needsUserApproval
    case installedDisabled
    case active
    case failed(String)

    var title: String {
        switch self {
        case .unknown: return "Checking…"
        case .localDevMode: return "Local Dev Mode (Monitor Only)"
        case .notInstalled: return "Not Installed"
        case .installing: return "Activating…"
        case .needsUserApproval: return "Needs Approval in System Settings"
        case .installedDisabled: return "Installed (Paused)"
        case .active: return "Active & Filtering"
        case .failed(let message): return "Error: \(message)"
        }
    }

    var isHealthy: Bool {
        self == .active
    }
}

/// Manages installation, activation, and lifecycle of the `MacFirewallExtension`
/// System Extension (`OSSystemExtensionManager`) and Content Filter (`NEFilterManager`).
@MainActor
final class SystemExtensionManager: NSObject, ObservableObject, OSSystemExtensionRequestDelegate {
    private let logger = Logger(subsystem: "com.macfirewall.app", category: "SystemExtensionManager")

    @Published private(set) var status: ExtensionStatus = .unknown
    @Published private(set) var isBusy: Bool = false

    var onFilterBecameActive: (() -> Void)?

    private var activeOperation: Operation?

    private enum Operation {
        case activate
        case deactivate
    }

    var isLocalDevBuild: Bool {
        #if LOCAL_DEV
        return true
        #else
        return false
        #endif
    }

    override init() {
        super.init()
        if isLocalDevBuild {
            status = .localDevMode
        }
    }

    func refreshStatus() {
        if isLocalDevBuild {
            status = .localDevMode
            return
        }

        NEFilterManager.shared().loadFromPreferences { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    self.logger.error("Failed to load NEFilterManager preferences: \(error.localizedDescription, privacy: .public)")
                    self.status = .notInstalled
                    return
                }

                let manager = NEFilterManager.shared()
                if manager.providerConfiguration == nil {
                    self.status = .notInstalled
                } else if manager.isEnabled {
                    self.status = .active
                    self.onFilterBecameActive?()
                } else {
                    self.status = .installedDisabled
                }
            }
        }
    }

    func activateAndEnableFirewall() {
        if isLocalDevBuild {
            status = .localDevMode
            return
        }

        isBusy = true
        status = .installing
        activeOperation = .activate

        let extensionID = FirewallIPCConstants.extensionBundleIdentifier()
        logger.info("Requesting activation of System Extension: \(extensionID, privacy: .public)")

        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: extensionID,
            queue: .main
        )
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func deactivateExtension() {
        if isLocalDevBuild {
            status = .localDevMode
            return
        }

        isBusy = true
        activeOperation = .deactivate
        setFilterEnabled(false) { [weak self] in
            guard let self else { return }
            let extensionID = FirewallIPCConstants.extensionBundleIdentifier()
            let request = OSSystemExtensionRequest.deactivationRequest(
                forExtensionWithIdentifier: extensionID,
                queue: .main
            )
            request.delegate = self
            OSSystemExtensionManager.shared.submitRequest(request)
        }
    }

    func setFilterEnabled(_ enabled: Bool, completion: (() -> Void)? = nil) {
        if isLocalDevBuild {
            completion?()
            return
        }

        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] loadError in
            if let loadError {
                Task { @MainActor [weak self] in
                    self?.status = .failed(loadError.localizedDescription)
                    self?.isBusy = false
                    completion?()
                }
                return
            }

            if manager.providerConfiguration == nil {
                let config = NEFilterProviderConfiguration()
                config.filterSockets = true
                config.filterPackets = false
                config.organization = "MacFirewall"
                manager.providerConfiguration = config
            }

            manager.localizedDescription = "MacFirewall Network Filter"
            manager.isEnabled = enabled

            manager.saveToPreferences { [weak self] saveError in
                Task { @MainActor [weak self] in
                    guard let self else {
                        completion?()
                        return
                    }
                    self.isBusy = false
                    if let saveError {
                        self.logger.error("Failed to save NEFilterManager preferences: \(saveError.localizedDescription, privacy: .public)")
                        self.status = .failed(saveError.localizedDescription)
                    } else if enabled {
                        self.status = .active
                        self.onFilterBecameActive?()
                    } else {
                        self.status = .installedDisabled
                    }
                    completion?()
                }
            }
        }
    }

    func openPrivacyAndSecuritySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - OSSystemExtensionRequestDelegate

    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor [weak self] in
            self?.logger.info("System Extension requires user approval in Privacy & Security.")
            self?.status = .needsUserApproval
            self?.isBusy = false
        }
    }

    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.logger.info("System Extension request finished with result: \(result.rawValue)")

            switch self.activeOperation {
            case .activate:
                self.setFilterEnabled(true)
            case .deactivate:
                self.isBusy = false
                self.status = .notInstalled
            case nil:
                self.isBusy = false
                self.refreshStatus()
            }
            self.activeOperation = nil
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.logger.error("System Extension request failed: \(error.localizedDescription, privacy: .public)")
            self.isBusy = false
            self.activeOperation = nil
            self.status = .failed(error.localizedDescription)
        }
    }
}
