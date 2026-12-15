// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import AppKit

// MARK: - Paths shared with the scripts

enum Paths {
    static let daemonPlist = "/Library/LaunchDaemons/com.local.remove-ms-apps.plist"
    static let confDir = "/Library/Application Support/MicroslopSweeper"
    static let targets = confDir + "/targets.txt"
    static let settings = confDir + "/settings.conf"
    static let log = "/var/log/remove-ms-apps.log"
    static let lastRun = "/var/log/remove-ms-apps.lastrun"
}

// MARK: - Model types

struct MSApp: Identifiable, Hashable, Sendable {
    let bundleID: String
    let name: String
    let path: String?          // nil = not installed (only on the block list)
    let version: String?
    var size: Int64?
    var isRunning: Bool

    var id: String { path ?? "missing:" + bundleID }
    var isInstalled: Bool { path != nil }
}

struct TargetEntry: Sendable {
    let id: String             // bundle ID; a trailing * matches a prefix
    let name: String
}

enum AutoUpdateMode: String, CaseIterable, Identifiable {
    case leave, silence, remove
    var id: String { rawValue }
    var title: String {
        switch self {
        case .leave: return "Leave On"
        case .silence: return "Silence"
        case .remove: return "Remove"
        }
    }
    var caption: String {
        switch self {
        case .leave: return "Microsoft AutoUpdate runs as normal."
        case .silence: return "Stops it running in the background and popping up."
        case .remove: return "Deletes it. Other Microsoft apps, like Teams, won't get updates."
        }
    }
}

struct Banner: Equatable {
    enum Kind { case success, warning, error }
    let kind: Kind
    let title: String
    var detail: String? = nil
    var showsPermissionsButton = false
}

enum Defaults {
    static let targets: [TargetEntry] = [
        TargetEntry(id: "com.microsoft.edgemac", name: "Microsoft Edge"),
        TargetEntry(id: "com.microsoft.Word", name: "Microsoft Word"),
        TargetEntry(id: "com.microsoft.Excel", name: "Microsoft Excel"),
        TargetEntry(id: "com.microsoft.Powerpoint", name: "Microsoft PowerPoint"),
        TargetEntry(id: "com.microsoft.Outlook", name: "Microsoft Outlook"),
        TargetEntry(id: "com.microsoft.onenote.mac", name: "Microsoft OneNote"),
        TargetEntry(id: "com.microsoft.m365copilot*", name: "Microsoft 365 Copilot"),
    ]
}

/// Same rules as valid_target in remove-ms-apps.sh: a Microsoft bundle ID made of
/// letters, digits, dots and dashes, with at most one * at the end.
func isValidTarget(_ id: String) -> Bool {
    let t = id.lowercased()
    let base = t.hasSuffix("*") ? String(t.dropLast()) : t
    guard t.hasPrefix("com.microsoft."), base.count >= 17 else { return false }
    guard !base.contains(".."), !base.hasSuffix(".") else { return false }
    let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
    return base.allSatisfy { allowed.contains($0) }
}

/// Bundle ID match, case-insensitive; a trailing * in the pattern matches a prefix.
func bundleID(_ bid: String, matches pattern: String) -> Bool {
    let b = bid.lowercased()
    let p = pattern.lowercased()
    if p.hasSuffix("*") { return b.hasPrefix(String(p.dropLast())) }
    return b == p
}

// MARK: - Scanning (runs off the main thread)

enum AppScanner {
    static func findMicrosoftApps(running: Set<String>) -> [MSApp] {
        let fm = FileManager.default
        let dirs = [
            URL(fileURLWithPath: "/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
        var apps: [MSApp] = []
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for item in items {
                if item.pathExtension == "app" {
                    if let app = makeApp(item, running: running) { apps.append(app) }
                } else if !item.lastPathComponent.hasPrefix("."),
                          (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          let sub = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil) {
                    // One level down, e.g. /Applications/Microsoft/...
                    for s in sub where s.pathExtension == "app" {
                        if let app = makeApp(s, running: running) { apps.append(app) }
                    }
                }
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func makeApp(_ url: URL, running: Set<String>) -> MSApp? {
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: infoURL),
              let bid = info["CFBundleIdentifier"] as? String,
              bid.lowercased().hasPrefix("com.microsoft.") else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        let version = info["CFBundleShortVersionString"] as? String
        return MSApp(bundleID: bid, name: name, path: url.path, version: version,
                     size: nil, isRunning: running.contains(bid))
    }

    static func folderSize(_ path: String) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: path),
                                                      includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        while let file = en.nextObject() as? URL {
            if let v = try? file.resourceValues(forKeys: Set(keys)) {
                total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            }
        }
        return total
    }
}

// MARK: - Running the helper as root

enum PrivilegedResult {
    case success(String)
    case cancelled
    case failure(String)
}

enum Privileged {
    /// Runs Resources/helper.sh with the given arguments as root. macOS shows
    /// its standard administrator password prompt.
    static func run(_ args: [String]) async -> PrivilegedResult {
        guard let helper = Bundle.main.url(forResource: "helper", withExtension: "sh")?.path else {
            return .failure("The helper script is missing from the app. Rebuild it with build.sh.")
        }
        guard scriptsAreLocked() else {
            return .failure(notLockedMessage)
        }
        return await runAsRoot(["/bin/bash", helper] + args)
    }

    /// The password prompt currently waiting, so the user can cancel it.
    private static var current: Process?
    private static let lock = NSLock()

    /// Stops a privileged command that's waiting (for example, on a password
    /// prompt that ended up behind other windows).
    static func cancelCurrent() {
        lock.lock(); let p = current; lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    /// Runs a command (argv[0] is the program) as root through the macOS
    /// administrator password prompt.
    static func runAsRoot(_ argv: [String]) async -> PrivilegedResult {
        let result = await withCheckedContinuation { (cont: CheckedContinuation<PrivilegedResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", appleScript] + argv

                // Read output and errors at the same time, so a lot of one
                // can never block the other
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                var outData = Data(), errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }

                lock.lock(); current = process; lock.unlock()
                do {
                    try process.run()
                } catch {
                    try? out.fileHandleForWriting.close()
                    try? err.fileHandleForWriting.close()
                    lock.lock(); current = nil; lock.unlock()
                    cont.resume(returning: .failure(error.localizedDescription))
                    return
                }
                process.waitUntilExit()
                group.wait()
                lock.lock(); current = nil; lock.unlock()

                // do shell script returns \r line endings
                let output = String(decoding: outData, as: UTF8.self).replacingOccurrences(of: "\r", with: "\n")
                let error = String(decoding: errData, as: UTF8.self)
                if process.terminationStatus == 0 {
                    cont.resume(returning: .success(output))
                } else if error.contains("-128") || process.terminationReason == .uncaughtSignal {
                    cont.resume(returning: .cancelled)
                } else {
                    cont.resume(returning: .failure(error.trimmingCharacters(in: .whitespacesAndNewlines)))
                }
            }
        }
        // Come back to the front once the password prompt has gone
        await MainActor.run { NSApp.activate(ignoringOtherApps: true) }
        return result
    }

    static let notLockedMessage = """
    MicroslopSweeper isn't fully installed yet, so it won't run its scripts as administrator. \
    Choose MicroslopSweeper > Finish Installing… to set it up.
    """

    /// The helper runs as root, so it must not be changeable without a password:
    /// the scripts and the folders holding them must be owned by root and not
    /// writable by anyone else.
    static func scriptsAreLocked() -> Bool { lockProblem() == nil }

    /// nil if the app is locked; otherwise a plain description of the first
    /// file or folder that isn't.
    static func lockProblem() -> String? {
        guard let res = Bundle.main.resourceURL else { return "The app's Resources folder is missing." }
        var paths = [
            res.appendingPathComponent("helper.sh").path,
            res.appendingPathComponent("remove-ms-apps.sh").path,
            res.appendingPathComponent("com.local.remove-ms-apps.plist").path,
            res.appendingPathComponent("uninstall.sh").path,
        ]
        // Every folder from Resources up to the .app bundle
        var dir = res.standardizedFileURL
        let bundle = Bundle.main.bundleURL.standardizedFileURL.path
        for _ in 0..<8 {
            paths.append(dir.path)
            if dir.path == bundle || dir.path == "/" { break }
            dir = dir.deletingLastPathComponent().standardizedFileURL
        }
        for path in paths {
            let name = path.hasPrefix(bundle) ? String(path.dropFirst(bundle.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : path
            let label = name.isEmpty ? "The app" : name
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
                return "\(label) is missing. Download MicroslopSweeper again."
            }
            if (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                return "\(label) is a link."
            }
            if (attrs[.ownerAccountID] as? NSNumber)?.intValue != 0 {
                let owner = attrs[.ownerAccountName] as? String ?? "another user"
                return "\(label) is owned by \(owner), not the system."
            }
            if let perms = attrs[.posixPermissions] as? NSNumber, perms.intValue & 0o022 != 0 {
                return "\(label) can be changed by other users."
            }
        }
        return nil
    }

    // Arguments are passed via argv and quoted by AppleScript, so paths with
    // spaces or quotes are safe.
    private static let appleScript = """
    on run argv
        -- Bring this prompt to the front so it can't end up behind other windows
        try
            activate
        end try
        set cmd to quoted form of (item 1 of argv)
        repeat with i from 2 to (count of argv)
            set cmd to cmd & " " & quoted form of (item i of argv)
        end repeat
        do shell script cmd with prompt "MicroslopSweeper needs your administrator password to make changes." with administrator privileges
    end run
    """
}

// MARK: - Installing (first launch)

enum Installer {
    static let destination = "/Applications/MicroslopSweeper.app"

    enum State {
        case installed        // in /Applications and owned by root
        case needsLock        // in /Applications, but other programs could change it
        case needsMove        // running from the disk image, Downloads, etc.
    }

    static var state: State {
        let here = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath().path
        guard here == destination else { return .needsMove }
        return Privileged.scriptsAreLocked() ? .installed : .needsLock
    }

    static var thisVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    /// Version of the copy already in /Applications, if there is one. Read
    /// straight from disk, since Bundle caches what it has already loaded.
    static var installedVersion: String? {
        let info = NSDictionary(contentsOfFile: destination + "/Contents/Info.plist")
        return info?["CFBundleShortVersionString"] as? String
    }

    /// This copy is a different build from the one in /Applications.
    static var isUpdate: Bool { state == .needsMove && installedVersion != nil }

    /// True if the installed copy is newer than this one.
    static var isDowngrade: Bool {
        guard let installed = installedVersion else { return false }
        return installed.compare(thisVersion, options: .numeric) == .orderedDescending
    }

    /// Quits every other running copy of MicroslopSweeper, including one
    /// that's only in the menu bar, so it can be replaced. Asks politely
    /// first, then force quits anything still running after 5 seconds.
    static func quitOtherCopies() async {
        let me = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? "com.local.microslopsweeper"
        func others() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != me && !$0.isTerminated }
        }
        guard !others().isEmpty else { return }
        others().forEach { $0.terminate() }
        for _ in 0..<20 {
            if others().isEmpty { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        others().forEach { $0.forceTerminate() }
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    /// Copies this app into /Applications (unless it's already there), then
    /// makes it owned by root so no other program can change the scripts it
    /// runs as administrator. $1 is this app's current location.
    private static let script = #"""
    set -eu
    src="$1"
    dst="/Applications/MicroslopSweeper.app"
    if [ "$src" != "$dst" ]; then
      [ -x "$src/Contents/MacOS/MicroslopSweeper" ] || { echo "Not the MicroslopSweeper app: $src" >&2; exit 1; }
      # Stop any copy still running from Applications, for any user, so it
      # can be replaced. This copy runs from elsewhere, so it isn't matched.
      if pgrep -f "^$dst/Contents/MacOS/" >/dev/null 2>&1; then
        pkill -f "^$dst/Contents/MacOS/" || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do
          pgrep -f "^$dst/Contents/MacOS/" >/dev/null 2>&1 || break
          sleep 0.5
        done
        pkill -9 -f "^$dst/Contents/MacOS/" || true
      fi
      rm -rf "$dst"
      ditto "$src" "$dst"
      # macOS treats a new build as a different app for Accessibility, so
      # the old permission no longer works. Clear it so it can be given again.
      tccutil reset Accessibility com.local.microslopsweeper >/dev/null 2>&1 || true
    fi
    [ -d "$dst" ] && [ ! -L "$dst" ] || { echo "Install failed" >&2; exit 1; }
    if ! out="$(chown -R root:wheel "$dst" 2>&1 && chmod -R go-w "$dst" 2>&1)"; then
      case "$out" in
        *"not permitted"*) echo "macOS blocked the change (App Management)." >&2 ;;
        *) echo "$out" >&2 ;;
      esac
      exit 1
    fi
    # Check it worked
    [ "$(stat -f %u "$dst")" = 0 ] || { echo "The app is still not owned by the system." >&2; exit 1; }
    rm -rf "/Applications/App Sweeper.app"
    """#

    static func install() async -> PrivilegedResult {
        await Privileged.runAsRoot(["/bin/bash", "-c", script, "install", Bundle.main.bundlePath])
    }

    /// Opens the installed copy and quits this one.
    static func relaunchInstalledCopy() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: destination), configuration: config) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}

// MARK: - View model

@MainActor
final class SweeperModel: ObservableObject {
    static let shared = SweeperModel()

    @Published var installed: [MSApp] = []
    @Published var notInstalled: [MSApp] = []
    @Published var selected: Set<String> = []     // bundle IDs
    @Published var isScanning = false
    @Published var hasScanned = false
    @Published var isWorking = false

    @Published var keepProtected = true
    @Published var autoUpdateMode: AutoUpdateMode = .silence
    @Published var notify = true

    @Published var protectionInstalled = false
    @Published var lastCheck: Date?
    @Published var banner: Banner?

    @Published var showActivity = false
    @Published var confirmRemove = false
    @Published var confirmTurnOff = false
    @Published var confirmUninstall = false
    @Published var showInstallSheet = false
    @Published var installError: String?
    @Published var installState: Installer.State = .installed
    @Published var activityLog = ""

    private var seen: Set<String> = []

    init() {
        refreshStatus()
        loadSettings()
        installState = Installer.state
        showInstallSheet = installState != .installed
    }

    // MARK: Derived

    var allRows: [MSApp] { installed + notInstalled }
    var selectedRows: [MSApp] { allRows.filter { selected.contains($0.bundleID) } }
    var installedSelected: [MSApp] { installed.filter { selected.contains($0.bundleID) } }

    var lastCheckText: String? {
        guard let lastCheck else { return nil }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return "Last check " + f.localizedString(for: lastCheck, relativeTo: Date())
    }

    var removeMessage: String {
        let names = installedSelected.map(\.name).joined(separator: ", ")
        var text = names + "\n\nOpen apps will be quit first. You'll be asked for your administrator password."
        if keepProtected { text += " Background protection will keep them removed if they come back." }
        return text
    }

    func binding(for bundleID: String) -> Binding<Bool> {
        Binding(
            get: { self.selected.contains(bundleID) },
            set: { on in
                if on { self.selected.insert(bundleID) } else { self.selected.remove(bundleID) }
            }
        )
    }

    func selectAll() { selected = Set(allRows.map(\.bundleID)) }
    func selectNone() { selected.removeAll() }

    // MARK: Status and settings

    func refreshStatus() {
        // Only publish real changes, so views (and the app's menus) aren't
        // rebuilt for nothing
        let installed = FileManager.default.fileExists(atPath: Paths.daemonPlist)
        if installed != protectionInstalled { protectionInstalled = installed }
        var check: Date?
        if let text = try? String(contentsOfFile: Paths.lastRun, encoding: .utf8) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            check = f.date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if check != lastCheck { lastCheck = check }
    }

    private func loadSettings() {
        guard let text = try? String(contentsOfFile: Paths.settings, encoding: .utf8) else { return }
        var values: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { values[parts[0]] = parts[1] }
        }
        notify = values["NOTIFY"] != "0"
        if values["REMOVE_MAU"] == "1" {
            autoUpdateMode = .remove
        } else if values["SILENCE_MAU"] == "0" {
            autoUpdateMode = .leave
        } else {
            autoUpdateMode = .silence
        }
        keepProtected = protectionInstalled
    }

    /// Installed apps that are on the block list (they came back, or the
    /// background job hasn't removed them yet). Up to date after scan().
    var blockedInstalled: [MSApp] {
        let targets = Self.readTargets()
        let copilot = targets.contains { $0.id.localizedCaseInsensitiveContains("copilot") }
        return installed.filter { app in
            targets.contains { bundleID(app.bundleID, matches: $0.id) }
                || (copilot && app.name.localizedCaseInsensitiveContains("copilot"))
        }
    }

    static func readTargets() -> [TargetEntry] {
        guard let text = try? String(contentsOfFile: Paths.targets, encoding: .utf8) else {
            return Defaults.targets
        }
        var out: [TargetEntry] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let id = parts[0]
            guard isValidTarget(id) else { continue }
            let name = parts.count > 1 ? parts[1] : (Defaults.targets.first { $0.id == id }?.name ?? id)
            out.append(TargetEntry(id: id, name: name))
        }
        return out
    }

    func loadActivity() {
        guard let text = try? String(contentsOfFile: Paths.log, encoding: .utf8) else {
            activityLog = ""
            return
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).suffix(300).reversed()
        activityLog = lines.joined(separator: "\n")
    }

    // MARK: Scan

    func scan(keepBanner: Bool = false) async {
        guard !isScanning else { return }
        isScanning = true
        if !keepBanner { banner = nil }

        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let found = await Task.detached(priority: .userInitiated) {
            AppScanner.findMicrosoftApps(running: running)
        }.value
        let targets = Self.readTargets()

        installed = found
        notInstalled = targets
            .filter { t in !found.contains { bundleID($0.bundleID, matches: t.id) } }
            .map { MSApp(bundleID: $0.id, name: $0.name, path: nil, version: nil, size: nil, isRunning: false) }

        // Keep the user's choices across rescans; pre-select newly seen apps
        // that are on the block list.
        let copilotTargeted = targets.contains { $0.id.localizedCaseInsensitiveContains("copilot") }
        let allIDs = Set(allRows.map(\.bundleID))
        var newSelection = selected.intersection(allIDs)
        for app in allRows where !seen.contains(app.bundleID) {
            let targeted = !app.isInstalled
                || targets.contains { bundleID(app.bundleID, matches: $0.id) }
                || (copilotTargeted && app.name.localizedCaseInsensitiveContains("copilot"))
            if targeted { newSelection.insert(app.bundleID) }
        }
        seen.formUnion(allIDs)
        selected = newSelection

        hasScanned = true
        isScanning = false
        refreshStatus()

        // Blocked apps that are installed again mean the background job didn't
        // remove them (for example, macOS blocked it). Point the user to Remove.
        if !keepBanner, protectionInstalled, FileManager.default.fileExists(atPath: Paths.targets) {
            let back = installed.filter { app in targets.contains { bundleID(app.bundleID, matches: $0.id) } }
            if !back.isEmpty {
                banner = Banner(kind: .warning,
                                title: "\(back.count) blocked app\(back.count == 1 ? " is" : "s are") back",
                                detail: back.map(\.name).joined(separator: ", ")
                                    + "\nBackground protection hasn't removed \(back.count == 1 ? "it" : "them") yet, or macOS blocked it. Click Remove to delete \(back.count == 1 ? "it" : "them") now.")
            }
        }

        // Work out sizes in the background
        for app in installed {
            guard let path = app.path else { continue }
            let rowID = app.id
            Task {
                let size = await Task.detached(priority: .utility) { AppScanner.folderSize(path) }.value
                if let i = self.installed.firstIndex(where: { $0.id == rowID }) {
                    self.installed[i].size = size
                }
            }
        }
    }

    // MARK: Remove and protect

    func applyAndRemove() async {
        var seenIDs = Set<String>()
        let rows = selectedRows
            .filter { isValidTarget($0.bundleID) }
            .filter { seenIDs.insert($0.bundleID.lowercased()).inserted }

        var targetsText = "# Managed by MicroslopSweeper. One bundle ID per line; a trailing * matches a prefix.\n"
        for row in rows {
            targetsText += "\(row.bundleID)|\(row.name.replacingOccurrences(of: "|", with: " "))\n"
        }
        let settingsText = """
        NOTIFY=\(notify ? 1 : 0)
        SILENCE_MAU=\(autoUpdateMode == .leave ? 0 : 1)
        REMOVE_MAU=\(autoUpdateMode == .remove ? 1 : 0)

        """

        let stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("MicroslopSweeper-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            try targetsText.write(to: stage.appendingPathComponent("targets.txt"), atomically: true, encoding: .utf8)
            try settingsText.write(to: stage.appendingPathComponent("settings.conf"), atomically: true, encoding: .utf8)
        } catch {
            banner = Banner(kind: .error, title: "Couldn't save your settings", detail: error.localizedDescription)
            return
        }
        defer { try? FileManager.default.removeItem(at: stage) }

        let protecting = keepProtected
        isWorking = true
        let result = await Privileged.run(["apply", stage.path, protecting ? "1" : "0"])
        isWorking = false
        handleApply(result, protecting: protecting)
        await scan(keepBanner: true)
    }

    private func handleApply(_ result: PrivilegedResult, protecting: Bool) {
        switch result {
        case .cancelled:
            banner = nil
        case .failure(let message):
            banner = Banner(kind: .error, title: "Something went wrong", detail: message)
        case .success(let output):
            let lines = output.components(separatedBy: .newlines)
            let removed = lines.filter { $0.contains(" removed: ") || $0.contains(" removed Spotlight importer: ") }
            let failed = lines.filter { $0.contains("FAILED") }
            let blockedByMacOS = output.contains("Operation not permitted")
            let protectionFailed = output.contains("STATUS: protection-failed")

            if !failed.isEmpty {
                let detail = blockedByMacOS
                    ? "macOS blocked the deletion. In App Management, turn on MicroslopSweeper, then click Remove again."
                    : failed.map(Self.stripTimestamp).joined(separator: "\n")
                banner = Banner(kind: .warning,
                                title: "\(failed.count) item\(failed.count == 1 ? "" : "s") couldn't be removed",
                                detail: detail,
                                showsPermissionsButton: blockedByMacOS)
            } else if protectionFailed {
                banner = Banner(kind: .warning,
                                title: "Background protection didn't start",
                                detail: "Anything selected was removed, but it may come back. Try again, or restart your Mac first.")
            } else if removed.isEmpty {
                banner = Banner(kind: .success,
                                title: "Nothing needed removing",
                                detail: protecting ? "Background protection is on and will keep the selected apps removed." : nil)
            } else {
                let names = removed.map { line -> String in
                    let path = Self.stripTimestamp(line).components(separatedBy: ": ").last ?? line
                    return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                }
                var detail = names.joined(separator: ", ")
                if protecting { detail += "\nBackground protection is on and will keep them removed." }
                banner = Banner(kind: .success,
                                title: "Removed \(removed.count) item\(removed.count == 1 ? "" : "s")",
                                detail: detail)
            }
        }
        refreshStatus()
    }

    func turnOffProtection() async {
        isWorking = true
        let result = await Privileged.run(["turn-off"])
        isWorking = false
        switch result {
        case .cancelled:
            break
        case .failure(let message):
            banner = Banner(kind: .error, title: "Couldn't turn off protection", detail: message)
        case .success:
            keepProtected = false
            banner = Banner(kind: .success,
                            title: "Background protection is off",
                            detail: "Apps that come back won't be removed automatically. Microsoft AutoUpdate is back on.")
        }
        refreshStatus()
    }

    /// Menu command: show the install window, or say it's already installed.
    func openInstallSheetIfNeeded() {
        let state = Installer.state
        if state != installState { installState = state }
        if state == .installed {
            banner = Banner(kind: .success, title: "MicroslopSweeper is already installed")
        } else {
            installError = nil
            showInstallSheet = true
        }
    }

    func finishInstalling() async {
        installError = nil
        isWorking = true
        if installState == .needsMove {
            // Close any running copy (including one in the menu bar) so the
            // copy in Applications can be replaced
            await Installer.quitOtherCopies()
        }
        let result = await Installer.install()
        isWorking = false
        switch result {
        case .cancelled:
            break
        case .failure(let message):
            installError = Self.explainInstallError(message)
        case .success:
            if installState == .needsMove {
                Installer.relaunchInstalledCopy()
                return
            }
            installState = Installer.state
            if installState == .installed {
                NotificationSweeper.shared.refresh()
                showInstallSheet = false
                banner = Banner(kind: .success, title: "MicroslopSweeper is installed",
                                detail: "Click Scan for Microsoft Apps to get started.")
            } else {
                // It said it worked, but the check still fails: say why
                installError = Privileged.lockProblem() ?? "Installing didn't finish."
            }
        }
    }

    private static func explainInstallError(_ message: String) -> String {
        if message.contains("App Management") || message.lowercased().contains("not permitted") {
            return "macOS blocked MicroslopSweeper from changing itself. In System Settings > Privacy & Security > App Management, turn on MicroslopSweeper, then try again."
        }
        return message.isEmpty ? "Installing didn't finish." : message
    }

    func uninstall() async {
        // Stop dismissing notifications and remove the login item first
        NotificationSweeper.shared.isEnabled = false
        isWorking = true
        let result = await Privileged.run(["uninstall", Bundle.main.bundlePath])
        isWorking = false
        switch result {
        case .cancelled:
            break
        case .failure(let message):
            banner = Banner(kind: .error,
                            title: "Couldn't uninstall MicroslopSweeper",
                            detail: message + "\n\nYou can also open Uninstall MicroslopSweeper from the disk image, or run sudo ./uninstall.sh in the project folder.")
        case .success:
            let alert = NSAlert()
            alert.messageText = "MicroslopSweeper has been uninstalled"
            alert.informativeText = "The background job, settings and app were removed, and Microsoft AutoUpdate is back on. Microsoft apps it removed weren't reinstalled."
            alert.addButton(withTitle: "Quit")
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    private static func stripTimestamp(_ line: String) -> String {
        // "2026-12-10 14:08:13 removed: /Applications/…"
        let parts = line.split(separator: " ", maxSplits: 2)
        return parts.count == 3 ? String(parts[2]) : line
    }
}
