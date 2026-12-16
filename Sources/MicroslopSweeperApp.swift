// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import AppKit

@main
struct MicroslopSweeperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // Plain references, deliberately not @StateObject/@ObservedObject: the app's
    // top level watches nothing, so its menus are built once and a change in
    // either object can never make SwiftUI rebuild the menu bar in a loop (the
    // hang in 1.1 to 1.3). The window's views still watch them and update.
    private let model = SweeperModel.shared
    private let notifications = NotificationSweeper.shared
    private let settings = AppSettings.shared

    var body: some Scene {
        WindowGroup("MicroslopSweeper", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(notifications)
                .environmentObject(settings)
                // Tall enough for the header, all five settings, the install
                // banner, a usable app list and the footer buttons. macOS
                // enlarges a smaller saved window to this on launch.
                .frame(minWidth: 760, idealWidth: 820, minHeight: 750, idealHeight: 800)
        }
        .defaultSize(width: 820, height: 800)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandGroup(after: .appInfo) {
                Button("Finish Installing…") {
                    model.openInstallSheetIfNeeded()
                }

                Button("Uninstall MicroslopSweeper…") {
                    model.confirmUninstall = true
                }
            }
            CommandMenu("Sweep") {
                Button("Scan for Microsoft Apps") {
                    Task { await model.scan() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Show Activity") {
                    model.loadActivity()
                    model.showActivity = true
                }
                .keyboardShortcut("l", modifiers: .command)

                Button("The Worst Offenders") {
                    AppDelegate.showOffenders()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Divider()

                Button("Turn Off Background Protection…") {
                    model.confirmTurnOff = true
                }

                Button("Uninstall MicroslopSweeper…") {
                    model.confirmUninstall = true
                }
            }
        }

        // "The Worst Offenders", a Wrapped-style story in its own window
        Window("The Worst Offenders", id: "offenders") {
            OffendersView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 700)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var observers: [NSObjectProtocol] = []

    /// Windows that belong to the app's interface (not the menu bar item)
    static var mainWindows: [NSWindow] {
        NSApp.windows.filter { $0.styleMask.contains(.titled) && $0.isVisible }
    }

    /// Set by the main window when it first appears, so the menu bar item
    /// can open a new window after the last one was closed.
    static var openMainWindowAction: OpenWindowAction?

    static func showOffenders() {
        NSApp.setActivationPolicy(.regular)
        if let openWindow = openMainWindowAction {
            openWindow(id: "offenders")
        } else {
            showMainWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    static func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if let window = NSApp.windows.first(where: { $0.styleMask.contains(.titled) && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else if let openWindow = openMainWindowAction {
            openWindow(id: "main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        StatusItemController.shared.isReady = true

        // Opened at login: start quietly in the menu bar
        if Self.launchedAsLoginItem && StatusItemController.keepsAppRunning {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                Self.mainWindows.forEach { $0.close() }
                NSApp.setActivationPolicy(.accessory)
            }
        }

        let center = NotificationCenter.default
        // Window closed while the menu bar icon is shown: leave the Dock, stay in the menu bar
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            Task { @MainActor in
                guard StatusItemController.keepsAppRunning,
                      closing?.styleMask.contains(.titled) == true else { return }
                if Self.mainWindows.filter({ $0 !== closing }).isEmpty {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        })
        // A window opened again (Dock, Finder, menu bar): back to a normal app
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            Task { @MainActor in
                if (note.object as? NSWindow)?.styleMask.contains(.titled) == true,
                   NSApp.activationPolicy() != .regular {
                    NSApp.setActivationPolicy(.regular)
                }
            }
        })
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar while its icon is shown
        !StatusItemController.keepsAppRunning
    }

    /// True when macOS opened the app at login
    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == AEEventID(kAEOpenApplication)
            && event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}
