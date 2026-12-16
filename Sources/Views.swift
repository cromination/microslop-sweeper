// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Combine

// MARK: - Main window

struct ContentView: View {
    @EnvironmentObject var model: SweeperModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            HeaderView()

            VStack(spacing: 14) {
                ScanBar()
                    .padding(.top, -4)
                if let banner = model.banner {
                    BannerView(banner: banner)
                }
                // Shrinks first when space is short, but never below this
                AppListCard()
                    .frame(minHeight: 170, maxHeight: .infinity)
                OptionsCard()
            }
            .padding(20)

            Divider()

            FooterBar()
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        // The title bar is hidden, so lay the whole window out from its top
        // edge. (Doing this for the header alone moved the header up but left
        // its old space empty above the Scan button.)
        .ignoresSafeArea(.container, edges: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if model.isWorking { WorkingOverlay() }
        }
        .animation(.easeInOut(duration: 0.2), value: model.banner)
        .animation(.easeInOut(duration: 0.15), value: model.isWorking)
        .sheet(isPresented: $model.showActivity) {
            ActivitySheet().environmentObject(model)
        }
        .sheet(isPresented: $model.showInstallSheet) {
            InstallSheet().environmentObject(model)
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
            model.refreshStatus()
        }
        .onAppear { AppDelegate.openMainWindowAction = openWindow }
    }
}

// MARK: - Header

struct HeaderView: View {
    @EnvironmentObject var model: SweeperModel
    @Environment(\.openWindow) private var openWindow

    /// Matches the logo's background so the logo sits seamlessly in the band.
    static let bandColor = Color(red: 87 / 255, green: 83 / 255, blue: 80 / 255)

    /// Distance from the top of the window to the header's content. The
    /// window hides its title bar, so the header measures from the very top
    /// itself and always clears the close/minimise/zoom buttons, whether or
    /// not macOS reserves room for them.
    static let topClearance: CGFloat = 38

    var body: some View {
        HStack(spacing: 16) {
            LogoView()
                .frame(height: 46)

            Rectangle()
                .fill(Color.white.opacity(0.22))
                .frame(width: 1, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text("Sweeper")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Find and remove Microsoft apps that keep reinstalling.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            Button {
                openWindow(id: "offenders")
            } label: {
                // Full label when there's room, just the trophy when there isn't
                ViewThatFits(in: .horizontal) {
                    Label("Worst Offenders", systemImage: "trophy.fill")
                        .fixedSize()
                    Image(systemName: "trophy.fill")
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.white.opacity(0.14)))
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("The Worst Offenders: which Microsoft apps tried hardest to come back")

            StatusPill(isOn: model.protectionInstalled, detail: model.lastCheckText)
                .environment(\.colorScheme, .dark)
        }
        .padding(.horizontal, 24)
        .padding(.top, Self.topClearance)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .background(Self.bandColor)
        .alert("Turn off background protection?", isPresented: $model.confirmTurnOff) {
            Button("Turn Off", role: .destructive) {
                Task { await model.turnOffProtection() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Apps you removed won't be removed again if Microsoft reinstalls them, and Microsoft AutoUpdate will be turned back on.")
        }
    }
}

struct LogoView: View {
    var body: some View {
        if let logo = Bundle.main.image(forResource: "Logo") {
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .accessibilityLabel("Microslop")
        } else {
            Text("Microslop")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

struct StatusPill: View {
    let isOn: Bool
    let detail: String?

    private var tooltip: String {
        isOn ? "Checks at startup, whenever Applications changes, and every 5 minutes."
             : "Background protection isn't running."
    }

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                if isOn {
                    Circle().fill(Color.green.opacity(0.25)).frame(width: 16, height: 16)
                }
                Circle().fill(isOn ? Color.green : Color.gray.opacity(0.6)).frame(width: 8, height: 8)
            }
            .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(isOn ? "Protection On" : "Protection Off")
                    .font(.system(size: 12, weight: .semibold))
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
        .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .help(tooltip)
    }
}

// MARK: - Scan bar

struct ScanBar: View {
    @EnvironmentObject var model: SweeperModel

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { await model.scan() }
            } label: {
                Label(model.hasScanned ? "Scan Again" : "Scan for Microsoft Apps",
                      systemImage: "magnifyingglass")
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isScanning || model.isWorking)

            if model.isScanning {
                ProgressView().controlSize(.small)
                Text("Scanning Applications…")
                    .foregroundStyle(.secondary)
            } else if model.hasScanned {
                Text("\(model.installed.count) installed · \(model.selected.count) selected")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            if model.hasScanned && !model.allRows.isEmpty {
                Button("Select All") { model.selectAll() }
                    .buttonStyle(.link)
                Text("·").foregroundStyle(.tertiary)
                Button("Select None") { model.selectNone() }
                    .buttonStyle(.link)
            }
        }
        .font(.system(size: 13))
    }
}

// MARK: - Banner

struct BannerView: View {
    @EnvironmentObject var model: SweeperModel
    let banner: Banner

    private var color: Color {
        switch banner.kind {
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var symbol: String {
        switch banner.kind {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(color)

            VStack(alignment: .leading, spacing: 4) {
                Text(banner.title)
                    .font(.system(size: 13, weight: .semibold))
                if let detail = banner.detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if banner.showsPermissionsButton {
                    Button("Open App Management Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.top, 2)
                }
            }

            Spacer(minLength: 8)

            Button {
                model.banner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(color.opacity(0.28), lineWidth: 1))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - App list

struct AppListCard: View {
    @EnvironmentObject var model: SweeperModel

    var body: some View {
        Group {
            if !model.hasScanned {
                EmptyStateView(
                    symbol: "sparkle.magnifyingglass",
                    title: "Scan to find Microsoft apps",
                    message: "MicroslopSweeper looks in your Applications folders for apps from Microsoft. You choose which ones to remove."
                )
            } else if model.allRows.isEmpty {
                EmptyStateView(
                    symbol: "checkmark.seal",
                    title: "No Microsoft apps found",
                    message: "Nothing from Microsoft is installed in your Applications folders."
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if !model.installed.isEmpty {
                            Section {
                                rows(model.installed)
                            } header: {
                                SectionHeader(title: "Installed", count: model.installed.count,
                                              caption: "Checked apps will be removed.")
                            }
                        }
                        if !model.notInstalled.isEmpty {
                            Section {
                                rows(model.notInstalled)
                            } header: {
                                SectionHeader(title: "Not Installed", count: model.notInstalled.count,
                                              caption: "Checked apps are removed if they come back.")
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .alert("Uninstall MicroslopSweeper?", isPresented: $model.confirmUninstall) {
            Button("Uninstall", role: .destructive) {
                Task { await model.uninstall() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes the background job, your settings, the log and the app, and turns Microsoft AutoUpdate back on. Microsoft apps it removed won't be reinstalled.")
        }
    }

    @ViewBuilder
    private func rows(_ apps: [MSApp]) -> some View {
        ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
            AppRow(app: app, isOn: model.binding(for: app.bundleID))
            if index < apps.count - 1 {
                Divider().padding(.leading, 82)
            }
        }
    }
}

struct SectionHeader: View {
    let title: String
    let count: Int
    let caption: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.4)
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
            Spacer()
            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

struct AppRow: View {
    let app: MSApp
    @Binding var isOn: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: $isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()

            AppIconView(path: app.path)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(app.isInstalled ? Color.primary : Color.secondary)
                    if app.isRunning {
                        TagBadge(text: "Open", color: .orange)
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 12)

            if app.isInstalled {
                if let size = app.size {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    ProgressView().controlSize(.mini)
                }
            } else {
                TagBadge(text: isOn ? "Blocked" : "Allowed", color: isOn ? .accentColor : .gray)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(isHovering ? Color.primary.opacity(0.04) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { isOn.toggle() }
        .onHover { isHovering = $0 }
        .help(app.path ?? app.bundleID)
    }

    private var subtitle: String {
        var parts = [app.bundleID]
        if let v = app.version { parts.append("Version \(v)") }
        if let p = app.path, !p.hasPrefix("/Applications/") { parts.append(p) }
        return parts.joined(separator: "  ·  ")
    }
}

struct AppIconView: View {
    let path: String?

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: 38, height: 38)
            .saturation(path == nil ? 0 : 1)
            .opacity(path == nil ? 0.5 : 1)
    }

    private var icon: NSImage {
        if let path { return NSWorkspace.shared.icon(forFile: path) }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}

struct TagBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 4)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Options

struct OptionsCard: View {
    @EnvironmentObject var model: SweeperModel
    @EnvironmentObject var notifications: NotificationSweeper
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(symbol: "shield.lefthalf.filled",
                       title: "Keep selected apps removed",
                       caption: "Checks at startup, whenever Applications changes, and every 5 minutes.") {
                Toggle("", isOn: $model.keepProtected)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Divider().padding(.leading, 52)

            SettingRow(symbol: "arrow.triangle.2.circlepath",
                       title: "Microsoft AutoUpdate",
                       caption: model.autoUpdateMode.caption) {
                Picker("", selection: $model.autoUpdateMode) {
                    ForEach(AutoUpdateMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }

            Divider().padding(.leading, 52)

            SettingRow(symbol: "bell.badge",
                       title: "Notify me when an app is removed",
                       caption: "Shows a notification each time MicroslopSweeper removes something.") {
                Toggle("", isOn: $model.notify)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Divider().padding(.leading, 52)

            SettingRow(symbol: "menubar.rectangle",
                       title: "Show in menu bar",
                       caption: "Status, a quick scan, and open or quit. Closing the window keeps MicroslopSweeper running there.") {
                Toggle("", isOn: $settings.showMenuBarIcon)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Divider().padding(.leading, 52)

            SettingRow(symbol: "bell.slash",
                       title: "Dismiss Microsoft notifications",
                       caption: notifications.statusText) {
                HStack(spacing: 10) {
                    if notifications.isEnabled && !notifications.isTrusted {
                        Button("Allow…") { notifications.requestPermission() }
                            .controlSize(.small)
                    } else if notifications.isEnabled && notifications.loginItemNeedsApproval {
                        Button("Allow…") { notifications.openLoginItemsSettings() }
                            .controlSize(.small)
                    }
                    Toggle("", isOn: $notifications.isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
        }
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

struct SettingRow<Control: View>: View {
    let symbol: String
    let title: String
    let caption: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 16)

            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

// MARK: - Footer

struct FooterBar: View {
    @EnvironmentObject var model: SweeperModel

    private var removeCount: Int { model.installedSelected.count }

    private var primaryTitle: String {
        if removeCount > 0 { return "Remove \(removeCount) App\(removeCount == 1 ? "" : "s")" }
        return model.keepProtected ? "Save & Protect" : "Save Settings"
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                model.loadActivity()
                model.showActivity = true
            } label: {
                Label("Activity", systemImage: "list.bullet.rectangle")
            }

            if model.protectionInstalled {
                Button("Turn Off Protection…") { model.confirmTurnOff = true }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .disabled(model.isWorking)
            }

            Spacer()

            Button {
                if removeCount > 0 {
                    model.confirmRemove = true
                } else {
                    Task { await model.applyAndRemove() }
                }
            } label: {
                Label(primaryTitle, systemImage: removeCount > 0 ? "trash" : "checkmark.shield")
                    .frame(minWidth: 150)
            }
            .buttonStyle(.borderedProminent)
            .tint(removeCount > 0 ? Color.red : Color.accentColor)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!model.hasScanned || model.selected.isEmpty || model.isWorking || model.isScanning)
        }
        .alert("Remove \(removeCount) Microsoft app\(removeCount == 1 ? "" : "s")?",
               isPresented: $model.confirmRemove) {
            Button("Remove", role: .destructive) {
                Task { await model.applyAndRemove() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(model.removeMessage)
        }
    }
}

// MARK: - Overlays and sheets

struct WorkingOverlay: View {
    @State private var showHint = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text("Working…")
                    .font(.system(size: 14, weight: .semibold))
                Text("Enter your administrator password if asked.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if showHint {
                    Text("Don't see the password box? It may be behind\nanother window. Or cancel and try again.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Cancel") { Privileged.cancelCurrent() }
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.regularMaterial))
            .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
        }
        .transition(.opacity)
        .task {
            // After a few seconds, offer a way out
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            withAnimation { showHint = true }
        }
    }
}

struct ActivitySheet: View {
    @EnvironmentObject var model: SweeperModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Activity")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Text("Newest first. Also saved to \(Paths.log)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    model.loadActivity()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                Button("Open in Console") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: Paths.log))
                }
            }

            ScrollView {
                Text(model.activityLog.isEmpty ? "No activity yet." : model.activityLog)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(model.activityLog.isEmpty ? Color.secondary : Color.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1))

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(20)
        .frame(width: 680, height: 460)
    }
}

// MARK: - First-launch install

struct InstallSheet: View {
    @EnvironmentObject var model: SweeperModel

    private var moving: Bool { model.installState == .needsMove }
    private var updating: Bool { Installer.isUpdate }

    private var title: String {
        if updating { return "Update MicroslopSweeper" }
        return moving ? "Install MicroslopSweeper" : "Finish Installing MicroslopSweeper"
    }

    private var message: String {
        if updating {
            let installed = Installer.installedVersion ?? "?"
            if Installer.isDowngrade {
                return "This is version \(Installer.thisVersion), which is older than the version \(installed) in Applications. Replacing it will go back to \(Installer.thisVersion)."
            }
            if installed == Installer.thisVersion {
                return "Version \(installed) is already in Applications. This will reinstall it. If MicroslopSweeper is open, including in the menu bar, it will be closed first."
            }
            return "Version \(Installer.thisVersion) will replace version \(installed) in Applications. If MicroslopSweeper is open, including in the menu bar, it will be closed first."
        }
        return moving
            ? "MicroslopSweeper will be copied to your Applications folder and then open from there."
            : "One last step before MicroslopSweeper can remove apps."
    }

    private var buttonTitle: String {
        if updating { return Installer.isDowngrade ? "Replace" : "Update" }
        return moving ? "Install in Applications" : "Finish Installing"
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.15), radius: 6, y: 3)

            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let error = model.installError {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.orange)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(error)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        if error.contains("App Management") {
                            Button("Open App Management Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 12, weight: .medium))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.orange.opacity(0.10)))
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.accentColor)
                Text("It removes apps as administrator, so it's set up so that only an administrator can change it. Otherwise another program could tamper with it. You'll be asked for your password.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor.opacity(0.08)))

            HStack {
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !moving {
                    Button("Not Now") { model.showInstallSheet = false }
                }
                Button {
                    Task { await model.finishInstalling() }
                } label: {
                    Text(model.installError == nil ? buttonTitle : "Try Again")
                        .frame(minWidth: 150)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isWorking)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 460)
        .overlay {
            if model.isWorking { WorkingOverlay() }
        }
    }
}
