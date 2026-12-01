import AppKit
import Combine
import SwiftUI

/// Manages the macOS menu bar status item (`NSStatusItem`), quick popover (`NSPopover`),
/// background-only (`accessory`) mode when minimized, and the main application window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let appState = AppState()

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var mainWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var eventMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()
        observeMenuBarUpdates()

        if appState.startMinimizedToMenuBar {
            NSApp.setActivationPolicy(.accessory)
        } else {
            showMainWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        appState.shutdown()
    }

    // MARK: - Window Management (Minimize to Menu Bar)

    func showMainWindow(section: SidebarSection? = nil) {
        if let section {
            appState.selectedSection = section
        }

        popover?.performClose(nil)
        NSApp.setActivationPolicy(.regular)

        if mainWindow == nil {
            let rootView = MainWindowView(
                onMinimizeToMenuBar: { [weak self] in
                    self?.minimizeToMenuBar()
                }
            )
            .environmentObject(appState)

            let hostingController = NSHostingController(rootView: rootView)
            let window = NSWindow(contentViewController: hostingController)
            window.title = "MacFirewall"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = false
            window.toolbarStyle = .unified
            window.setContentSize(NSSize(width: 1080, height: 700))
            window.minSize = NSSize(width: 860, height: 560)
            window.center()
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("MacFirewallMainWindow")
            self.mainWindow = window
        }

        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func minimizeToMenuBar() {
        mainWindow?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    // Intercept window close button so the app minimizes to the menu bar instead of quitting.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            minimizeToMenuBar()
            return false
        }
        return true
    }

    // MARK: - Status Bar & Popover

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        }
        self.statusItem = item
        updateStatusItemAppearance()
    }

    private func setupPopover() {
        let pop = NSPopover()
        pop.contentSize = NSSize(width: 360, height: 480)
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(
                onOpenDashboard: { [weak self] in
                    self?.showMainWindow(section: .overview)
                },
                onOpenSettings: { [weak self] in
                    self?.showMainWindow(section: .settings)
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
            .environmentObject(appState)
        )
        self.popover = pop
    }

    private func observeMenuBarUpdates() {
        Publishers.CombineLatest4(
            appState.$currentDownloadSpeed,
            appState.$currentUploadSpeed,
            appState.$menuBarDisplayMode,
            appState.$isFirewallEnabled
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.updateStatusItemAppearance()
        }
        .store(in: &cancellables)
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }

        if appState.showMenuBarIcon {
            let symbolName = appState.isFirewallEnabled
                ? "shield.lefthalf.filled"
                : "shield.slash"
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "MacFirewall")?
                .withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
            button.imagePosition = appState.menuBarTitleText.isEmpty ? .imageOnly : .imageLeading
        } else {
            button.image = nil
            button.imagePosition = .noImage
        }

        let speedText = appState.menuBarTitleText
        button.title = speedText.isEmpty ? "" : " \(speedText)"
        button.toolTip = "MacFirewall — \(appState.isFirewallEnabled ? "Firewall On" : "Firewall Paused")"
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
            stopGlobalClickMonitor()
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            startGlobalClickMonitor()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open MacFirewall", action: #selector(menuOpenDashboard), keyEquivalent: "o"))
        menu.addItem(NSMenuItem.separator())

        let toggleTitle = appState.isFirewallEnabled ? "Pause Firewall" : "Enable Firewall"
        menu.addItem(NSMenuItem(title: toggleTitle, action: #selector(menuToggleFirewall), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit MacFirewall", action: #selector(menuQuit), keyEquivalent: "q"))

        for item in menu.items {
            item.target = self
        }

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    private func startGlobalClickMonitor() {
        stopGlobalClickMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if self?.popover?.isShown == true {
                self?.popover?.performClose(nil)
                self?.stopGlobalClickMonitor()
            }
        }
    }

    private func stopGlobalClickMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    @objc private func menuOpenDashboard() {
        showMainWindow(section: .overview)
    }

    @objc private func menuToggleFirewall() {
        appState.isFirewallEnabled.toggle()
    }

    @objc private func menuOpenSettings() {
        showMainWindow(section: .settings)
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
