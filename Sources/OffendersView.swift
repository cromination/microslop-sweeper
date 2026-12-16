// SPDX-License-Identifier: GPL-3.0-or-later
//
// "The Worst Offenders": a Wrapped-style story of the Microsoft apps that
// tried hardest to get back onto this Mac. Six cards: intro, podium, most
// persistent, most frequent, most chatty and a summary you can save as an
// image.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Formatting

enum OffenderFormat {
    static func plural(_ n: Int, _ noun: String) -> String {
        "\(n) \(noun)\(n == 1 ? "" : "s")"
    }

    private static func number(_ x: Double) -> String {
        abs(x - x.rounded()) < 0.05 ? "\(Int(x.rounded()))" : String(format: "%.1f", x)
    }

    /// "every 9 hours", "every 2.3 days", "every 3 weeks"
    static func interval(_ seconds: TimeInterval) -> String {
        let hours = seconds / 3600
        if hours < 20 {
            let h = max(1, Int(hours.rounded()))
            return h == 1 ? "every hour" : "every \(h) hours"
        }
        let days = seconds / 86_400
        if days < 1.5 { return "every day" }
        if days < 14 { return "every \(number(days)) days" }
        return "every \(number(days / 7)) weeks"
    }

    /// "2 a day", "1.4 a day", "less than 0.1 a day"
    static func perDay(_ x: Double) -> String {
        if x <= 0 { return "none a day" }
        if x < 0.05 { return "less than 0.1 a day" }
        return "\(number(x)) a day"
    }

    /// "2/day" for compact spots
    static func perDayShort(_ x: Double) -> String {
        x < 0.05 ? "<0.1/day" : "\(number(x))/day"
    }

    /// "peak 4 on Dec 3"
    static func peak(_ app: AppOffense) -> String? {
        guard let peak = app.peakDay, peak.count > 1 else { return nil }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return "peak \(peak.count) on \(f.string(from: peak.day))"
    }

    /// "1.4 a day · peak 4 on Dec 3 · last Dec 16, 2026"
    static func persistentDetail(_ app: AppOffense) -> String {
        var parts: [String] = []
        if app.perDay > 0 { parts.append(perDay(app.perDay)) }
        if let peakText = peak(app) { parts.append(peakText) }
        if let last = app.lastAttempt { parts.append("last \(date(last))") }
        return parts.joined(separator: " · ")
    }

    /// "Comes back every 12 hours · peak 4 on Dec 3"
    static func frequencyDetail(_ app: AppOffense) -> String {
        var parts = ["Comes back \(interval(app.averageInterval ?? 0))"]
        if let peakText = peak(app) { parts.append(peakText) }
        return parts.joined(separator: " · ")
    }

    /// "1.4 a day · peak 4 on Dec 3"
    static func rateAndPeak(_ app: AppOffense) -> String {
        var parts = [perDay(app.perDay)]
        if let peakText = peak(app) { parts.append(peakText) }
        return parts.joined(separator: " · ")
    }

    static func date(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: date)
    }

    static func chatterBreakdown(_ app: AppOffense) -> String {
        var parts: [String] = []
        if app.alerts > 0 { parts.append(plural(app.alerts, "alert")) }
        if app.addOns > 0 { parts.append(plural(app.addOns, "add-on")) }
        if app.wakeUps > 0 { parts.append(plural(app.wakeUps, "wake-up")) }
        return parts.isEmpty ? "Quiet" : parts.joined(separator: " · ")
    }
}

/// One colour per app, the same on every card
private func ranking(_ report: OffendersReport) -> [String] {
    var names: [String] = []
    for app in report.byAttempts + report.byChatter where !names.contains(app.name) {
        names.append(app.name)
    }
    return names
}

private func slices(_ apps: [AppOffense], ranking: [String], limit: Int = 5,
                    value: (AppOffense) -> Double, detail: (AppOffense) -> String) -> [ChartSlice] {
    var result = apps.prefix(limit).map {
        ChartSlice(id: $0.name, label: $0.shortName, value: value($0),
                   color: OffenderPalette.color(for: $0.name, in: ranking), detail: detail($0))
    }
    let rest = apps.dropFirst(limit)
    let restTotal = rest.reduce(0.0) { $0 + value($1) }
    if restTotal > 0 {
        result.append(ChartSlice(id: "__others", label: "Others", value: restTotal,
                                 color: OffenderPalette.other, detail: OffenderFormat.plural(rest.count, "more app")))
    }
    return result
}

// MARK: - The window

struct OffendersView: View {
    @StateObject private var model = OffendersModel()
    @State private var page = 0
    @State private var forward = true
    /// The window this view is in, so the close button can close it. A
    /// reference type on purpose: setting it doesn't redraw the view.
    @State private var windowRef = WindowRef()
    private let pageCount = 6

    var body: some View {
        ZStack {
            CardBackground(page: hasData ? page : 0)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    StoryProgress(page: page, count: pageCount, enabled: hasData)
                    CloseButton(action: close)
                }
                .padding(.leading, 32)
                .padding(.trailing, 20)
                .padding(.top, 30)

                ZStack {
                    if model.isLoading && model.report == nil {
                        ProgressView().controlSize(.large)
                    } else if let report = model.report, !report.isEmpty {
                        card(page, report)
                            .id("\(page)-\(model.period.rawValue)-\(model.showingSample)")
                            .transition(.asymmetric(
                                insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                removal: .opacity))
                    } else {
                        EmptyOffenders(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 44)

                footer
                    .padding(.horizontal, 32)
                    .padding(.bottom, 22)
            }
            // Measure from the window's top edge (the title bar is hidden), so
            // the progress bars and close button always clear the window controls
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(WindowAccessor(ref: windowRef))
        .foregroundStyle(Color.white)
        .preferredColorScheme(.dark)
        .frame(minWidth: 940, minHeight: 680)
        .task { await model.load() }
    }

    private var hasData: Bool { !(model.report?.isEmpty ?? true) }

    @ViewBuilder
    private func card(_ page: Int, _ report: OffendersReport) -> some View {
        let order = ranking(report)
        switch page {
        case 0: IntroCard(report: report, onStart: { go(1) })
        case 1: PodiumCard(report: report, ranking: order)
        case 2: PersistentCard(report: report, ranking: order)
        case 3: FrequencyCard(report: report, ranking: order)
        case 4: ChattyCard(report: report, ranking: order)
        default: SummaryCard(report: report, ranking: order)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Picker("", selection: $model.period) {
                ForEach(OffensePeriod.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)

            if model.showingSample {
                Text("SAMPLE DATA")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.18)))
                Button("Show My Data") { Task { await model.load() } }
                    .buttonStyle(.link)
                    .foregroundStyle(Color.white)
            }

            Spacer()

            Button { go(-1) } label: { Image(systemName: "chevron.left").frame(width: 20) }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(page == 0 || !hasData)
            if page == pageCount - 1 || !hasData {
                if hasData {
                    Button("Start Over") { go(-page) }
                }
                Button(action: close) {
                    Text("Done").frame(minWidth: 70)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Color.white.opacity(0.28))
            } else {
                Button {
                    go(1)
                } label: {
                    Text("Next").frame(minWidth: 70)
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .buttonStyle(.borderedProminent)
                .tint(Color.white.opacity(0.22))
            }
        }
        .controlSize(.large)
    }

    /// Back to the main window. It's shown first, so closing this window
    /// never leaves the app with no windows (which would quit it).
    private func close() {
        AppDelegate.showMainWindow()
        if let window = windowRef.window {
            window.close()
        } else {
            NSApp.windows.first { $0.title == "The Worst Offenders" }?.close()
        }
    }

    private func go(_ delta: Int) {
        forward = delta > 0
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) {
            page = min(max(page + delta, 0), pageCount - 1)
        }
    }
}

// MARK: - Chrome

/// Close button in the top-right corner. Esc does the same.
private struct CloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.30 : 0.18)))
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help("Back to MicroslopSweeper (Esc)")
        .accessibilityLabel("Close The Worst Offenders")
        .onHover { hovering = $0 }
    }
}

/// Holds the hosting window without triggering view updates
final class WindowRef {
    weak var window: NSWindow?
}

/// Finds the NSWindow this SwiftUI view is in
private struct WindowAccessor: NSViewRepresentable {
    let ref: WindowRef

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in ref.window = view?.window }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if ref.window == nil, let window = nsView.window { ref.window = window }
    }
}

private struct StoryProgress: View {
    let page: Int
    let count: Int
    let enabled: Bool

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(enabled && i <= page ? 0.95 : 0.25))
                    .frame(height: 4)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: page)
    }
}

private struct CardBackground: View {
    let page: Int

    private var colors: [Color] {
        switch page {
        case 1: return [Color(red: 0.85, green: 0.45, blue: 0.10), Color(red: 0.55, green: 0.12, blue: 0.20)]
        case 2: return [Color(red: 0.80, green: 0.22, blue: 0.20), Color(red: 0.30, green: 0.06, blue: 0.20)]
        case 3: return [Color(red: 0.12, green: 0.42, blue: 0.85), Color(red: 0.14, green: 0.10, blue: 0.40)]
        case 4: return [Color(red: 0.16, green: 0.58, blue: 0.40), Color(red: 0.05, green: 0.20, blue: 0.30)]
        case 5: return [Color(red: 0.30, green: 0.28, blue: 0.27), Color(red: 0.12, green: 0.11, blue: 0.11)]
        default: return [Color(red: 0.48, green: 0.24, blue: 0.86), Color(red: 0.80, green: 0.20, blue: 0.50)]
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            // Soft glows for depth
            Circle()
                .fill(colors[0].opacity(0.9))
                .frame(width: 520, height: 520)
                .blur(radius: 120)
                .offset(x: -300, y: -220)
            Circle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 420, height: 420)
                .blur(radius: 110)
                .offset(x: 320, y: 240)
        }
        .animation(.easeInOut(duration: 0.6), value: page)
    }
}

private struct CardHeadline: View {
    let kicker: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kicker.uppercased())
                .font(.system(size: 13, weight: .heavy))
                .tracking(2.5)
                .foregroundStyle(Color.white.opacity(0.7))
            Text(title)
                .font(.system(size: 40, weight: .black, design: .rounded))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RankRow: View {
    let rank: Int
    let app: AppOffense
    let color: Color
    let value: String
    let detail: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Text("#\(rank)")
                .font(.system(size: 20, weight: .black, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(width: 40, alignment: .leading)
            OffenderBadge(app: app, color: color, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.shortName)
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 17, weight: .heavy, design: .rounded))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.white.opacity(isSelected ? 0.18 : 0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(isSelected ? color : Color.clear, lineWidth: 2))
        .scaleEffect(isSelected ? 1.02 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isSelected)
    }
}

// MARK: - Cards

private struct IntroCard: View {
    let report: OffendersReport
    let onStart: () -> Void
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Text("MICROSLOPSWEEPER PRESENTS")
                .font(.system(size: 13, weight: .heavy))
                .tracking(3)
                .foregroundStyle(Color.white.opacity(0.75))
            Text("The Worst\nOffenders")
                .font(.system(size: 84, weight: .black, design: .rounded))
                .multilineTextAlignment(.center)
                .lineSpacing(-12)
                .shadow(color: Color.black.opacity(0.25), radius: 20, y: 10)
                .scaleEffect(appeared ? 1 : 0.85)
                .opacity(appeared ? 1 : 0)
            Text("Microsoft tried \(OffenderFormat.plural(report.totalAttempts, "time")) to get back onto this Mac \(report.period.phrase), about \(OffenderFormat.perDay(report.perDay)).\nHere's who tried the hardest.")
                .font(.system(size: 18, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.white.opacity(0.85))
            Button(action: onStart) {
                Label("Let's Go", systemImage: "arrow.right")
                    .font(.system(size: 16, weight: .bold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Color.white))
                    .foregroundStyle(Color.black)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            Spacer()
        }
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.7).delay(0.1)) { appeared = true }
        }
    }
}

private struct PodiumCard: View {
    let report: OffendersReport
    let ranking: [String]
    @State private var raised = false

    var body: some View {
        let podium = report.podium
        VStack(spacing: 18) {
            CardHeadline(kicker: "The Podium",
                         title: podium.count >= 3 ? "Your top 3 offenders" : "Your top offenders",
                         subtitle: "Ranked by install attempts, then by how much noise they made.")
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 22) {
                // Classic podium order: 2nd, 1st, 3rd
                ForEach([1, 0, 2], id: \.self) { index in
                    if podium.indices.contains(index) {
                        column(podium[index], place: index + 1)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 24)
        .onAppear {
            withAnimation(.spring(response: 0.8, dampingFraction: 0.72).delay(0.2)) { raised = true }
        }
    }

    private func column(_ app: AppOffense, place: Int) -> some View {
        let color = OffenderPalette.color(for: app.name, in: ranking)
        let height: CGFloat = place == 1 ? 210 : (place == 2 ? 150 : 105)
        return VStack(spacing: 10) {
            OffenderBadge(app: app, color: color, size: place == 1 ? 92 : 70)
                .overlay(alignment: .topTrailing) {
                    if place == 1 {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(Color.yellow)
                            .rotationEffect(.degrees(18))
                            .offset(x: 10, y: -16)
                    }
                }
            Text(app.shortName)
                .font(.system(size: place == 1 ? 22 : 18, weight: .heavy, design: .rounded))
                .lineLimit(1)
            Text(OffenderFormat.plural(app.attempts.count, "install attempt"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.8))
            if app.perDay > 0 {
                Text(OffenderFormat.perDay(app.perDay))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            if app.chatter > 0 {
                Text(OffenderFormat.plural(app.chatter, "interruption"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [color, color.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                Text("\(place)")
                    .font(.system(size: 54, weight: .black, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .padding(.top, 8)
            }
            .frame(width: 170, height: raised ? height : 0, alignment: .top)
            .clipped()
        }
        .frame(width: 190)
    }
}

private struct PersistentCard: View {
    let report: OffendersReport
    let ranking: [String]
    @State private var selection: String?

    var body: some View {
        let apps = report.byAttempts
        let top = apps.first
        let data = slices(apps, ranking: ranking, value: { Double($0.attempts.count) },
                          detail: { OffenderFormat.plural($0.attempts.count, "attempt") })
        let selected = data.first { $0.id == selection }
        VStack(spacing: 24) {
            CardHeadline(kicker: "Most Persistent",
                         title: top.map { "\($0.shortName) tried to install \(OffenderFormat.plural($0.attempts.count, "time"))" }
                            ?? "No install attempts",
                         subtitle: "Every time, MicroslopSweeper removed it. Hover the chart to compare; click to keep one highlighted.")
            HStack(spacing: 40) {
                DonutChart(slices: data, selection: $selection, lineWidth: 40) {
                    VStack(spacing: 2) {
                        if let selected {
                            Text("\(Int(selected.value))")
                                .font(.system(size: 54, weight: .black, design: .rounded))
                            Text(selected.label)
                                .font(.system(size: 15, weight: .bold))
                                .lineLimit(1)
                            Text(verbatim: "\(Int((selected.value / Double(max(report.totalAttempts, 1)) * 100).rounded()))% of attempts")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.7))
                        } else {
                            CountUp(target: Double(report.totalAttempts))
                                .font(.system(size: 54, weight: .black, design: .rounded))
                            Text("install attempts")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.75))
                        }
                    }
                }
                .frame(width: 320, height: 320)

                VStack(spacing: 10) {
                    ForEach(Array(apps.prefix(3).enumerated()), id: \.element.id) { index, app in
                        RankRow(rank: index + 1, app: app,
                                color: OffenderPalette.color(for: app.name, in: ranking),
                                value: "\(app.attempts.count)×",
                                detail: OffenderFormat.persistentDetail(app),
                                isSelected: selection == app.name)
                            .onHover { hovering in selection = hovering ? app.name : nil }
                    }
                }
                .frame(maxWidth: 400)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 24)
    }
}

private struct FrequencyCard: View {
    let report: OffendersReport
    let ranking: [String]
    @State private var selection: String?

    var body: some View {
        let apps = Array(report.byFrequency.prefix(3))
        let rings = apps.map {
            ChartSlice(id: $0.name, label: $0.shortName, value: $0.perDay,
                       color: OffenderPalette.color(for: $0.name, in: ranking),
                       detail: OffenderFormat.interval($0.averageInterval ?? 0))
        }
        let shown = apps.first { $0.name == selection } ?? apps.first
        VStack(spacing: 24) {
            CardHeadline(kicker: "Most Frequent",
                         title: apps.first.map { "\($0.shortName) came back \(OffenderFormat.interval($0.averageInterval ?? 0))" }
                            ?? "Nobody came back twice",
                         subtitle: apps.isEmpty
                            ? "An app needs at least two install attempts to have a rhythm."
                            : "Install attempts per day. The longer the ring, the more often it tried. Hover or click a ring.")
            if !apps.isEmpty {
                HStack(spacing: 40) {
                    RadialRings(rings: rings, selection: $selection, lineWidth: 30, spacing: 8) {
                        VStack(spacing: 2) {
                            if let shown {
                                CountUp(target: shown.perDay, decimals: shown.perDay < 10 ? 1 : 0)
                                    .font(.system(size: 44, weight: .black, design: .rounded))
                                Text(verbatim: shown.perDay >= 0.95 && shown.perDay < 1.05 ? "time a day" : "times a day")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.75))
                                Text(shown.shortName)
                                    .font(.system(size: 13, weight: .bold))
                                    .lineLimit(1)
                            }
                        }
                        .id(shown?.name)
                    }
                    .frame(width: 320, height: 320)

                    VStack(spacing: 10) {
                        ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                            RankRow(rank: index + 1, app: app,
                                    color: OffenderPalette.color(for: app.name, in: ranking),
                                    value: OffenderFormat.perDayShort(app.perDay),
                                    detail: OffenderFormat.frequencyDetail(app),
                                    isSelected: selection == app.name)
                                .onHover { hovering in selection = hovering ? app.name : nil }
                        }
                    }
                    .frame(maxWidth: 400)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 24)
    }
}

private struct ChattyCard: View {
    let report: OffendersReport
    let ranking: [String]
    @State private var selection: String?

    var body: some View {
        let apps = report.byChatter
        let data = slices(apps, ranking: ranking, value: { Double($0.chatter) },
                          detail: { OffenderFormat.chatterBreakdown($0) })
        let selectedApp = apps.first { $0.name == selection }
        let selectedSlice = data.first { $0.id == selection }
        VStack(spacing: 24) {
            CardHeadline(kicker: "Most Chatty",
                         title: apps.first.map { "\($0.shortName) wouldn't stop talking" } ?? "Nobody was chatty",
                         subtitle: apps.isEmpty
                            ? "No alerts, add-ons or background wake-ups \(report.period.phrase)."
                            : "Alerts closed, extensions and Spotlight importers added, and background wake-ups stopped.")
            if !apps.isEmpty {
                HStack(spacing: 40) {
                    DonutChart(slices: data, selection: $selection, lineWidth: 40) {
                        VStack(spacing: 3) {
                            if let slice = selectedSlice {
                                Text("\(Int(slice.value))")
                                    .font(.system(size: 50, weight: .black, design: .rounded))
                                Text(slice.label)
                                    .font(.system(size: 14, weight: .bold))
                                    .lineLimit(1)
                                Text(selectedApp.map(OffenderFormat.chatterBreakdown) ?? slice.detail)
                                    .font(.system(size: 11))
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(Color.white.opacity(0.75))
                            } else {
                                CountUp(target: Double(report.totalChatter))
                                    .font(.system(size: 50, weight: .black, design: .rounded))
                                Text("interruptions")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.75))
                            }
                        }
                    }
                    .frame(width: 320, height: 320)

                    VStack(spacing: 10) {
                        ForEach(Array(apps.prefix(3).enumerated()), id: \.element.id) { index, app in
                            RankRow(rank: index + 1, app: app,
                                    color: OffenderPalette.color(for: app.name, in: ranking),
                                    value: "\(app.chatter)",
                                    detail: OffenderFormat.chatterBreakdown(app),
                                    isSelected: selection == app.name)
                                .onHover { hovering in selection = hovering ? app.name : nil }
                        }
                    }
                    .frame(maxWidth: 400)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 24)
    }
}

// MARK: - Summary (also rendered to an image)

private struct SummaryContent: View {
    let report: OffendersReport
    let ranking: [String]
    let animated: Bool

    var body: some View {
        let worst = report.podium.first
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("THE WORST OFFENDERS · \(report.period.title.uppercased())")
                    .font(.system(size: 13, weight: .heavy))
                    .tracking(2.5)
                    .foregroundStyle(Color.white.opacity(0.7))
                Text("Microsoft didn't take no for an answer.\nNeither did you.")
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                Text("Microsoft tried to install something about \(OffenderFormat.perDay(report.perDay)).")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
            }

            HStack(alignment: .top, spacing: 16) {
                if let worst {
                    let color = OffenderPalette.color(for: worst.name, in: ranking)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("WORST OFFENDER")
                            .font(.system(size: 11, weight: .heavy)).tracking(2)
                            .foregroundStyle(Color.white.opacity(0.7))
                        OffenderBadge(app: worst, color: color, size: 84)
                        Text(worst.shortName)
                            .font(.system(size: 26, weight: .black, design: .rounded))
                            .lineLimit(2)
                        Text(OffenderFormat.plural(worst.attempts.count, "install attempt"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.8))
                        if worst.perDay > 0 {
                            Text(OffenderFormat.rateAndPeak(worst))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.7))
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(report.podium.dropFirst().enumerated()), id: \.element.id) { i, app in
                                Text("#\(i + 2)  \(app.shortName)")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Color.white.opacity(0.8))
                            }
                        }
                    }
                    .padding(20)
                    .frame(width: 250, height: 300, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(colors: [color.opacity(0.85), color.opacity(0.35)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)))
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                    tile(report.totalAttempts, "install attempts blocked", "xmark.shield.fill")
                    tile(report.totalAlerts, "alerts closed", "bell.slash.fill")
                    tile(report.totalAddOns, "add-ons removed", "puzzlepiece.extension.fill")
                    tile(report.totalWakeUps, "background wake-ups stopped", "moon.zzz.fill")
                }
            }

            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 22, height: 22)
                Text("MicroslopSweeper")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.8))
            }
        }
    }

    private func tile(_ value: Int, _ label: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
            Group {
                if animated {
                    CountUp(target: Double(value))
                } else {
                    Text("\(value)")
                }
            }
            .font(.system(size: 40, weight: .black, design: .rounded))
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
                .lineLimit(2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.09)))
    }
}

private struct SummaryCard: View {
    let report: OffendersReport
    let ranking: [String]
    @State private var saveMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SummaryContent(report: report, ranking: ranking, animated: true)
            HStack(spacing: 12) {
                Button {
                    saveImage()
                } label: {
                    Label("Save Image…", systemImage: "square.and.arrow.down")
                        .font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white))
                        .foregroundStyle(Color.black)
                }
                .buttonStyle(.plain)
                if let saveMessage {
                    Text(saveMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.75))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 20)
    }

    /// Renders the summary (without animations) to a PNG
    @MainActor
    private func saveImage() {
        let content = ZStack {
            LinearGradient(colors: [Color(red: 0.30, green: 0.28, blue: 0.27), Color(red: 0.12, green: 0.11, blue: 0.11)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            SummaryContent(report: report, ranking: ranking, animated: false)
                .padding(48)
        }
        .foregroundStyle(Color.white)
        .environment(\.colorScheme, .dark)
        .frame(width: 960, height: 640)

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            saveMessage = "Couldn't create the image."
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "The Worst Offenders.png"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try png.write(to: url)
            saveMessage = "Saved to \(url.lastPathComponent)"
        } catch {
            saveMessage = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

// MARK: - Nothing yet

private struct EmptyOffenders: View {
    @ObservedObject var model: OffendersModel

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "trophy")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(Color.white.opacity(0.8))
            Text("No offenders yet")
                .font(.system(size: 34, weight: .black, design: .rounded))
            Text("MicroslopSweeper hasn't had to remove anything or close any Microsoft alerts \(model.period.phrase).\nCheck back once Microsoft has tried a few times.")
                .font(.system(size: 15))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.white.opacity(0.8))
            HStack(spacing: 12) {
                if model.period != .allTime {
                    Button("Show All Time") { model.period = .allTime }
                }
                Button("Preview with Sample Data") { model.showSample() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.white.opacity(0.25))
            }
            .controlSize(.large)
            .padding(.top, 6)
        }
    }
}
