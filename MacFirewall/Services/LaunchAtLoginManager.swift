import Foundation
import ServiceManagement
import os.log

/// Manages launching MacFirewall automatically at user login via `SMAppService`.
@MainActor
final class LaunchAtLoginManager: ObservableObject {
    private let logger = Logger(subsystem: "com.macfirewall.app", category: "LaunchAtLoginManager")

    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var lastError: String?

    init() {
        refresh()
    }

    func refresh() {
        isEnabled = (SMAppService.mainApp.status == .enabled)
    }

    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
        } catch {
            logger.error("Failed to update Launch at Login: \(error.localizedDescription, privacy: .public)")
            lastError = error.localizedDescription
            refresh()
        }
    }
}
