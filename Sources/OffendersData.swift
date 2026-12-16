// SPDX-License-Identifier: GPL-3.0-or-later
//
// Data for "The Worst Offenders": which Microsoft apps tried hardest to get
// back onto this Mac.
//
// Sources:
//   - /var/log/remove-ms-apps.log, written by the removal script:
//       "removed: <app>"               an install attempt that was undone
//       "unregistered extension: <x>"  an extension the next removed app added
//       "removed Spotlight importer: <x>"
//       "stopped: Microsoft AutoUpdate" a background wake-up that was stopped
//   - ~/Library/Application Support/MicroslopSweeper/alerts.log, written by
//     this app each time it closes a Microsoft notification.

import Foundation

enum OffenseKind {
    case attempt        // installed itself (and was removed)
    case alert          // posted a notification that was closed
    case addOn          // added an extension or Spotlight importer
    case wakeUp         // started up in the background and was stopped
}

struct OffenseEvent {
    let date: Date
    let app: String
    let kind: OffenseKind
}

struct AppOffense: Identifiable {
    let name: String
    var id: String { name }
    var attempts: [Date] = []
    var alerts = 0
    var addOns = 0
    var wakeUps = 0

    /// Everything it did to get attention
    var chatter: Int { alerts + addOns + wakeUps }

    /// "Microsoft Word" -> "Word"
    var shortName: String {
        name.hasPrefix("Microsoft ") ? String(name.dropFirst("Microsoft ".count)) : name
    }

    /// A letter for its badge: the first letter of the last word
    var initial: String {
        let word = shortName.split(separator: " ").last.map(String.init) ?? shortName
        return String(word.prefix(1)).uppercased()
    }

    var lastAttempt: Date? { attempts.max() }

    /// Average time between install attempts (needs at least two)
    var averageInterval: TimeInterval? {
        guard attempts.count >= 2, let first = attempts.min(), let last = attempts.max() else { return nil }
        let span = last.timeIntervalSince(first)
        return span > 0 ? span / Double(attempts.count - 1) : nil
    }

    /// Install attempts per week, from the average interval
    var perWeek: Double {
        guard let interval = averageInterval else { return 0 }
        return 604_800 / interval
    }

    /// Install attempts per day, from the average interval, so it always
    /// agrees with "every N hours/days" (every 12 hours = 2 a day)
    var perDay: Double { perWeek / 7 }

    /// The calendar day with the most install attempts
    var peakDay: (day: Date, count: Int)? {
        guard !attempts.isEmpty else { return nil }
        let calendar = Calendar.current
        var counts: [Date: Int] = [:]
        for date in attempts { counts[calendar.startOfDay(for: date), default: 0] += 1 }
        guard let best = counts.max(by: { a, b in
            a.value != b.value ? a.value < b.value : a.key < b.key   // ties: the most recent day
        }) else { return nil }
        return (best.key, best.value)
    }
}

enum OffensePeriod: String, CaseIterable, Identifiable {
    case allTime, thisYear, last30Days
    var id: String { rawValue }

    var title: String {
        switch self {
        case .allTime: return "All Time"
        case .thisYear: return "This Year"
        case .last30Days: return "Last 30 Days"
        }
    }

    /// Phrase for headlines, e.g. "in 2026"
    var phrase: String {
        switch self {
        case .allTime: return "so far"
        case .thisYear: return "in \(Calendar.current.component(.year, from: Date()))"
        case .last30Days: return "in the last 30 days"
        }
    }

    func contains(_ date: Date, now: Date = Date()) -> Bool {
        switch self {
        case .allTime:
            return true
        case .thisYear:
            return Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        case .last30Days:
            return date >= now.addingTimeInterval(-30 * 86_400)
        }
    }
}

struct OffendersReport {
    let period: OffensePeriod
    let apps: [AppOffense]
    let isSample: Bool

    var totalAttempts: Int { apps.reduce(0) { $0 + $1.attempts.count } }
    var totalAlerts: Int { apps.reduce(0) { $0 + $1.alerts } }
    var totalAddOns: Int { apps.reduce(0) { $0 + $1.addOns } }
    var totalWakeUps: Int { apps.reduce(0) { $0 + $1.wakeUps } }
    var totalChatter: Int { totalAlerts + totalAddOns + totalWakeUps }

    /// Install attempts per day across all apps, from the first attempt in
    /// the period until now (at least one day)
    var perDay: Double {
        let dates = apps.flatMap(\.attempts)
        guard let first = dates.min() else { return 0 }
        let days = max(1, Date().timeIntervalSince(first) / 86_400)
        return Double(dates.count) / days
    }
    var isEmpty: Bool { totalAttempts == 0 && totalChatter == 0 }

    /// Most install attempts; ties go to the most recent offender
    var byAttempts: [AppOffense] {
        apps.filter { !$0.attempts.isEmpty }.sorted {
            if $0.attempts.count != $1.attempts.count { return $0.attempts.count > $1.attempts.count }
            return ($0.lastAttempt ?? .distantPast) > ($1.lastAttempt ?? .distantPast)
        }
    }

    /// Shortest time between attempts first
    var byFrequency: [AppOffense] {
        apps.filter { $0.averageInterval != nil }.sorted { $0.perWeek > $1.perWeek }
    }

    var byChatter: [AppOffense] {
        apps.filter { $0.chatter > 0 }.sorted { $0.chatter > $1.chatter }
    }

    /// The overall top 3: install attempts first, then chatter
    var podium: [AppOffense] {
        let ranked = apps.sorted {
            if $0.attempts.count != $1.attempts.count { return $0.attempts.count > $1.attempts.count }
            return $0.chatter > $1.chatter
        }
        return Array(ranked.filter { !$0.attempts.isEmpty || $0.chatter > 0 }.prefix(3))
    }

    static func build(from events: [OffenseEvent], period: OffensePeriod, isSample: Bool = false) -> OffendersReport {
        var byApp: [String: AppOffense] = [:]
        for event in events where period.contains(event.date) {
            var app = byApp[event.app] ?? AppOffense(name: event.app)
            switch event.kind {
            case .attempt: app.attempts.append(event.date)
            case .alert: app.alerts += 1
            case .addOn: app.addOns += 1
            case .wakeUp: app.wakeUps += 1
            }
            byApp[event.app] = app
        }
        return OffendersReport(period: period, apps: Array(byApp.values), isSample: isSample)
    }
}

// MARK: - Reading the history

enum OffenseLog {
    static let removalLog = "/var/log/remove-ms-apps.log"

    static var alertsFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MicroslopSweeper/alerts.log")
    }

    /// Microsoft app names to look for in alert text, longest first so
    /// "Microsoft 365 Copilot" wins over "Microsoft Copilot"
    private static let knownApps = (NotificationMatcher.microsoftApps + ["Microsoft Teams", "Microsoft OneDrive", "Microsoft Defender"])
        .sorted { $0.count > $1.count }

    // MARK: Writing (one line per closed alert: ISO date, tab, app name)

    static func recordAlert(texts: [String], date: Date = Date()) {
        let joined = texts.joined(separator: " ")
        let app = knownApps.first { joined.contains($0) } ?? "Microsoft (other)"
        let line = ISO8601DateFormatter().string(from: date) + "\t" + app + "\n"
        let url = alertsFile
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            NSLog("MicroslopSweeper: couldn't record alert: \(error.localizedDescription)")
        }
    }

    // MARK: Reading

    static func loadEvents() -> [OffenseEvent] {
        parseRemovalLog(readText(removalLog)) + parseAlerts(readText(alertsFile.path))
    }

    private static func readText(_ path: String) -> String {
        guard let data = FileManager.default.contents(atPath: path) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static let timestamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func parseRemovalLog(_ text: String) -> [OffenseEvent] {
        var events: [OffenseEvent] = []
        var pendingExtensions: [Date] = []   // logged just before the app they belong to

        for raw in text.split(separator: "\n") {
            let line = String(raw)
            guard line.count > 20, let date = timestamp.date(from: String(line.prefix(19))) else { continue }
            let message = String(line.dropFirst(20))

            if message.hasPrefix("unregistered extension: ") {
                pendingExtensions.append(date)
            } else if message.hasPrefix("removed Spotlight importer: ") {
                let name = fileName(String(message.dropFirst("removed Spotlight importer: ".count)))
                events.append(OffenseEvent(date: date, app: appForImporter(name), kind: .addOn))
            } else if message.hasPrefix("removed: ") || message.hasPrefix("FAILED to remove: ") {
                let rest = message.hasPrefix("removed: ")
                    ? String(message.dropFirst("removed: ".count))
                    : String(message.dropFirst("FAILED to remove: ".count))
                let path = rest.components(separatedBy: " (").first ?? rest
                let app = appForPath(path)
                for d in pendingExtensions { events.append(OffenseEvent(date: d, app: app, kind: .addOn)) }
                pendingExtensions.removeAll()
                // Only a successful removal counts as an install attempt; a
                // failed one is retried every few minutes and would inflate it
                if message.hasPrefix("removed: ") {
                    events.append(OffenseEvent(date: date, app: app, kind: .attempt))
                }
            } else if message.hasPrefix("stopped: ") {
                let name = String(message.dropFirst("stopped: ".count)).trimmingCharacters(in: .whitespaces)
                events.append(OffenseEvent(date: date, app: name, kind: .wakeUp))
            }
        }
        return events
    }

    static func parseAlerts(_ text: String) -> [OffenseEvent] {
        let iso = ISO8601DateFormatter()
        return text.split(separator: "\n").compactMap { raw in
            let parts = raw.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let date = iso.date(from: String(parts[0])) else { return nil }
            return OffenseEvent(date: date, app: String(parts[1]), kind: .alert)
        }
    }

    private static func fileName(_ path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private static func appForPath(_ path: String) -> String {
        if path.contains("MAU2.0") { return "Microsoft AutoUpdate" }
        return fileName(path)
    }

    private static func appForImporter(_ name: String) -> String {
        for app in ["Outlook", "Word", "Excel", "PowerPoint", "OneNote"] where name.contains(app) {
            return "Microsoft " + app
        }
        return "Microsoft Office"
    }

    // MARK: Sample data, to preview the screen before there's any history

    static func sampleEvents(now: Date = Date()) -> [OffenseEvent] {
        var events: [OffenseEvent] = []
        func repeatEvery(_ app: String, days: Double, count: Int, kind: OffenseKind, jitter: Double = 0.3) {
            for i in 0..<count {
                let offset = Double(i) * days + sin(Double(i) * 1.7) * jitter
                events.append(OffenseEvent(date: now.addingTimeInterval(-offset * 86_400), app: app, kind: kind))
            }
        }
        repeatEvery("Microsoft 365 Copilot", days: 1.8, count: 23, kind: .attempt)
        repeatEvery("Microsoft Outlook", days: 4.0, count: 11, kind: .attempt)
        repeatEvery("Microsoft Edge", days: 3.1, count: 14, kind: .attempt)
        repeatEvery("Microsoft Word", days: 9.0, count: 5, kind: .attempt)
        repeatEvery("Microsoft Excel", days: 12.0, count: 4, kind: .attempt)
        repeatEvery("Microsoft AutoUpdate", days: 0.9, count: 58, kind: .wakeUp, jitter: 0.1)
        repeatEvery("Microsoft AutoUpdate", days: 5.0, count: 9, kind: .alert)
        repeatEvery("Microsoft Outlook", days: 4.0, count: 11, kind: .addOn)
        repeatEvery("Microsoft Outlook", days: 6.0, count: 7, kind: .alert)
        repeatEvery("Microsoft Edge", days: 4.5, count: 10, kind: .alert)
        repeatEvery("Microsoft 365 Copilot", days: 3.0, count: 12, kind: .alert)
        return events
    }
}

// MARK: - Loading for the screen

@MainActor
final class OffendersModel: ObservableObject {
    @Published private(set) var report: OffendersReport?
    @Published private(set) var isLoading = false
    @Published var period: OffensePeriod = .allTime { didSet { if period != oldValue { rebuild() } } }
    @Published private(set) var showingSample = false

    private var events: [OffenseEvent] = []

    func load() async {
        isLoading = true
        let loaded = await Task.detached(priority: .userInitiated) { OffenseLog.loadEvents() }.value
        events = loaded
        showingSample = false
        isLoading = false
        rebuild()
    }

    func showSample() {
        events = OffenseLog.sampleEvents()
        showingSample = true
        rebuild()
    }

    private func rebuild() {
        report = OffendersReport.build(from: events, period: period, isSample: showingSample)
    }
}
