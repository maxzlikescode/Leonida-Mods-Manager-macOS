import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SidebarSection: String, CaseIterable, Identifiable {
    case mods = "Mods"
    case multiplayer = "Multiplayer"
    case online = "Online"
    case duo = "Jason & Lucia"
    case achievements = "Achievements"
    case keybinds = "Keybinds"
    case performance = "Performance"
    case logs = "Live Logs"
    case scripts = "Scripts"
    case rpc = "RPC"
    case saves = "Save Files"
    case supported = "Supported"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .mods: return "puzzlepiece.extension"
        case .multiplayer: return "person.2.wave.2"
        case .online: return "person.2"
        case .duo: return "person.2.crop.square.stack"
        case .achievements: return "trophy"
        case .keybinds: return "keyboard"
        case .performance: return "gauge.with.dots.needle.67percent"
        case .logs: return "terminal"
        case .scripts: return "scroll"
        case .rpc: return "dot.radiowaves.left.and.right"
        case .saves: return "externaldrive"
        case .supported: return "checkmark.seal"
        case .settings: return "gearshape"
        }
    }

    static let grouped: [(title: String, items: [SidebarSection])] = [
        ("PLAY", [.mods, .multiplayer, .online, .duo, .achievements, .scripts, .supported]),
        ("TUNE", [.performance, .keybinds, .saves, .logs]),
        ("SYSTEM", [.rpc, .settings]),
    ]
}

@main
struct LeonidaModLoaderApp: App {
    @StateObject private var store = ModStore()
    @StateObject private var sixmMonitor = SixMUIMonitor()
    @StateObject private var rpc = RichPresence()
    @ObservedObject private var achievements = AchievementStore.shared

    var body: some Scene {
        WindowGroup("Leonida Mod Loader") {
            RootView(store: store, sixmMonitor: sixmMonitor, rpc: rpc)
                .task {
                    AchievementStore.shared.startLiveHook { store.modsDir }
                    AchievementToast.shared.registerTestHotkey()
                    Task { await rpc.run(store) }
                }
                .frame(minWidth: 900, minHeight: 620)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Mods") { QuickActions(store: store) }
        }

        MenuBarExtra("Leonida Mod Loader", systemImage: "puzzlepiece.extension.fill") {
            QuickActions(store: store)
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
        }
    }
}

struct RootView: View {
    @ObservedObject var store: ModStore
    @StateObject private var multiplayer = LocalMultiplayerSession()
    @StateObject private var splitScreen = SplitScreenSession()
    @ObservedObject var sixmMonitor: SixMUIMonitor
    let rpc: RichPresence
    @ObservedObject private var achievements = AchievementStore.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var winmacUpdater = WinMacUpdateChecker.shared
    @Environment(\.openWindow) private var openWindow
    @State private var selection: SidebarSection = .mods
    @AppStorage("playSeconds") private var playSeconds = 0
    @State private var windowDrop = false
    @AppStorage("appearance") private var appearance: String = "dark"
    @State private var showSetupWizard: Bool = !UserDefaults.standard.bool(forKey: "hasCompletedSetup")
    @State private var showMultiplayerDisabledAlert: Bool = false

    private var activeTheme: AppTheme { themeManager.current }

    var body: some View {
        rootWithSheets
            .overlayPreferenceValue(UpdateAnchor.self) { target in
                if store.updateVersion != nil {
                    UpdateOverlay(store: store, target: target, animated: !noAnimations)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if winmacUpdater.showProgressOverlay {
                    winMacUpdateOverlay
                        .padding(18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.85), value: winmacUpdater.showProgressOverlay)
            .task {
                splitScreen.attachStore(store)
                ControllerUINavigator.shared.start()
                store.checkAndAutoRepatchWinMac()
                await winmacUpdater.check(store: store, manual: false)
            }
            .alert(
                "Multiplayer Temporarily Disabled",
                isPresented: $showMultiplayerDisabledAlert
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Multiplayer is currently broken and does not work as expected. It is disabled until a future update.")
            }
            .alert(
                "WinMac Update Available",
                isPresented: $winmacUpdater.showPrompt,
                presenting: winmacUpdater.availableUpdate
            ) { info in
                Button("Install & Keep Patches") {
                    Task { await winmacUpdater.installUpdateKeepingPatches(store: store) }
                }
                Button("View Release") {
                    NSWorkspace.shared.open(info.htmlURL)
                }
                Button("Not Now", role: .cancel) {
                    winmacUpdater.skipCurrentUpdate()
                }
            } message: { info in
                Text("WinMac \(info.tag) is available (installed: \(winmacUpdater.installedVersion)). Leonida will show live progress, back up your patched files, download the source update, and automatically reapply your patches & rebuild Metal bridges.")
            }
    }

    private var winMacUpdateOverlay: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let _ = winmacUpdater.progressError {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if winmacUpdater.progressFinished {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(winmacUpdater.progressStage.isEmpty ? "Updating WinMac…" : winmacUpdater.progressStage)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if !winmacUpdater.progressIndeterminate && !winmacUpdater.progressFinished && winmacUpdater.progressError == nil {
                    Text("\(Int((winmacUpdater.progressValue * 100).rounded()))%")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(activeTheme.accent)
                }
            }

            if winmacUpdater.progressError == nil {
                if winmacUpdater.progressIndeterminate {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(activeTheme.accent)
                } else {
                    ProgressView(value: winmacUpdater.progressValue, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(winmacUpdater.progressFinished ? .green : activeTheme.accent)
                }
            }

            HStack {
                Text(winmacUpdater.progressError ?? winmacUpdater.progressDetail)
                    .font(.caption)
                    .foregroundStyle(winmacUpdater.progressError != nil ? .orange : .secondary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if winmacUpdater.isInstalling {
                    Button("Cancel") { winmacUpdater.cancelInstall() }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                } else {
                    Button("Dismiss") { winmacUpdater.dismissOverlay() }
                        .controlSize(.mini)
                        .buttonStyle(.borderedProminent)
                        .tint(winmacUpdater.progressFinished ? .green : .secondary)
                }
            }
        }
        .padding(14)
        .frame(width: 360)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    winmacUpdater.progressError != nil
                        ? Color.orange.opacity(0.55)
                        : (winmacUpdater.progressFinished ? Color.green.opacity(0.55) : Theme.border),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    private var rootLayout: some View {
        ZStack {
            windowBackdrop

            HStack(spacing: 12) {
                if themeManager.isRightRail {
                    mainCanvas
                    sideRail
                } else {
                    sideRail
                    mainCanvas
                }
            }
            .padding(12)
            .animation(noAnimations ? nil : Theme.navSpring, value: themeManager.railSide)
        }
        .containerBackground(activeTheme.isGlass ? Color.clear : Color(nsColor: .windowBackgroundColor), for: .window)
        .onDrop(of: [.fileURL], isTargeted: $windowDrop) { store.acceptDrop($0) }
        .overlay {
            if windowDrop {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(activeTheme.brandGradient, lineWidth: 3)
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .transaction { t in
            if noAnimations { t.animation = nil; t.disablesAnimations = true }
        }
        .symbolEffectsRemoved(noAnimations)
        .tint(activeTheme.accent)
    }

    private var rootWithLifecycle: some View {
        rootLayout
            .task {
                guard autoLaunch, !Self.didAutoLaunch, !showSetupWizard, !store.gameExePath.isEmpty else { return }
                Self.didAutoLaunch = true
                launch()
            }
            .onChange(of: appearance, initial: true) { _, value in
                NSApp.appearance = value == "system" ? nil : NSAppearance(named: value == "dark" ? .darkAqua : .aqua)
            }
            .onChange(of: store.pendingReport?.id) { _, _ in
                handlePendingReportChange()
            }
    }

    private var rootWithSheets: some View {
        rootWithLifecycle
            .sheet(isPresented: $showSetupWizard) {
                SetupWizardView(store: store, monitor: sixmMonitor) {
                    UserDefaults.standard.set(true, forKey: "hasCompletedSetup")
                    showSetupWizard = false
                }
            }
            .sheet(item: $store.pendingReport) { report in
                pendingReportSheet(report)
            }
    }

    private func handlePendingReportChange() {
        guard let report = store.pendingReport,
              autoInstallFiles.remove(report.sourceURL) != nil,
              report.verdict == .compatible,
              report.safety == .clean else { return }
        store.installPending()
        if store.pendingReport == nil { ZipRecord.save(report) }
    }

    @ViewBuilder
    private func pendingReportSheet(_ report: ModAnalysisReport) -> some View {
        AnalysisSheet(
            report: report,
            hasGameDir: store.modsDir != nil,
            onCancel: { store.cancelPending() },
            onInstall: { githubRepo in
                store.installPending(githubRepo: githubRepo)
                // pendingReport is cleared only when the install succeeded.
                if store.pendingReport == nil { ZipRecord.save(report) }
            }
        )
        .overlay {
            if let names = store.bundledConflict {
                BundledDependencyDialog(names: names, cancel: { store.bundledConflict = nil }) {
                    store.installPending(replacingBundled: true)
                    if store.pendingReport == nil { ZipRecord.save(report) }
                }
                .transition(noAnimations ? .identity : .opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(noAnimations ? nil : .easeOut(duration: 0.2), value: store.bundledConflict)
        .onDisappear { store.bundledConflict = nil }
    }

    @AppStorage("noAnimations") private var noAnimations = false
    @AppStorage("lowMemory") private var lowMemory = false
    @AppStorage("autoLaunch") private var autoLaunch = false
    @AppStorage("perfFrameGenFactor") private var perfFrameGenFactor = "default"
    private static var didAutoLaunch = false

    private func launch() {
        store.launchUsingSettings()
    }

    @Namespace private var navHighlight

    @ViewBuilder
    private var windowBackdrop: some View {
        if activeTheme.isGlass {
            ClearWindowBackdrop()
                .ignoresSafeArea()
        } else {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                RadialGradient(
                    colors: [activeTheme.accent.opacity(0.09), .clear],
                    center: themeManager.isRightRail ? .topTrailing : .topLeading,
                    startRadius: 20,
                    endRadius: 520
                )
                RadialGradient(
                    colors: [activeTheme.accentSecondary.opacity(0.06), .clear],
                    center: themeManager.isRightRail ? .bottomLeading : .bottomTrailing,
                    startRadius: 20,
                    endRadius: 500
                )
            }
            .ignoresSafeArea()
        }
    }

    /// Detached floating vertical glass rail positioned on the left or right edge.
    private var sideRail: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Brand header
            HStack(spacing: 10) {
                SunsetMark(live: store.gameRunning)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Leonida")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(store.gameRunning ? activeTheme.accent : Color.secondary.opacity(0.45))
                            .frame(width: 6, height: 6)
                        Text(store.gameRunning ? "Game Live" : "Ready")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(store.gameRunning ? activeTheme.accent : .secondary)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(noAnimations ? nil : Theme.navSpring) {
                        themeManager.railSide = themeManager.isRightRail ? "left" : "right"
                    }
                } label: {
                    Image(systemName: themeManager.isRightRail ? "sidebar.left" : "sidebar.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(activeTheme.isGlass ? 0.10 : 0.06)))
                }
                .buttonStyle(.plain)
                .help(themeManager.isRightRail ? "Move rail to left" : "Move rail to right")
            }
            .padding(.horizontal, 4)
            .padding(.top, 4)

            // Vertical navigation pills (grouped for faster scanning)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(SidebarSection.grouped, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 2.5) {
                            Text(group.title)
                                .font(.system(size: 9.5, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 11)
                                .padding(.bottom, 1)

                            ForEach(group.items) { item in
                                let isDisabledTab = item == .multiplayer
                                let active = selection == item && !isDisabledTab
                                Button {
                                    if isDisabledTab {
                                        showMultiplayerDisabledAlert = true
                                        return
                                    }
                                    withAnimation(noAnimations ? nil : Theme.navSpring) {
                                        selection = item
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.icon)
                                            .font(.system(size: 13, weight: active ? .semibold : .medium))
                                            .frame(width: 20)
                                        Text(item.rawValue)
                                            .font(.system(size: 13, weight: active ? .semibold : .medium))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                        if isDisabledTab {
                                            Text("Off")
                                                .font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 5.5)
                                                .padding(.vertical, 1.5)
                                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                                                .foregroundStyle(.tertiary)
                                        } else if item == .mods && !store.installedMods.isEmpty {
                                            Text("\(store.installedMods.count)")
                                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(
                                                    Capsule().fill(
                                                        active
                                                            ? activeTheme.foregroundOnAccent.opacity(0.22)
                                                            : Color.primary.opacity(0.08)
                                                    )
                                                )
                                        } else if item == .achievements {
                                            Text("\(achievements.unlockedCount)/\(AchievementCatalog.all.count)")
                                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                                .padding(.horizontal, 5.5)
                                                .padding(.vertical, 1.5)
                                                .background(
                                                    Capsule().fill(
                                                        active
                                                            ? activeTheme.foregroundOnAccent.opacity(0.22)
                                                            : Color.primary.opacity(0.08)
                                                    )
                                                )
                                                .foregroundStyle(active ? activeTheme.foregroundOnAccent : .secondary)
                                        } else if item == .performance && (perfFrameGenFactor == "3" || perfFrameGenFactor == "4") {
                                            Text("\(perfFrameGenFactor)×")
                                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                                .padding(.horizontal, 5.5)
                                                .padding(.vertical, 1.5)
                                                .background(
                                                    Capsule().fill(
                                                        active
                                                            ? activeTheme.foregroundOnAccent.opacity(0.22)
                                                            : activeTheme.accent.opacity(0.16)
                                                    )
                                                )
                                                .foregroundStyle(active ? activeTheme.foregroundOnAccent : activeTheme.accent)
                                        }
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background {
                                        if active {
                                            Color.clear
                                                .adaptiveGlassPill(isGlass: activeTheme.isGlass, tint: activeTheme.accent, cornerRadius: 10, interactive: false)
                                                .shadow(color: activeTheme.isGlass ? .clear : activeTheme.accent.opacity(0.24), radius: 6, y: 2)
                                                .matchedGeometryEffect(id: "rail-pill", in: navHighlight)
                                        }
                                    }
                                    .foregroundStyle(isDisabledTab ? Color.secondary.opacity(0.45) : (active ? activeTheme.foregroundOnAccent : Color.primary.opacity(0.84)))
                                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .keyboardShortcut(shortcut(for: item))
                                .help(isDisabledTab
                                      ? Text("Multiplayer is currently broken and disabled until a future update.")
                                      : Text("\(item.rawValue) (⌘\(String(shortcut(for: item).key.character)))"))
                            }
                        }
                    }
                }
            }

            Divider().opacity(0.45)

            // Compact inline theme swatch picker
            HStack(spacing: 6) {
                ForEach(AppTheme.allCases) { theme in
                    let selected = themeManager.current == theme
                    Button {
                        withAnimation(noAnimations ? nil : .easeInOut(duration: 0.24)) {
                            themeManager.current = theme
                        }
                    } label: {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: theme.swatchColors,
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(selected ? 0.95 : 0.25), lineWidth: selected ? 2 : 0.75)
                            )
                            .scaleEffect(selected ? 1.15 : 1.0)
                            .shadow(color: selected ? theme.accent.opacity(0.55) : .clear, radius: 4)
                    }
                    .buttonStyle(.plain)
                    .help("Theme: \(theme.name)")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)

            // Game folder + status
            Button {
                store.chooseGameFolderOrExe()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(activeTheme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.gameDirPath.isEmpty ? "Select game…" : URL(fileURLWithPath: store.gameDirPath).lastPathComponent)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(playSeconds >= 60 ? "\(playSeconds / 3600)h \(playSeconds % 3600 / 60)m played" : store.statusMessage)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(activeTheme.isGlass ? 0.08 : 0.045))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 0.75)
                        )
                )
            }
            .buttonStyle(.plain)
            .help(store.gameDirPath.isEmpty ? "Choose your game folder" : store.gameDirPath)

            // Primary Launch CTA
            Button {
                launch()
            } label: {
                HStack(spacing: 7) {
                    if store.isLaunching {
                        ProgressView().controlSize(.mini).tint(activeTheme.foregroundOnAccent)
                    } else if store.gameRunning {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                    }
                    Text(store.isLaunching ? "Launching…" : (store.gameRunning ? "Game Live" : "Play"))
                        .font(.system(size: 13.5, weight: .bold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(SunsetButtonStyle())
            .disabled(store.isLaunching || store.gameExePath.isEmpty || store.gameRunning)
            .keyboardShortcut(.return, modifiers: .command)
            .help(store.gameRunning ? "Game is currently running" : "Launch Game (⌘Return)")

            // Bottom utility row
            HStack(spacing: 6) {
                Button {
                    showSetupWizard = true
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Setup Wizard & WinMac Patches")

                Button {
                    store.openModsFolder()
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(store.modsDir == nil)
                .help("Open Mods Folder")

                Menu {
                    ForEach(store.profiles.keys.sorted(), id: \.self) { name in
                        Button((store.isActiveProfile(name) ? "✓ " : "") + "Use “\(name)”") { store.applyProfile(name) }
                    }
                    Button("Save Current Setup…") { store.saveProfile() }
                    Menu("Delete Profile") {
                        ForEach(store.profiles.keys.sorted(), id: \.self) { name in
                            Button(name) { store.deleteProfile(name) }
                        }
                    }
                    .disabled(store.profiles.isEmpty)
                    Divider()
                    Button("Back Up Mods Folder") { store.backupMods() }
                    FinderMenu(store: store)
                } label: {
                    Image(systemName: "square.stack.3d.down.right")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(store.gameRunning || store.isLaunching)
                .help("Profiles & Backups")

                if let undo = store.undoAction {
                    Button {
                        store.undoLast()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .help("Undo \(undo.label) (⌥⌘Z)")
                    .disabled(store.gameRunning || store.isLaunching || store.finder != nil)
                }

                if store.updateVersion != nil {
                    Button { store.downloadUpdate() } label: {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(activeTheme.accent)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .help(store.updateStatus)
                    .anchorPreference(key: UpdateAnchor.self, value: .bounds) { $0 }
                    .opacity(store.showUpdatePopup ? 0 : 1)
                }

                Spacer(minLength: 0)

                Text("v\(store.appVersion)")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
        .padding(13)
        .frame(width: 226)
        .frame(maxHeight: .infinity)
        .adaptiveGlassPanel(isGlass: activeTheme.isGlass, cornerRadius: 20)
    }

    private var mainCanvas: some View {
        Group {
            switch selection {
            case .mods:
                ModsPageView(store: store, sixmMonitor: sixmMonitor)
            case .multiplayer:
                MultiplayerView(store: store, session: multiplayer, splitScreen: splitScreen)
            case .online:
                OnlineView(store: store)
            case .duo:
                JasonLuciaView(store: store)
            case .achievements:
                AchievementsView()
            case .keybinds:
                KeybindsView(store: store)
            case .performance:
                PerformanceView(store: store)
            case .logs:
                LiveLogsView(store: store)
            case .supported:
                SupportedModsView(store: store)
            case .saves:
                SavesView()
            case .rpc:
                RPCView(store: store, rpc: rpc)
            case .scripts:
                ScriptsView(store: store)
            case .settings:
                SettingsView(store: store, showSetupWizard: $showSetupWizard)
            }
        }
        .id(selection)
        .transition(.opacity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(noAnimations ? nil : .easeOut(duration: 0.14), value: selection)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .adaptiveGlassPanel(isGlass: activeTheme.isGlass, cornerRadius: 20)
    }

    private func shortcut(for item: SidebarSection) -> KeyboardShortcut {
        let number = (SidebarSection.allCases.firstIndex(of: item) ?? 0) + 1
        return KeyboardShortcut(KeyEquivalent(Character("\(number % 10)")))
    }
}

struct ModsPageView: View {
    @ObservedObject var store: ModStore
    @ObservedObject var sixmMonitor: SixMUIMonitor
    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText = ""
    @State private var selectedModID: String?
    @State private var pendingRemoval: InstalledMod?
    @AppStorage("modFilter") private var show = "all"
    @AppStorage("confirmRemove") private var confirmRemove = true
    @FocusState private var searchFocused: Bool

    private var filteredMods: [InstalledMod] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = store.installedMods.filter { show == "all" || $0.enabled == (show == "on") }
        guard !q.isEmpty else { return shown }
        return shown.filter {
            $0.fileName.localizedCaseInsensitiveContains(q) || $0.tag.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedMod: InstalledMod? {
        guard let id = selectedModID else { return nil }
        return store.installedMods.first { $0.id == id }
    }

    private var enabledCount: Int { store.installedMods.filter(\.enabled).count }
    private var disabledCount: Int { store.installedMods.count - enabledCount }

    private var sessionModeLabel: (text: String, color: Color) {
        if store.hasSinglePlayerMultiplayerConflict { return ("Conflict", .orange) }
        if store.hasSixMHostEnabled { return ("Online (SixM)", Theme.accent) }
        if store.hasViceHookEnabled { return ("Story (VINCO)", .green) }
        return ("Standalone", .secondary)
    }

    /// One row per zip, plus files that share a name (ignoring extension and "_host").
    private var groups: [ModGroup] {
        let zips = ZipRecord.load()
        var merged: [(keys: Set<String>, mods: [InstalledMod])] = []
        for mod in filteredMods {
            var base = (mod.id as NSString).deletingPathExtension
            if base.hasSuffix("_host") { base = String(base.dropLast(5)) }
            var keys: Set<String> = [base]
            if let zip = zips[mod.id] { keys.insert("zip:" + zip) }
            var mods = [mod]
            for i in merged.indices.reversed() where !merged[i].keys.isDisjoint(with: keys) {
                keys.formUnion(merged[i].keys)
                mods += merged.remove(at: i).mods
            }
            merged.append((keys, mods))
        }
        return merged.map { entry in
            let zip = entry.keys.filter { $0.hasPrefix("zip:") }.sorted().first
            let title = zip.map { String($0.dropFirst(4)) } ?? entry.keys.sorted()[0]
            return ModGroup(id: entry.keys.sorted().joined(separator: "|"), title: title,
                            fromZip: zip != nil, mods: entry.mods.sorted { $0.id < $1.id })
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Installed Mods",
                subtitle: "Manage plugins, resolve conflicts, and inspect hotkeys."
            ) {
                HStack(spacing: 8) {
                    if store.hasOverrideFolder {
                        StatusBadge(text: "override/ active", color: .green)
                    }
                    Button {
                        store.openModsFolder()
                    } label: {
                        Label("Mods Folder", systemImage: "folder")
                    }
                    .controlSize(.small)
                    .disabled(store.modsDir == nil)
                    Button("Add Mod…", action: openModPicker)
                        .keyboardShortcut("o")
                        .help("Add a mod (⌘O)")
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button {
                        store.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .help("Refresh (⌘R)")
                    .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                // Overview summary strip (clickable filters)
                HStack(spacing: 10) {
                    metricTile("Total Installed", value: "\(store.installedMods.count)", active: show == "all", color: .primary) {
                        withAnimation(.easeOut(duration: 0.14)) { show = "all" }
                    }
                    metricTile("Enabled", value: "\(enabledCount)", active: show == "on", color: Theme.accent) {
                        withAnimation(.easeOut(duration: 0.14)) { show = "on" }
                    }
                    metricTile("Disabled", value: "\(disabledCount)", active: show == "off", color: .secondary) {
                        withAnimation(.easeOut(duration: 0.14)) { show = "off" }
                    }
                    modeSummaryTile
                }

                // Conflict notices
                if store.hasSinglePlayerMultiplayerConflict {
                    InlineNotice("ViceHook (VINCO) and SixM are both enabled. Running both together can cause a black screen.", tone: .warning) {
                        HStack(spacing: 6) {
                            Button("Use VINCO") {
                                store.undoable("switching to VINCO") { store.switchToSinglePlayerVINCO() }
                            }
                            .controlSize(.small)
                            Button("Use SixM") {
                                store.undoable("switching to SixM") { store.switchToMultiplayerSixM() }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
                let conflicts = store.detectedConflicts
                if !conflicts.isEmpty {
                    InlineNotice(conflicts.joined(separator: "  ·  "), tone: .warning)
                }

                // Two-column split: Main table + Inspector rail
                HStack(alignment: .top, spacing: 14) {
                    // Left column: toolbar + mod table
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            TextField("Filter mods…", text: $searchText)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .focused($searchFocused)
                                .onExitCommand { searchText = "" }
                                .help("⌘F to search, Esc to clear")
                                .background {
                                    Button("Search") { searchFocused = true }
                                        .keyboardShortcut("f")
                                        .opacity(0)
                                        .accessibilityHidden(true)
                                }
                            Menu {
                                Button("Enable All") { store.undoable("Enable All") { store.setAllModsEnabled(true) } }
                                Button("Disable All") { store.undoable("Disable All") { store.setAllModsEnabled(false) } }
                            } label: {
                                Label("Actions", systemImage: "ellipsis.circle")
                            }
                            .controlSize(.small)
                            .fixedSize()
                            .disabled(store.installedMods.isEmpty)
                        }

                        if filteredMods.isEmpty {
                            EmptyStatePanel(
                                icon: "shippingbox",
                                title: store.installedMods.isEmpty ? "No mods installed yet" : "No mods match your filter",
                                message: store.installedMods.isEmpty
                                    ? "Drop a .zip, .dll, or .asi onto the install panel on the right, or click Add Mod…."
                                    : "Clear the search or click Total Installed above."
                            )
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                        } else {
                            VStack(spacing: 0) {
                                // Column header
                                HStack(spacing: 12) {
                                    Text("PLUGIN")
                                    Spacer()
                                    Text("SIZE")
                                        .frame(width: 68, alignment: .trailing)
                                    Text("ON")
                                        .frame(width: 40, alignment: .center)
                                }
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                Divider().opacity(0.6)

                                ScrollView {
                                    LazyVStack(spacing: 0) {
                                        ForEach(Array(groups.enumerated()), id: \.element.id) { idx, group in
                                            if idx > 0 {
                                                Divider().opacity(0.55).padding(.leading, 52)
                                            }
                                            ModGroupRow(
                                                store: store,
                                                group: group,
                                                selectedModID: $selectedModID
                                            )
                                        }
                                    }
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: store.installedMods)
                                }
                            }
                            .background(Theme.cardFill)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Right column: Inspector + compact permanent drop zone
                    VStack(spacing: 12) {
                        inspectorPanel
                        dropZoneCard
                    }
                    .frame(width: 242)
                }
                .frame(maxHeight: .infinity)

                HStack(alignment: .firstTextBaseline) {
                    Text("In game, press \(keyName(store.keybinds.modsHudKey)) to check loaded mods.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    VirusTotalNote()
                }
            }
            .padding(24)
        }
        .confirmationDialog("Remove this mod file?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval) { mod in
            Button("Remove \(mod.fileName)", role: .destructive) {
                store.removeMod(mod)
                if selectedModID == mod.id { selectedModID = nil }
            }
        } message: { _ in
            Text("The file moves to the Trash. You can undo this from the status bar.")
        }
    }

    private func metricTile(_ label: String, value: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(active ? color : .primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(active ? color.opacity(0.09) : Theme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(active ? color.opacity(0.35) : Theme.border, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private var modeSummaryTile: some View {
        let mode = sessionModeLabel
        return VStack(alignment: .leading, spacing: 2) {
            Text("Profile Mode")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Circle().fill(mode.color).frame(width: 7, height: 7)
                Text(mode.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    @ViewBuilder
    private var inspectorPanel: some View {
        if let mod = selectedMod {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ModIcon(mod: mod)
                    VStack(alignment: .leading, spacing: 2) {
                        Text((mod.fileName as NSString).deletingPathExtension)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        StatusBadge(text: mod.enabled ? "Enabled" : "Disabled", color: mod.enabled ? Theme.accent : .secondary)
                    }
                    Spacer()
                }

                Divider().opacity(0.6)

                VStack(alignment: .leading, spacing: 7) {
                    inspectorRow("File", mod.fileName)
                    inspectorRow("Type", mod.tag)
                    inspectorRow("Size", ByteCountFormatter.string(fromByteCount: mod.size, countStyle: .file))
                }

                Divider().opacity(0.6)

                VStack(alignment: .leading, spacing: 5) {
                    Text("COMPATIBILITY")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    let badges = store.compatibilityBadges(for: mod)
                    if badges.isEmpty {
                        Text("No special requirements detected.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(badges.enumerated()), id: \.offset) { _, b in
                            HStack(alignment: .top, spacing: 6) {
                                StatusBadge(text: b.text, color: b.tone == "green" ? .green : b.tone == "cyan" ? .cyan : .orange)
                                Text(b.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                Divider().opacity(0.6)

                VStack(alignment: .leading, spacing: 4) {
                    Text("HOTKEY / NOTES")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    ModKeyLine(store: store, mod: mod)
                }

                Spacer(minLength: 4)

                VStack(spacing: 6) {
                    Button {
                        store.toggleMod(mod)
                    } label: {
                        Label(mod.enabled ? "Disable Plugin" : "Enable Plugin", systemImage: mod.enabled ? "pause.circle" : "play.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(mod.enabled ? .secondary : Theme.accent)

                    HStack(spacing: 6) {
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([mod.url])
                        }
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        Button("Only This") { store.useOnly(mod) }
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .disabled(store.gameRunning)
                    }

                    Button(role: .destructive) {
                        if confirmRemove { pendingRemoval = mod } else {
                            store.removeMod(mod)
                            selectedModID = nil
                        }
                    } label: {
                        Label("Move to Trash", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            .transition(.opacity)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(.tertiary)
                Text("Select a plugin")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("Click any row to inspect file details, edit hotkey notes, or reveal it in Finder.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
        }
    }

    private func inspectorRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var dropZoneCard: some View {
        VStack(spacing: 6) {
            if store.isAnalyzing {
                ProgressView().controlSize(.small)
                Text("Analyzing package…")
                    .font(.caption.weight(.medium))
            } else {
                Image(systemName: "plus.square.dashed")
                    .font(.system(size: 20))
                    .foregroundStyle(isDropTargeted ? Theme.accent : .secondary)
                Text("Drop .zip, .dll, or .asi")
                    .font(.caption.weight(.semibold))
                Text("Scanned before install")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDropTargeted ? Theme.accent.opacity(0.10) : Theme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Theme.accent : Color.secondary.opacity(0.28),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: openModPicker)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isDropTargeted)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { store.acceptDrop($0) }
    }

    private func openModPicker() {
        let panel = NSOpenPanel()
        panel.title = "Select a mod folder, ZIP, DLL, or ASI"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if let asi = UTType(filenameExtension: "asi"), let dll = UTType(filenameExtension: "dll") {
            panel.allowedContentTypes = [.zip, dll, asi]
        } else {
            panel.allowedContentTypes = [.zip]
        }
        if panel.runModal() == .OK {
            for url in panel.urls {
                store.queueInspect(url: url, provides: [])
            }
        }
    }
}

private func keyName(_ key: String) -> String {
    if key.hasPrefix("f"), Int(key.dropFirst()) != nil { return "Fn+" + key.uppercased() }
    let names = ["tilde": "`", "backslash": "\\", "lbracket": "[", "rbracket": "]"]
    return names[key] ?? key.capitalized
}

/// Shows a known mod's keys, or lets the user write down the key for any other mod.
private struct ModKeyLine: View {
    @ObservedObject var store: ModStore
    let mod: InstalledMod
    @AppStorage("modKeyNotes") private var notesData = Data()

    private var known: String? {
        var id = mod.id
        // ViceHook without the VINCO menu has only the script host keys.
        if id == "vicehook.dll", !store.installedMods.contains(where: { $0.id == "vicemenu.asi" }) {
            return SupportedModsView.catalog.last { $0.files == [id] }?.hotkeys
        }
        if id == "vise-luau.asi" { id = "vise_core.dll" }
        guard var keys = SupportedModsView.catalog.first(where: { $0.files.contains(id) })?.hotkeys else { return nil }
        if id.hasPrefix("sixm"), store.keybinds.sixmMenuKey != "f8" {
            keys = "\(keyName(store.keybinds.sixmMenuKey)) Menu · " + keys
        }
        return keys
    }

    private var notes: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: notesData)) ?? [:]
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "keyboard")
            if let known {
                Text(known)
            } else {
                TextField("Add its key (see the mod's readme)", text: Binding(
                    get: { notes[mod.id] ?? "" },
                    set: { value in
                        var all = notes
                        all[mod.id] = value.isEmpty ? nil : value
                        notesData = (try? JSONEncoder().encode(all)) ?? notesData
                    }))
                    .textFieldStyle(.plain)
                    .frame(width: 230)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Remembers which zip each installed file came from.
private enum ZipRecord {
    static func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: "modZips") as? [String: String] ?? [:]
    }

    static func save(_ report: ModAnalysisReport) {
        var zips = load()
        let files = report.installableFiles.compactMap { $0.installTarget?.lowercased() }
        let plugins = files.filter { $0.hasSuffix(".dll") || $0.hasSuffix(".asi") }
        let name = (report.displayName as NSString).deletingPathExtension
        for file in files {
            zips[file] = report.isZip && plugins.count > 1 ? name : nil
        }
        UserDefaults.standard.set(zips, forKey: "modZips")
    }
}

private struct ModGroup: Identifiable {
    let id: String
    let title: String
    let fromZip: Bool
    let mods: [InstalledMod]
}

private struct ModGroupRow: View {
    @ObservedObject var store: ModStore
    let group: ModGroup
    @Binding var selectedModID: String?
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if group.mods.count == 1 {
                row(group.mods[0], title: name(group.mods[0]), detail: group.mods[0].tag)
            } else {
                header
                if expanded {
                    ForEach(group.mods) { mod in
                        Divider().opacity(0.45).padding(.leading, 64)
                        row(mod, title: group.mods.filter({ name($0) == name(mod) }).count > 1 ? name(mod) + " (" + mod.url.pathExtension.uppercased() + ")" : name(mod), detail: mod.tag)
                            .padding(.leading, 22)
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private func name(_ mod: InstalledMod) -> String {
        (mod.fileName as NSString).deletingPathExtension
    }

    private var header: some View {
        let first = group.mods[0]
        return HStack(spacing: 12) {
            ModIcon(mod: first)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(group.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    StatusBadge(text: "\(group.mods.filter(\.enabled).count)/\(group.mods.count)", color: group.mods.contains(where: \.enabled) ? Theme.accent : .secondary)
                }
                Text("\(group.mods.count) files grouped")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { expanded.toggle() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(expanded ? "Hide files" : "Show files")
            Toggle("", isOn: Binding(
                get: { group.mods.allSatisfy(\.enabled) },
                set: { on in
                    for mod in group.mods where mod.enabled != on { store.toggleMod(mod) }
                }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 40)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .modifier(SubtleHoverRow())
        .onTapGesture {
            selectedModID = first.id
        }
    }

    private func row(_ mod: InstalledMod, title: String, detail: String) -> some View {
        let isSelected = selectedModID == mod.id
        return HStack(spacing: 12) {
            ModIcon(mod: mod)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(mod.enabled ? .primary : .secondary)
                        .lineLimit(1)
                    ForEach(Array(store.compatibilityBadges(for: mod).prefix(2).enumerated()), id: \.offset) { _, b in
                        StatusBadge(text: b.text, color: b.tone == "green" ? .green : b.tone == "cyan" ? .cyan : .orange)
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(ByteCountFormatter.string(fromByteCount: mod.size, countStyle: .file))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 68, alignment: .trailing)
            Toggle("", isOn: Binding(get: { mod.enabled }, set: { _ in store.toggleMod(mod) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 40)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(isSelected ? Theme.accent.opacity(0.11) : Color.clear)
        .contentShape(Rectangle())
        .modifier(SubtleHoverRow())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.12)) {
                selectedModID = mod.id
            }
        }
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([mod.url])
            }
            Button("Use Only This Mod") { store.useOnly(mod) }
                .disabled(store.gameRunning)
            Button("Copy File Name") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(mod.fileName, forType: .string)
            }
        }
    }
}

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case appearance = "Appearance"
    case behavior = "Behavior"
    case tools = "Tools & Logs"
    case about = "About"

    var id: String { rawValue }
}

private struct SettingsView: View {
    @ObservedObject var store: ModStore
    @Binding var showSetupWizard: Bool
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var winmacUpdater = WinMacUpdateChecker.shared
    @State private var category: SettingsCategory = .appearance
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("noAnimations") private var noAnimations = false
    @AppStorage("onLaunch") private var onLaunch = "stay"
    @AppStorage("autoLaunch") private var autoLaunch = false
    @AppStorage("confirmRemove") private var confirmRemove = true
    @AppStorage("experimentalMetalOverlay") private var experimentalMetalOverlay = false
    @State private var showLogs = false
    @State private var consentNote = ""

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Settings", subtitle: "Customize appearance, launch behavior, tools, and consent.") {
                Picker("Category", selection: Binding(
                    get: { category },
                    set: { next in
                        guard next != category else { return }
                        withAnimation(.easeOut(duration: 0.15)) { category = next }
                    }
                )) {
                    ForEach(SettingsCategory.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
            }

            ScrollView {
                Group {
                    switch category {
                    case .appearance: appearancePane.transition(.opacity)
                    case .behavior: behaviorPane.transition(.opacity)
                    case .tools: toolsPane.transition(.opacity)
                    case .about: aboutPane.transition(.opacity)
                    }
                }
                .padding(24)
            }
        }
        .sheet(isPresented: $showLogs) {
            VStack(spacing: 0) {
                HStack {
                    Text("Launch Logs").font(.headline)
                    Spacer()
                    Button("Done") { showLogs = false }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                Divider()
                LogsPageView(store: store)
            }
            .frame(minWidth: 720, minHeight: 500)
        }
    }

    private var appearancePane: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionSurface(title: "Theme Gallery", systemImage: "paintpalette") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
                    ForEach(AppTheme.allCases) { theme in
                        let selected = themeManager.current == theme
                        Button {
                            withAnimation(noAnimations ? nil : .easeInOut(duration: 0.22)) {
                                themeManager.current = theme
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                // Mini layout preview
                                HStack(spacing: 4) {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(theme.accent.opacity(0.65))
                                        .frame(width: 24)
                                    VStack(spacing: 3) {
                                        RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.16)).frame(height: 6)
                                        RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.08)).frame(maxHeight: .infinity)
                                    }
                                }
                                .padding(6)
                                .frame(height: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(LinearGradient(colors: [theme.swatchColors[0].opacity(0.22), theme.swatchColors.last!.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                )

                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(theme.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(theme.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(theme.accent)
                                    }
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? theme.accent.opacity(0.10) : Color.primary.opacity(0.03)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? theme.accent.opacity(0.7) : Theme.border, lineWidth: selected ? 1.5 : 0.75))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(alignment: .top, spacing: 14) {
                SectionSurface(title: "Sidebar Side", systemImage: "sidebar.left") {
                    HStack(spacing: 10) {
                        sideCard("left", label: "Left Rail")
                        sideCard("right", label: "Right Rail")
                    }
                }

                SectionSurface(title: "Display & Motion", systemImage: "circle.lefthalf.filled") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Color Mode", selection: $appearance) {
                            Text("System").tag("system")
                            Text("Light").tag("light")
                            Text("Dark").tag("dark")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)

                        Toggle("Reduce animations", isOn: $noAnimations)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private func sideCard(_ side: String, label: String) -> some View {
        let selected = themeManager.railSide == side
        return Button {
            withAnimation(noAnimations ? nil : Theme.navSpring) {
                themeManager.railSide = side
            }
        } label: {
            VStack(spacing: 6) {
                HStack(spacing: 3) {
                    if side == "left" {
                        RoundedRectangle(cornerRadius: 2).fill(selected ? Theme.accent : Color.secondary.opacity(0.4)).frame(width: 14)
                        RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.1))
                    } else {
                        RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.1))
                        RoundedRectangle(cornerRadius: 2).fill(selected ? Theme.accent : Color.secondary.opacity(0.4)).frame(width: 14)
                    }
                }
                .padding(5)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
                Text(label)
                    .font(.caption.weight(selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Theme.accent : .secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var behaviorPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionSurface(title: "Launching & Safety", systemImage: "play.rectangle") {
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("When the game starts").font(.subheadline.weight(.medium))
                            Text(onLaunch == "quit" ? "Hides while playing, then quits cleanly on exit." : "Choose what happens to the loader window during play.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $onLaunch) {
                            Text("Keep Open").tag("stay")
                            Text("Hide").tag("hide")
                            Text("Quit").tag("quit")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)
                        .controlSize(.small)
                    }
                    Divider().opacity(0.6)
                    Toggle("Launch game automatically when loader opens", isOn: $autoLaunch)
                        .toggleStyle(.switch).controlSize(.small)
                    Divider().opacity(0.6)
                    Toggle("Ask for confirmation before moving a mod to Trash", isOn: $confirmRemove)
                        .toggleStyle(.switch).controlSize(.small)
                }
            }

            SectionSurface(title: "Experimental Bridge", systemImage: "sparkles") {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Metal Overlay Bridge (Win32 layered windows → Metal)", isOn: $experimentalMetalOverlay)
                        .toggleStyle(.switch).controlSize(.small)
                    Text("Routes ViceHook, Kerosene, and ViceDash overlays onto the native Metal layer so they render cleanly in fullscreen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            SectionSurface(title: "WinMac Updates", systemImage: "arrow.triangle.2.circlepath") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Installed: \(winmacUpdater.installedVersion)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("Check automatically", isOn: $winmacUpdater.autoCheckEnabled)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    HStack(spacing: 8) {
                        Button(winmacUpdater.isChecking ? "Checking..." : "Check for WinMac Updates") {
                            Task { await winmacUpdater.check(store: store, manual: true) }
                        }
                        .controlSize(.small)
                        .disabled(winmacUpdater.isChecking || winmacUpdater.isInstalling)

                        if let update = winmacUpdater.availableUpdate {
                            Button("Install \(update.tag) & Keep Patches") {
                                Task { await winmacUpdater.installUpdateKeepingPatches(store: store) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(winmacUpdater.isInstalling)
                        }
                    }
                    if winmacUpdater.isInstalling || winmacUpdater.progressFinished {
                        VStack(alignment: .leading, spacing: 4) {
                            if winmacUpdater.progressIndeterminate {
                                ProgressView().progressViewStyle(.linear)
                            } else {
                                ProgressView(value: winmacUpdater.progressValue, total: 1.0)
                                    .progressViewStyle(.linear)
                                    .tint(winmacUpdater.progressFinished ? .green : Theme.accent)
                            }
                            HStack {
                                Text(winmacUpdater.progressStage)
                                    .font(.caption2.weight(.semibold))
                                Spacer()
                                Text(winmacUpdater.progressDetail)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !winmacUpdater.statusMessage.isEmpty {
                        InlineStatusText(message: winmacUpdater.statusMessage)
                    }
                    Text("Never installs automatically. Choosing Install backs up your patched WinMac files, updates safely, and reapplies Leonida patches.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 14) {
                SectionSurface(title: "Consent & Onboarding", systemImage: "checkmark.shield") {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("Reset experimental patch consent") {
                            UserDefaults.standard.set(false, forKey: "perfPatchesConsentAccepted")
                            consentNote = "Experimental patch consent reset."
                        }
                        .controlSize(.small)
                        Button("Reset Online Server Rules acceptance") {
                            UserDefaults.standard.set(false, forKey: "onlineRulesAccepted")
                            consentNote = "Online Server Rules acceptance reset."
                        }
                        .controlSize(.small)
                        if !consentNote.isEmpty {
                            InlineStatusText(message: consentNote)
                        }
                    }
                }

                SectionSurface(title: "Updates", systemImage: "arrow.down.circle") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(store.updateStatus.isEmpty ? "Up to date" : store.updateStatus)
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Button("Check for Updates") { store.checkForUpdates() }
                                .controlSize(.small)
                            if store.updateVersion != nil {
                                Button("Download Update") { store.downloadUpdate() }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }

    private var toolsPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionSurface(title: "WinMac Paths", systemImage: "folder") {
                VStack(spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Launch Script").font(.subheadline.weight(.medium))
                            Text(store.launcherURL?.path ?? "repro-native.sh not found")
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        }
                        Spacer()
                        Button("Choose WinMac…") { store.chooseWinMacFolder() }.controlSize(.small)
                        Button("Choose Script…") { store.chooseLauncherScript() }.controlSize(.small)
                    }
                    Divider().opacity(0.6)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Setup Wizard").font(.subheadline.weight(.medium))
                            Text("Re-run initial setup or apply WinMac NUI / F7 patches.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open Setup Wizard") { showSetupWizard = true }.controlSize(.small)
                        Button("Open Mods Folder") { store.openModsFolder() }
                            .controlSize(.small).disabled(store.modsDir == nil)
                    }
                }
            }

            SectionSurface(title: "Diagnostics & Logs", systemImage: "wrench.and.screwdriver") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    toolTile("View Launch Logs", subtitle: "Open built-in log sheet", icon: "terminal") { showLogs = true }
                    toolTile("Reveal Last Log", subtitle: "Show mod-loader-last.log in Finder", icon: "doc.text.magnifyingglass", disabled: store.launchRoot == nil) {
                        if let root = store.launchRoot {
                            NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent("bench-logs/mod-loader-last.log")])
                        }
                    }
                    toolTile("Copy Diagnostics", subtitle: "Copy system & mod report", icon: "doc.on.clipboard") { store.copyDiagnostics() }
                    toolTile("Toggle Mod HUD", subtitle: "Show in-game status overlay (⌃⌥M)", icon: "rectangle.on.rectangle") { ModHUD.shared.toggle() }
                }
            }
        }
    }

    private func toolTile(_ title: String, subtitle: String, icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Theme.accent.opacity(0.12)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    private var aboutPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionSurface {
                HStack(spacing: 14) {
                    SunsetMark(live: store.gameRunning)
                        .scaleEffect(1.2)
                        .padding(6)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Leonida Mod Loader")
                            .font(.title3.weight(.bold))
                        Text("Version \(store.appVersion) · Supports WinMac only · GPL-3.0-or-later")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("WinMac on GitHub", destination: URL(string: "https://github.com/sahib453/WinMac")!)
                        .font(.caption.weight(.medium))
                }
            }

            SectionSurface(title: "Keyboard Shortcuts", systemImage: "command") {
                VStack(spacing: 8) {
                    shortcutRow("⌘ O", "Add a mod file or package")
                    Divider().opacity(0.5)
                    shortcutRow("⌘ R", "Refresh installed mods")
                    Divider().opacity(0.5)
                    shortcutRow("⌘ Return", "Launch game")
                    Divider().opacity(0.5)
                    shortcutRow("⌘ F", "Focus mod search filter")
                    Divider().opacity(0.5)
                    shortcutRow("⌘ 1–0", "Switch sidebar tabs")
                    Divider().opacity(0.5)
                    shortcutRow("⌥ ⌘ Z", "Undo last mod action")
                }
            }
        }
    }

    private func shortcutRow(_ key: String, _ desc: String) -> some View {
        HStack {
            Text(desc).font(.subheadline)
            Spacer()
            Text(key)
                .font(.caption.weight(.semibold).monospaced())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                .foregroundStyle(.secondary)
        }
    }
}

private struct DisabledNotice: View {
    let title: String

    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.title2.weight(.semibold))
            Text("Disabled until a future update")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.orange.opacity(0.18)))
                .foregroundStyle(.orange)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SixMMovedView: View {
    let openOnline: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("SixM has been moved to the Online tab.")
                .font(.title3.weight(.semibold))
            Button("Open Online", action: openOnline)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SixMWarning: View {
    var body: some View {
        Label("The SixM UI is not properly usable yet. We don't recommend using it until a future update.",
              systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12))
    }
}

struct VirusTotalNote: View {
    var body: some View {
        Text("Always scan mod files on [VirusTotal](https://www.virustotal.com) before installing.")
            .font(.caption)
            .foregroundStyle(.orange)
            .tint(.orange)
    }
}

/// Generic icon chosen by mod type, coloured by file name so similar mods differ.
struct ModIcon: View {
    let mod: InstalledMod
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var winmacUpdater = WinMacUpdateChecker.shared

    private var symbol: String {
        switch mod.tag {
        case "Host Bridge": return "network"
        case "SixM Client": return "person.2.fill"
        case "ASI Host": return "cpu"
        case "Overlay Trainer": return "slider.horizontal.3"
        case "ASI Plugin": return "puzzlepiece.fill"
        default: return "shippingbox.fill"
        }
    }

    private var color: Color { mod.enabled ? themeManager.current.accent : .secondary }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14))
            .foregroundStyle(color)
            .symbolEffect(.bounce, value: mod.enabled)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(color.opacity(0.14)))
            .accessibilityHidden(true)
    }
}


struct AnalysisSheet: View {
    let report: ModAnalysisReport
    let hasGameDir: Bool
    let onCancel: () -> Void
    let onInstall: (String) -> Void

    @State private var githubRepoText = ""

    private var normalizedRepo: String? {
        ModStore.normalizeGitHubRepo(githubRepoText)
    }

    var verdictColor: Color {
        switch report.verdict {
        case .compatible: return .green
        case .partial: return .orange
        case .incompatible: return .red
        }
    }

    var safetyColor: Color {
        switch report.safety {
        case .clean: return .green
        case .review: return .orange
        case .caution: return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: iconForVerdict(report.verdict))
                    .font(.system(size: 32))
                    .foregroundStyle(verdictColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.displayName)
                        .font(.title3.weight(.semibold))
                    HStack(spacing: 8) {
                        badge(report.verdict.rawValue, color: verdictColor)
                        badge("Safety: \(report.safety.rawValue)", color: safetyColor)
                    }
                    Text(report.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(normalizedRepo != nil ? .green : Theme.accent)
                    Text("Auto-Update Repository")
                        .font(.subheadline.weight(.semibold))
                    Text("Optional")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.16)))
                        .foregroundStyle(.secondary)
                }
                TextField("Enter the mods github repo to enable auto update", text: $githubRepoText)
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline)
                if let repo = normalizedRepo {
                    Label("Will track github.com/\(repo) for updates", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if !githubRepoText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Label("Enter owner/repo or a full https://github.com/owner/repo link", systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Compatibility & Safety Checks")
                        .font(.headline)
                    ForEach(report.findings) { f in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: iconForLevel(f.level))
                                .foregroundStyle(colorForLevel(f.level))
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.title).font(.subheadline.weight(.medium))
                                Text(f.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }

                    if !report.files.isEmpty {
                        Divider().padding(.vertical, 4)
                        Text("Files (\(report.installableFiles.count) will be added)")
                            .font(.headline)
                        ForEach(report.files) { file in
                            HStack {
                                Image(systemName: file.installTarget != nil ? "plus.circle.fill" : "minus.circle")
                                    .foregroundStyle(file.installTarget != nil ? .green : .secondary)
                                Text(file.relativePath)
                                    .font(.caption.monospaced())
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                if let arch = file.arch {
                                    Text(arch).font(.caption2).foregroundStyle(.secondary)
                                } else if file.isSkippedExe {
                                    Text("skipped .exe").font(.caption2).foregroundStyle(.secondary)
                                } else if file.isOverride {
                                    Text("override/").font(.caption2).foregroundStyle(.green)
                                }
                            }
                        }
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(maxHeight: 280)

            Divider()

            VirusTotalNote()

            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !hasGameDir {
                    Text("Select a game folder first.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Button(report.verdict == .incompatible ? "Add Anyway" : "Add to Mods") {
                    onInstall(githubRepoText)
                }
                    .buttonStyle(.borderedProminent)
                    .tint(report.verdict == .incompatible ? .red : Theme.accent)
                    .disabled(!hasGameDir || report.installableFiles.isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }

    private func iconForVerdict(_ v: CompatibilityVerdict) -> String {
        switch v {
        case .compatible: return "checkmark.shield.fill"
        case .partial: return "exclamationmark.triangle.fill"
        case .incompatible: return "xmark.octagon.fill"
        }
    }

    private func iconForLevel(_ l: FindingLevel) -> String {
        switch l {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .error: return "xmark.circle.fill"
        }
    }

    private func colorForLevel(_ l: FindingLevel) -> Color {
        switch l {
        case .ok: return .green
        case .info: return .blue
        case .warn: return .orange
        case .error: return .red
        }
    }
}

/// Compact geometric brand emblem with subtle active glow when the game is running.
private struct SunsetMark: View {
    let live: Bool
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var winmacUpdater = WinMacUpdateChecker.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let theme = themeManager.current
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.brandGradient)
            Image(systemName: live ? "play.fill" : (theme.isGlass ? "sparkles" : "square.stack.3d.up.fill"))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(theme.foregroundOnAccent)
                .scaleEffect(live && !reduceMotion ? 1.08 : 1.0)
        }
        .frame(width: 34, height: 34)
        .shadow(color: theme.accent.opacity(live ? 0.5 : 0.22), radius: live ? 9 : 4, y: 2)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.72), value: live)
        .accessibilityHidden(true)
    }
}

/// Launch button: lifts on hover and presses in on click.
private struct SunsetButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var winmacUpdater = WinMacUpdateChecker.shared
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let theme = themeManager.current
            configuration.label
                .foregroundStyle(theme.foregroundOnAccent)
                .padding(.vertical, 10)
                .adaptiveGlassPill(isGlass: theme.isGlass, tint: theme.accent, cornerRadius: 12, interactive: true)
                .shadow(color: theme.accent.opacity(enabled ? (hovering ? 0.34 : 0.18) : 0), radius: hovering ? 8 : 4, y: 2)
                .brightness(hovering && enabled ? 0.05 : 0)
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : (hovering && enabled ? 1.015 : 1)))
                .opacity(enabled ? 1 : 0.45)
                .onHover { hovering = $0 }
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: hovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}
