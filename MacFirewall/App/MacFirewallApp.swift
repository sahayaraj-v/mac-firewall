import SwiftUI

@main
struct MacFirewallApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Main window and menu bar popover are managed by AppDelegate so closing the window
        // smoothly hides the app into the menu bar (NSApp.setActivationPolicy(.accessory)).
        Settings {
            SettingsView()
                .environmentObject(appDelegate.appState)
                .frame(minWidth: 560, minHeight: 460)
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .windowArrangement) {
                Button("Minimize to Menu Bar") {
                    appDelegate.minimizeToMenuBar()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
    }
}
