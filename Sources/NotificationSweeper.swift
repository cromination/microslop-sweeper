// SPDX-License-Identifier: GPL-3.0-or-later
//
// Closes macOS notifications about Microsoft apps installing themselves, such
// as "Spotlight Importer Extension Added: Microsoft Outlook added 1 Spotlight
// importer extension."
//
// macOS has no public way for one app to remove another app's notifications,
// so this uses the Accessibility interface: it reads the alerts Notification
// Center is showing and presses their Close button, the same as clicking it.
// That needs Accessibility permission (System Settings > Privacy & Security >
// Accessibility), and MicroslopSweeper has to be running.

import AppKit
import ApplicationServices
import ServiceManagement

struct DismissedNote: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let text: String
}

enum NotificationMatcher {
    /// Phrases macOS uses in alerts about apps adding background items,
    /// login items or extensions.
    static let systemPhrases = [
        "login item", "background item", "extension added", "importer extension",
        "added 1 ", "added an item", "added items", "can run in the background",
        "login items & extensions", "allow in the background", "background task",
    ]

    /// Microsoft apps whose own notifications are closed. Apps people commonly
    /// keep, like Teams, OneDrive and Defender, are deliberately left out.
    static let microsoftApps = [
        "Microsoft Outlook", "Microsoft Word", "Microsoft Excel", "Microsoft PowerPoint",
        "Microsoft OneNote", "Microsoft Edge", "Microsoft 365 Copilot", "Microsoft Copilot",
        "Microsoft AutoUpdate", "Microsoft Update Assistant",
    ]

    /// texts: the alert's text pieces in on-screen order (app or title first).
    static func shouldDismiss(_ texts: [String]) -> Bool {
        let joined = texts.joined(separator: "\n")
        let lower = joined.lowercased()
        guard lower.contains("microsoft") else { return false }

        // A system alert about a Microsoft app adding something
        if systemPhrases.contains(where: { lower.contains($0) }) { return true }

        // An alert posted by one of the Microsoft apps being removed: its
        // name is the first thing in the alert
        let first = texts.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return microsoftApps.contains { first.hasPrefix($0) }
    }
}

@MainActor
final class NotificationSweeper: ObservableObject {
    static let shared = NotificationSweeper()
    private static let enabledKey = "DismissMicrosoftNotifications"

    /// Turns the feature on or off. On also keeps the app running in the
    /// menu bar and opens it at login.
    ///
    /// Not @Published: @Published announces a change on every write, even of
    /// the same value, and a SwiftUI control that writes its value back on
    /// each update then never stops updating (the hang in 1.1 to 1.3). This
    /// announces only real changes.
    private var enabled: Bool
    var isEnabled: Bool {
        get { enabled }
        set {
            guard newValue != enabled else { return }
            objectWillChange.send()
            enabled = newValue
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue && !AXIsProcessTrusted() { requestPermission() }
            apply()
        }
    }
    @Published private(set) var isTrusted = AXIsProcessTrusted()
    @Published private(set) var dismissed: [DismissedNote] = []
    @Published private(set) var loginItemNeedsApproval = false

    private var timer: Timer?

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        apply()
        // After an update, macOS needs the permission given again
        if isEnabled && !isTrusted && Installer.state == .installed {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.requestPermission()
            }
        }
    }

    var statusText: String {
        if !isEnabled {
            return "Closes alerts like \u{201C}Spotlight Importer Extension Added\u{201D} for Microsoft apps, and opens MicroslopSweeper at login."
        }
        if Installer.state != .installed {
            return "Starts once MicroslopSweeper is installed in Applications."
        }
        if !isTrusted {
            return "Needs Accessibility permission. Click Allow, then turn on MicroslopSweeper. After an update, turn it off and on again."
        }
        if loginItemNeedsApproval {
            return "On, but won't start at login until you allow it in Login Items & Extensions."
        }
        let n = dismissed.count
        return n == 0
            ? "On. Watching for Microsoft alerts."
            : "On. Closed \(n) alert\(n == 1 ? "" : "s") since MicroslopSweeper opened."
    }

    // MARK: Permission

    func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        isTrusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if !isTrusted { openAccessibilitySettings() }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openLoginItemsSettings() {
        if #available(macOS 13.0, *) { SMAppService.openSystemSettingsLoginItems() }
    }

    // MARK: Start and stop

    /// Re-checks whether this copy is installed and starts or stops the
    /// background work to match (for example, right after Finish Installing).
    func refresh() { apply() }

    private func apply() {
        timer?.invalidate()
        timer = nil
        // Only the copy installed in Applications runs in the background and
        // registers as a login item. A copy opened from the disk image (for
        // example, to update) leaves both alone.
        let installed = Installer.state == .installed
        // Show or hide the menu bar item (it also stays for "Show in menu bar")
        StatusItemController.shared.update()
        guard installed else { return }
        if isEnabled {
            let t = Timer(timeInterval: 1.5, repeats: true) { _ in
                Task { @MainActor in NotificationSweeper.shared.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
            tick()
        }
        updateLoginItem()
    }

    private func updateLoginItem() {
        let service = SMAppService.mainApp
        do {
            if isEnabled {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            NSLog("MicroslopSweeper: login item change failed: \(error.localizedDescription)")
        }
        let needsApproval = isEnabled && service.status == .requiresApproval
        if needsApproval != loginItemNeedsApproval { loginItemNeedsApproval = needsApproval }
    }

    private func tick() {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted { isTrusted = trusted }
        guard trusted else { return }
        sweep()
    }

    // MARK: Finding and closing alerts

    private func sweep() {
        guard let nc = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return }
        let app = AXUIElementCreateApplication(nc.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var budget = 800   // never walk more than this many elements per pass
        for window in Self.elements(app, "AXWindows") {
            visit(window, depth: 0, budget: &budget)
        }
    }

    private func visit(_ element: AXUIElement, depth: Int, budget: inout Int) {
        budget -= 1
        guard budget > 0, depth < 14 else { return }

        // An alert is an element with a Close action
        if let close = Self.actions(element).first(where: Self.isCloseAction) {
            var texts: [String] = []
            var textBudget = 60
            Self.collectText(element, depth: 0, into: &texts, budget: &textBudget)
            if NotificationMatcher.shouldDismiss(texts) {
                if AXUIElementPerformAction(element, close as CFString) == .success {
                    record(texts)
                }
            }
            return   // don't look inside an alert for more alerts
        }
        for child in Self.elements(element, "AXChildren") {
            visit(child, depth: depth + 1, budget: &budget)
        }
    }

    private func record(_ texts: [String]) {
        let summary = texts.filter { !$0.isEmpty }.prefix(3).joined(separator: " – ")
        dismissed.insert(DismissedNote(date: Date(), text: summary), at: 0)
        if dismissed.count > 50 { dismissed.removeLast(dismissed.count - 50) }
        NSLog("MicroslopSweeper closed notification: \(summary)")
        // Kept for "The Worst Offenders"
        OffenseLog.recordAlert(texts: texts)
    }

    // MARK: Accessibility helpers

    /// Close actions look like "AXClose" or, on recent macOS, a custom action
    /// such as "Name:Close\nTarget:0x0\nSelector:(null)".
    private static func isCloseAction(_ name: String) -> Bool {
        let n = name.lowercased()
        return n == "axclose" || n.hasPrefix("name:close") || n.contains("name:clear") || n == "axdismiss"
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else { return [] }
        return array
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let list = names as? [String] else { return [] }
        return list
    }

    private static func collectText(_ element: AXUIElement, depth: Int, into out: inout [String], budget: inout Int) {
        budget -= 1
        guard budget > 0, depth < 8 else { return }
        for attribute in ["AXTitle", "AXValue", "AXDescription"] {
            if let s = string(element, attribute)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !s.isEmpty, !out.contains(s) {
                out.append(s)
            }
        }
        for child in elements(element, "AXChildren") {
            collectText(child, depth: depth + 1, into: &out, budget: &budget)
        }
    }
}
