import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SidebarSection: String, CaseIterable, Identifiable {
    case mods = "Mods"
    case online = "Online"
    case duo = "Jason & Lucia"
    case keybinds = "Keybinds"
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
        case .online: return "person.2"
        case .duo: return "person.2.crop.square.stack"
        case .keybinds: return "keyboard"
        case .logs: return "terminal"
        case .scripts: return "scroll"
        case .rpc: return "dot.radiowaves.left.and.right"
        case .saves: return "externaldrive"
        case .supported: return "checkmark.seal"
        case .settings: return "gearshape"
        }
    }
}

@main
struct LeonidaModLoaderApp: App {
    @StateObject private var store = ModStore()
    @StateObject private var sixmMonitor = SixMUIMonitor()
    @StateObject private var rpc = RichPresence()

    var body: some Scene {
        WindowGroup("Leonida Mod Loader") {
            RootView(store: store, sixmMonitor: sixmMonitor, rpc: rpc)
                .task { Task { await rpc.run(store) } }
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
    @ObservedObject var sixmMonitor: SixMUIMonitor
    let rpc: RichPresence
    @ObservedObject private var themeManager = ThemeManager.shared
    @Environment(\.openWindow) private var openWindow
    @State private var selection: SidebarSection = .mods
    @AppStorage("playSeconds") private var playSeconds = 0
    @State private var windowDrop = false
    @AppStorage("appearance") private var appearance: String = "dark"
    @State private var showSetupWizard: Bool = !UserDefaults.standard.bool(forKey: "hasCompletedSetup")

    private var activeTheme: AppTheme { themeManager.current }

    var body: some View {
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
        .task {
            guard autoLaunch, !Self.didAutoLaunch, !showSetupWizard, !store.gameExePath.isEmpty else { return }
            Self.didAutoLaunch = true
            launch()
        }
        .onChange(of: appearance, initial: true) { _, value in
            NSApp.appearance = value == "system" ? nil : NSAppearance(named: value == "dark" ? .darkAqua : .aqua)
        }
        .sheet(isPresented: $showSetupWizard) {
            SetupWizardView(store: store, monitor: sixmMonitor) {
                UserDefaults.standard.set(true, forKey: "hasCompletedSetup")
                showSetupWizard = false
            }
        }
        .onChange(of: store.pendingReport?.id) {
            guard let report = store.pendingReport, autoInstallFiles.remove(report.sourceURL) != nil,
                  report.verdict == .compatible, report.safety == .clean else { return }
            store.installPending()
            if store.pendingReport == nil { ZipRecord.save(report) }
        }
        .overlayPreferenceValue(UpdateAnchor.self) { target in
            if store.updateVersion != nil {
                UpdateOverlay(store: store, target: target, animated: !noAnimations)
            }
        }
        .sheet(item: $store.pendingReport) { report in
            AnalysisSheet(
                report: report,
                hasGameDir: store.modsDir != nil,
                onCancel: { store.cancelPending() },
                onInstall: {
                    store.installPending()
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
    }

    @AppStorage("noAnimations") private var noAnimations = false
    @AppStorage("lowMemory") private var lowMemory = false
    @AppStorage("autoLaunch") private var autoLaunch = false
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

            // Vertical navigation pills
            VStack(spacing: 3) {
                ForEach(SidebarSection.allCases) { item in
                    let active = selection == item
                    Button {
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
                            if item == .mods && !store.installedMods.isEmpty {
                                Text("\(store.installedMods.count)")
                                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule().fill(
                                            active
                                                ? activeTheme.foregroundOnAccent.opacity(0.22)
                                                : Color.primary.opacity(0.08)
                                        )
                                    )
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6.5)
                        .background {
                            if active {
                                Color.clear
                                    .adaptiveGlassPill(isGlass: activeTheme.isGlass, tint: activeTheme.accent, cornerRadius: 11, interactive: false)
                                    .shadow(color: activeTheme.isGlass ? .clear : activeTheme.accent.opacity(0.24), radius: 6, y: 2)
                                    .matchedGeometryEffect(id: "rail-pill", in: navHighlight)
                            }
                        }
                        .foregroundStyle(active ? activeTheme.foregroundOnAccent : Color.primary.opacity(0.84))
                        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(shortcut(for: item))
                    .help(Text("\(item.rawValue) (⌘\(String(shortcut(for: item).key.character)))"))
                }
            }

            Spacer(minLength: 4)

            // Quick theme swatch picker
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(activeTheme.name)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if activeTheme.isGlass {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9))
                            .foregroundStyle(activeTheme.accent)
                    }
                }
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
                                .frame(width: 17, height: 17)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(selected ? 0.95 : 0.28), lineWidth: selected ? 2 : 0.75)
                                )
                                .scaleEffect(selected ? 1.15 : 1.0)
                                .shadow(color: selected ? theme.accent.opacity(0.55) : .clear, radius: 4)
                        }
                        .buttonStyle(.plain)
                        .help(theme.name)
                    }
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(activeTheme.isGlass ? 0.07 : 0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 0.75)
                    )
            )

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
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                    }
                    Text(store.isLaunching ? "Launching…" : "Play")
                        .font(.system(size: 13.5, weight: .bold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(SunsetButtonStyle())
            .disabled(store.isLaunching || store.gameExePath.isEmpty)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Launch Game (⌘Return)")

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
        .padding(12)
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .adaptiveGlassPanel(isGlass: activeTheme.isGlass, cornerRadius: 20)
    }

    private var mainCanvas: some View {
        Group {
            switch selection {
            case .mods:
                ModsPageView(store: store, sixmMonitor: sixmMonitor)
            case .online:
                OnlineView(store: store)
            case .duo:
                JasonLuciaView(store: store)
            case .keybinds:
                KeybindsView(store: store)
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
    @AppStorage("modFilter") private var show = "all"
    @FocusState private var searchFocused: Bool

    private var filteredMods: [InstalledMod] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = store.installedMods.filter { show == "all" || $0.enabled == (show == "on") }
        guard !q.isEmpty else { return shown }
        return shown.filter {
            $0.fileName.localizedCaseInsensitiveContains(q) || $0.tag.localizedCaseInsensitiveContains(q)
        }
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
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Installed Mods")
                        .font(.title2.weight(.bold))
                    Text("\(store.installedMods.filter(\.enabled).count) enabled of \(store.installedMods.count) total")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if store.hasOverrideFolder {
                    Text("override/ active")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.green.opacity(0.16)))
                        .foregroundStyle(.green)
                }
                Spacer()
                Button {
                    store.openModsFolder()
                } label: {
                    Label("Open Mods Folder", systemImage: "folder")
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

            if store.installedMods.isEmpty || store.isAnalyzing {
            // Compact dropzone
            HStack(spacing: 12) {
                if store.isAnalyzing {
                    ProgressView().controlSize(.small)
                    Text("Analyzing mod package…")
                        .font(.subheadline.weight(.medium))
                } else {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 20))
                        .foregroundStyle(isDropTargeted ? Theme.accent : Color.secondary)
                        .symbolEffect(.bounce, value: isDropTargeted)
                        .scaleEffect(isDropTargeted && !reduceMotion ? 1.25 : 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Drop a .zip, .dll, or .asi mod here")
                            .font(.subheadline.weight(.medium))
                        Text("Scanned for x64 compatibility, host bridges, and safety before installing.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isDropTargeted ? Theme.accent.opacity(0.12) : Theme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isDropTargeted ? Theme.accent : Color.secondary.opacity(0.3),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                    )
            )
            .scaleEffect(isDropTargeted && !reduceMotion ? 1.012 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.65), value: isDropTargeted)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { store.acceptDrop($0) }
            }

            // Conflict warning: ViceHook (single-player) vs SixM (multiplayer)
            if store.hasSinglePlayerMultiplayerConflict {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Single-Player / Multiplayer conflict")
                            .font(.subheadline.weight(.semibold))
                        Text("ViceHook (VINCO) and SixM are both enabled. Running both together can cause a black screen after loading.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Use VINCO Only") {
                        store.undoable("switching to VINCO") { store.switchToSinglePlayerVINCO() }
                    }
                    .controlSize(.small)
                    Button("Use SixM Only") {
                        store.undoable("switching to SixM") { store.switchToMultiplayerSixM() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
            }

            // Cross-mod conflict warnings (duplicates, overlapping HUDs, etc.)
            let conflicts = store.detectedConflicts
            if !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("\(conflicts.count) mod conflict\(conflicts.count == 1 ? "" : "s") detected")
                            .font(.subheadline.weight(.semibold))
                    }
                    ForEach(conflicts, id: \.self) { warning in
                        Text("• \(warning)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.32), lineWidth: 1))
            }

            // Search & bulk toggles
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
                Picker("Show", selection: $show) {
                    Text("All").tag("all")
                    Text("On").tag("on")
                    Text("Off").tag("off")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                Button("Enable All") { store.undoable("Enable All") { store.setAllModsEnabled(true) } }
                    .controlSize(.small)
                    .disabled(store.installedMods.isEmpty)
                Button("Disable All") { store.undoable("Disable All") { store.setAllModsEnabled(false) } }
                    .controlSize(.small)
                    .disabled(store.installedMods.isEmpty)
            }

            // List
            if filteredMods.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(store.installedMods.isEmpty ? "No mods installed yet" : "No mods match your filter")
                        .foregroundStyle(.secondary)
                    if store.installedMods.isEmpty {
                        Text("Drop a mod file above to get started.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(groups) { group in
                            VStack(spacing: 0) {
                                ModGroupRow(store: store, group: group)
                                    .modifier(HoverRow())
                                Divider().padding(.leading, 56)
                            }
                                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: store.installedMods)
                }
                .background(Theme.cardFill)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            }

            HStack(alignment: .firstTextBaseline) {
                Text("In game, press \(keyName(store.keybinds.modsHudKey)) to see your loaded mods.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                VirusTotalNote()
            }
        }
        .padding(24)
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
    @State private var expanded = false
    @State private var pendingRemoval: InstalledMod?
    @AppStorage("confirmRemove") private var confirmRemove = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if group.mods.count == 1 {
                row(group.mods[0], title: name(group.mods[0]), detail: group.mods[0].tag, showKeys: true)
            } else {
                header
                if expanded {
                    ForEach(group.mods) { mod in
                        Divider()
                        row(mod, title: group.mods.filter({ name($0) == name(mod) }).count > 1 ? name(mod) + " (" + mod.url.pathExtension.uppercased() + ")" : name(mod), detail: mod.tag, showKeys: group.fromZip)
                            .padding(.leading, 28)
                    }
                    .transition(.opacity)
                }
            }
        }
        .confirmationDialog("Remove this mod file?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval) { mod in
            Button("Remove \(mod.fileName)", role: .destructive) { store.removeMod(mod) }
        } message: { _ in
            Text("The file moves to the Trash. You can undo this from the status bar.")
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
                Text(group.title).font(.body.weight(.medium))
                Text("\(group.mods.filter(\.enabled).count) of \(group.mods.count) files on")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !group.fromZip { ModKeyLine(store: store, mod: first) }
            }
            Spacer()
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded.toggle() }
            } label: {
                Image(systemName: "chevron.down")
                    .rotationEffect(.degrees(expanded ? 180 : 0))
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
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func row(_ mod: InstalledMod, title: String, detail: String, showKeys: Bool) -> some View {
        HStack(spacing: 12) {
            ModIcon(mod: mod)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(mod.enabled ? .primary : .secondary)
                Text(detail + ", " + ByteCountFormatter.string(fromByteCount: mod.size, countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if showKeys { ModKeyLine(store: store, mod: mod) }
            }
            Spacer()
            Button(role: .destructive) {
                if confirmRemove { pendingRemoval = mod } else { store.removeMod(mod) }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Remove \(title)")
            Toggle("", isOn: Binding(get: { mod.enabled }, set: { _ in store.toggleMod(mod) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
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

private struct SettingsView: View {
    @ObservedObject var store: ModStore
    @Binding var showSetupWizard: Bool
    @ObservedObject private var themeManager = ThemeManager.shared
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("noAnimations") private var noAnimations = false
    @AppStorage("lowMemory") private var lowMemory = false
    @AppStorage("onLaunch") private var onLaunch = "stay"
    @AppStorage("autoLaunch") private var autoLaunch = false
    @AppStorage("confirmRemove") private var confirmRemove = true
    @AppStorage("experimentalMetalOverlay") private var experimentalMetalOverlay = false
    @State private var showLogs = false

    var body: some View {
        Form {
            Section("Theme & Layout") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10)], spacing: 10) {
                    ForEach(AppTheme.allCases) { theme in
                        let selected = themeManager.current == theme
                        Button {
                            withAnimation(noAnimations ? nil : .easeInOut(duration: 0.24)) {
                                themeManager.current = theme
                            }
                        } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: theme.swatchColors,
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 30, height: 30)
                                    if theme.isGlass {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(theme.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(theme.subtitle)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(theme.accent)
                                        .font(.system(size: 14))
                                }
                            }
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(selected ? theme.accent.opacity(0.14) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(selected ? theme.accent.opacity(0.75) : Theme.border, lineWidth: selected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)

                Picker("Tab rail position", selection: Binding(
                    get: { themeManager.railSide },
                    set: { side in
                        withAnimation(noAnimations ? nil : Theme.navSpring) {
                            themeManager.railSide = side
                        }
                    }
                )) {
                    Text("Left").tag("left")
                    Text("Right").tag("right")
                }
                .pickerStyle(.segmented)

                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Toggle("Disable animations", isOn: $noAnimations)
            }
            Section("Performance") {
                Picker("When the game starts", selection: $onLaunch) {
                    Text("Keep the loader open").tag("stay")
                    Text("Hide the loader").tag("hide")
                    Text("Quit the loader").tag("quit")
                }
                if onLaunch == "quit" {
                    Text("Hides while you play, then quits once the game closes normally.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Behaviour") {
                Toggle("Launch the game when the loader opens", isOn: $autoLaunch)
                Toggle("Ask before removing a mod", isOn: $confirmRemove)
            }
            Section("Experimental") {
                Toggle("Metal Overlay Bridge (Win32 layered windows → Metal)", isOn: $experimentalMetalOverlay)
                Text("Routes ViceHook, Kerosene, and ViceDash software overlays directly onto the native Metal layer so they work smoothly in fullscreen without stealing focus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Updates") {
                Text(store.updateStatus).foregroundStyle(.secondary)
                Button("Check for updates") { store.checkForUpdates() }
                if store.updateVersion != nil {
                    Button("Download update") { store.downloadUpdate() }
                }
            }
            Section("Tools") {
                Button("Choose WinMac folder…") { store.chooseWinMacFolder() }
                Button("Run setup wizard") { showSetupWizard = true }
                Button("Open mods folder") { store.openModsFolder() }
                    .disabled(store.modsDir == nil)
                Button("Choose launch script…") { store.chooseLauncherScript() }
                Text(store.launcherURL?.path ?? "repro-native.sh not found")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Show mod status (⌃⌥M)") { ModHUD.shared.toggle() }
                Button("Copy diagnostics report") { store.copyDiagnostics() }
                Button("Show last launch log") {
                    if let root = store.launchRoot {
                        NSWorkspace.shared.open(root.appendingPathComponent("bench-logs/mod-loader-last.log"))
                    }
                }
                .disabled(store.launchRoot == nil)
            }
            Section("Logs") {
                Button("View launch logs…") { showLogs = true }
                Button("Show last launch log in Finder") {
                    if let root = store.launchRoot {
                        let logURL = root.appendingPathComponent("bench-logs/mod-loader-last.log")
                        NSWorkspace.shared.activateFileViewerSelecting([logURL])
                    }
                }
                .disabled(store.launchRoot == nil)
                Button("Copy diagnostics report") { store.copyDiagnostics() }
            }
            Section("About") {
                LabeledContent("Leonida Mod Loader", value: store.appVersion)
                Text("Supports WinMac only. Licensed under GPL-3.0-or-later.")
                Link("WinMac on GitHub", destination: URL(string: "https://github.com/sahib453/WinMac")!)
                Text("Shortcuts: ⌘O add a mod, ⌘R refresh, ⌘Return launch, ⌘F search mods, ⌘1–7 switch pages, ⌥⌘Z undo.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(themeManager.current.isGlass ? .hidden : .automatic)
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
    let onInstall: () -> Void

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
                Button(report.verdict == .incompatible ? "Add Anyway" : "Add to Mods", action: onInstall)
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

private struct HoverRow: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(Color.primary.opacity(hovering ? 0.045 : 0))
            .onHover { hovering = $0 }
    }
}

/// Compact geometric brand emblem with subtle active glow when the game is running.
private struct SunsetMark: View {
    let live: Bool
    @ObservedObject private var themeManager = ThemeManager.shared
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
