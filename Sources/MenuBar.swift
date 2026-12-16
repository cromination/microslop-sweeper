// SPDX-License-Identifier: GPL-3.0-or-later
//
// The MicroslopSweeper icon in the menu bar: protection status, a quick scan,
// and shortcuts to open or quit the app.
//
// Built with AppKit's NSStatusItem, not SwiftUI's MenuBarExtra. MenuBarExtra
// writes its isInserted binding on every update, which made SwiftUI rebuild
// the app's menus in an endless loop (the hang in 1.1 to 1.3).

import AppKit
import SwiftUI

/// App-wide settings shown in the window. Each property announces a change
/// only when its value really changes, for the same reason.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private static let menuBarKey = "ShowMenuBarIcon"

    private init() {
        UserDefaults.standard.register(defaults: [Self.menuBarKey: true])
    }

    /// Show the icon in the menu bar. While it's shown, closing the window
    /// leaves MicroslopSweeper running there.
    var showMenuBarIcon: Bool {
        get { UserDefaults.standard.bool(forKey: Self.menuBarKey) }
        set {
            guard newValue != showMenuBarIcon else { return }
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.menuBarKey)
            StatusItemController.shared.update()
        }
    }
}

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    static let shared = StatusItemController()

    private var item: NSStatusItem?
    /// Set once the app has finished launching; the menu bar item isn't
    /// created before then.
    var isReady = false {
        didSet { if isReady { update() } }
    }

    private enum ScanState {
        case none
        case scanning
        case done(date: Date, total: Int, blocked: [MSApp])
    }
    private var scanState: ScanState = .none

    /// The app keeps running after its window closes while the icon is shown.
    static var keepsAppRunning: Bool {
        Installer.state == .installed
            && (AppSettings.shared.showMenuBarIcon || NotificationSweeper.shared.isEnabled)
    }

    /// Shows or hides the icon to match the settings. Only the copy installed
    /// in Applications shows it, so a copy opened from the disk image (for
    /// example, to update) doesn't add a second icon.
    func update() {
        guard isReady else { return }
        let visible = Self.keepsAppRunning
        if visible, item == nil {
            let newItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = newItem.button {
                let image = NSImage(named: "MenuBarIcon")
                    ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
                image?.isTemplate = true
                image?.size = NSSize(width: 18, height: 18)
                image?.accessibilityDescription = "MicroslopSweeper"
                button.image = image
                button.toolTip = "MicroslopSweeper"
            }
            let menu = NSMenu()
            menu.delegate = self
            menu.autoenablesItems = false
            newItem.menu = menu
            item = newItem
        } else if !visible, let existing = item {
            NSStatusBar.system.removeStatusItem(existing)
            item = nil
        }
    }

    // MARK: Menu (rebuilt each time it opens, so it's always current)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let model = SweeperModel.shared
        let notifications = NotificationSweeper.shared
        model.refreshStatus()

        menu.addItem(header("MicroslopSweeper"))

        // Protection status
        if model.protectionInstalled {
            menu.addItem(info("Protection is on", symbol: "checkmark.shield.fill", tint: .systemGreen))
            if let last = model.lastCheckText {
                menu.addItem(detail(last))
            }
        } else {
            menu.addItem(info("Protection is off", symbol: "shield.slash", tint: .secondaryLabelColor))
        }
        if notifications.isEnabled {
            menu.addItem(info(notifications.isTrusted ? "Dismissing Microsoft notifications"
                                                      : "Notifications: needs Accessibility permission",
                              symbol: "bell.slash", tint: notifications.isTrusted ? .labelColor : .systemOrange))
            if !notifications.isTrusted {
                menu.addItem(action("Allow in Accessibility Settings…", #selector(allowAccessibility)))
            }
        }

        // Quick scan
        menu.addItem(.separator())
        switch scanState {
        case .scanning:
            menu.addItem(info("Scanning…", symbol: "magnifyingglass", tint: .secondaryLabelColor))
        case .none:
            menu.addItem(action("Quick Scan", #selector(quickScan), symbol: "magnifyingglass"))
        case .done(let date, let total, let blocked):
            menu.addItem(action("Quick Scan Again", #selector(quickScan), symbol: "magnifyingglass"))
            if blocked.isEmpty {
                menu.addItem(info(total == 0 ? "No Microsoft apps found"
                                             : "No blocked apps found (\(total) other Microsoft app\(total == 1 ? "" : "s"))",
                                  symbol: "checkmark.circle", tint: .systemGreen))
            } else {
                let names = blocked.map(\.name).joined(separator: ", ")
                menu.addItem(info("\(blocked.count) blocked app\(blocked.count == 1 ? " is" : "s are") back: \(names)",
                                  symbol: "exclamationmark.triangle.fill", tint: .systemOrange))
                menu.addItem(action("Remove \(blocked.count == 1 ? "It" : "Them")…", #selector(removeBlocked), symbol: "trash"))
            }
            menu.addItem(detail("Scanned " + Self.relative(date)))
        }

        // App
        menu.addItem(.separator())
        menu.addItem(action("Open MicroslopSweeper", #selector(openApp), symbol: "macwindow"))
        menu.addItem(action("The Worst Offenders", #selector(openOffenders), symbol: "trophy"))
        let toggle = action("Dismiss Microsoft Notifications", #selector(toggleNotifications))
        toggle.state = notifications.isEnabled ? .on : .off
        menu.addItem(toggle)
        menu.addItem(.separator())
        let quit = action("Quit MicroslopSweeper", #selector(quitApp), symbol: "power")
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    // MARK: Actions

    @objc private func quickScan() {
        scanState = .scanning
        Task { @MainActor in
            let model = SweeperModel.shared
            await model.scan()
            scanState = .done(date: Date(), total: model.installed.count, blocked: model.blockedInstalled)
            // Reopen the menu so the result is visible straight away
            item?.button?.performClick(nil)
        }
    }

    @objc private func removeBlocked() {
        guard case .done(_, _, let blocked) = scanState, !blocked.isEmpty else { return }
        let model = SweeperModel.shared
        model.selected.formUnion(blocked.map(\.bundleID))
        AppDelegate.showMainWindow()
        model.confirmRemove = true      // the window asks to confirm, as usual
    }

    @objc private func openApp() { AppDelegate.showMainWindow() }
    @objc private func openOffenders() { AppDelegate.showOffenders() }
    @objc private func allowAccessibility() { NotificationSweeper.shared.requestPermission() }
    @objc private func toggleNotifications() { NotificationSweeper.shared.isEnabled.toggle() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    // MARK: Menu item helpers

    private func header(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
        ])
        item.isEnabled = false
        return item
    }

    private func info(_ title: String, symbol: String, tint: NSColor) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.labelColor,
            .font: NSFont.menuFont(ofSize: 0),
        ])
        item.image = Self.symbol(symbol, tint: tint)
        item.isEnabled = false
        return item
    }

    private func detail(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.secondaryLabelColor,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
        ])
        item.indentationLevel = 2
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ selector: Selector, symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        if let symbol { item.image = Self.symbol(symbol, tint: nil) }
        return item
    }

    private static func symbol(_ name: String, tint: NSColor?) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        guard let tint else { return image }
        let config = NSImage.SymbolConfiguration(paletteColors: [tint])
        return image.withSymbolConfiguration(config)
    }

    private static func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: Date())
    }
}
