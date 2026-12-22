import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SidebarSection: String, CaseIterable, Identifiable {
    case mods = "Mods"
    case supported = "Supported"
    case sixmUI = "SixM UI"
    case logs = "Logs"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .mods: return "puzzlepiece.extension"
        case .supported: return "checkmark.seal"
        case .sixmUI: return "macwindow"
        case .logs: return "doc.text.magnifyingglass"
        case .settings: return "gearshape"
        }
    }
}

@main
struct LeonidaModLoaderApp: App {
    @StateObject private var store = ModStore()
    @StateObject private var sixmMonitor = SixMUIMonitor()

    var body: some Scene {
        WindowGroup("Leonida Mod Loader") {
            RootView(store: store, sixmMonitor: sixmMonitor)
                .frame(minWidth: 900, minHeight: 620)
                .onAppear {
                    if !UserDefaults.standard.bool(forKey: "lowMemory") {
                        sixmMonitor.start(modsDir: store.modsDir)
                    }
                }
                .onChange(of: store.gameDirPath) { _, _ in
                    sixmMonitor.updateModsDir(store.modsDir)
                }
        }
        .windowResizability(.contentMinSize)

        Window("SixM Live UI", id: "sixm-ui") {
            VStack(spacing: 0) {
                SixMWarning()
                SixMUIView(monitor: sixmMonitor)
            }
            .frame(minWidth: 740, minHeight: 500)
        }
        .windowResizability(.contentMinSize)
    }
}

struct RootView: View {
    @ObservedObject var store: ModStore
    @ObservedObject var sixmMonitor: SixMUIMonitor
    @Environment(\.openWindow) private var openWindow
    @State private var selection: SidebarSection = .mods
    @AppStorage("appearance") private var appearance: String = "dark"
    @State private var showSetupWizard: Bool = !UserDefaults.standard.bool(forKey: "hasCompletedSetup")

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 205, ideal: 220, max: 250)
        } detail: {
            VStack(spacing: 0) {
                Group {
                    switch selection {
                    case .mods:
                        ModsPageView(store: store, sixmMonitor: sixmMonitor)
                    case .supported:
                        SupportedModsView(store: store)
                    case .sixmUI:
                        VStack(spacing: 0) {
                            SixMWarning()
                            SixMUIView(monitor: sixmMonitor, onPopOut: {
                                openWindow(id: "sixm-ui")
                            })
                        }
                    case .logs:
                        LogsPageView(monitor: sixmMonitor)
                    case .settings:
                        SettingsView(store: store, showSetupWizard: $showSetupWizard)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(selection)
                .transition(.opacity)
                .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.18), value: selection)

                statusBar
            }
        }
        .transaction { t in
            if noAnimations { t.animation = nil; t.disablesAnimations = true }
        }
        .symbolEffectsRemoved(noAnimations)
        .onChange(of: lowMemory) { _, low in
            if low {
                sixmMonitor.stop()
                sixmMonitor.panelImage = nil
                sixmMonitor.logLines = []
                sixmMonitor.isFresh = false
            } else {
                sixmMonitor.start(modsDir: store.modsDir)
            }
        }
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
        }
    }

    @AppStorage("noAnimations") private var noAnimations = false
    @AppStorage("lowMemory") private var lowMemory = false
    @AppStorage("onLaunch") private var onLaunch = "stay"
    @AppStorage("autoLaunch") private var autoLaunch = false
    private static var didAutoLaunch = false

    private func launch() {
        store.launchGameWithMods()
        // isLaunching stays true only while the game process is running.
        guard store.isLaunching else { return }
        if onLaunch == "hide" { NSApp.hide(nil) }
        if onLaunch == "quit" {
            Task {
                try? await Task.sleep(for: .seconds(15))
                // Stay open if the launch failed early, so the error can be read.
                if store.isLaunching { NSApp.terminate(nil) }
            }
        }
    }

    @Namespace private var navHighlight

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Brand header
            HStack(spacing: 10) {
                SunsetMark(live: sixmMonitor.isFresh)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Leonida Mod Loader")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("Supports WinMac only")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(sixmMonitor.isFresh ? Color.green : Color.secondary.opacity(0.5))
                            .frame(width: 7, height: 7)
                        Text(sixmMonitor.isFresh ? "Game Live" : "Offline")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(sixmMonitor.isFresh ? .green : .secondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)

            // Navigation items
            VStack(spacing: 4) {
                ForEach(SidebarSection.allCases) { item in
                    Button {
                        selection = item
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon)
                                .frame(width: 18)
                            Text(item.rawValue)
                                .font(.body.weight(selection == item ? .semibold : .regular))
                            Spacer()
                            sidebarBadge(for: item)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background {
                            if selection == item {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.accentColor.opacity(0.16))
                                    .matchedGeometryEffect(id: "nav", in: navHighlight)
                            }
                        }
                        .foregroundStyle(selection == item ? Color.accentColor : Color.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .snappy(duration: 0.22), value: selection)

            Spacer()

            Divider()
                .padding(.horizontal, 10)

            // Game target & Launch
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Game Folder")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(store.gameDirPath.isEmpty ? "Not selected" : URL(fileURLWithPath: store.gameDirPath).lastPathComponent)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(store.gameDirPath)
                }

                HStack(spacing: 6) {
                    Button("Choose…") {
                        store.chooseGameFolderOrExe()
                    }
                    .controlSize(.small)
                    Button {
                        showSetupWizard = true
                    } label: {
                        Image(systemName: "wand.and.stars")
                    }
                    .controlSize(.small)
                    .help("Re-run first-time Setup Wizard")
                    Button {
                        store.openModsFolder()
                    } label: {
                        Image(systemName: "folder")
                    }
                    .controlSize(.small)
                    .disabled(store.modsDir == nil)
                    .help("Open mods folder")
                }

                Button {
                    launch()
                } label: {
                    HStack {
                        if store.isLaunching {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(store.isLaunching ? "Launching…" : "Launch Game")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SunsetButtonStyle())
                .disabled(store.isLaunching || store.gameExePath.isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Launch Game (⌘Return)")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func sidebarBadge(for item: SidebarSection) -> some View {
        switch item {
        case .mods:
            if !store.installedMods.isEmpty {
                Text("\(store.installedMods.count)")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.18)))
            }
        case .sixmUI:
            Text("Unstable")
                .font(.caption2)
                .foregroundStyle(.orange)
            if sixmMonitor.isFresh && (sixmMonitor.status?.visible == true) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
            }
        default:
            EmptyView()
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            Text(activeStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            if sixmMonitor.isFresh, let host = sixmMonitor.serverHost {
                Text(host)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .top) { Divider() }
    }

    private var activeStatusText: String {
        switch selection {
        case .sixmUI, .logs:
            return sixmMonitor.lastActionMessage.isEmpty ? store.statusMessage : sixmMonitor.lastActionMessage
        case .mods, .supported, .settings:
            return store.statusMessage
        }
    }
}

struct ModsPageView: View {
    @ObservedObject var store: ModStore
    @ObservedObject var sixmMonitor: SixMUIMonitor
    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText = ""
    @State private var show = "all"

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
                        .font(.title.weight(.bold))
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

            // Compact dropzone
            HStack(spacing: 12) {
                if store.isAnalyzing {
                    ProgressView().controlSize(.small)
                    Text("Analyzing mod package…")
                        .font(.subheadline.weight(.medium))
                } else {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 20))
                        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                        .symbolEffect(.bounce, value: isDropTargeted)
                        .scaleEffect(isDropTargeted && !reduceMotion ? 1.25 : 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Drop a .zip, .dll, or .asi mod here")
                            .font(.subheadline.weight(.medium))
                        Text("Scanned for x64 compatibility, host bridges, and safety before installing.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        VirusTotalNote()
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                    )
            )
            .scaleEffect(isDropTargeted && !reduceMotion ? 1.012 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.65), value: isDropTargeted)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                guard let provider = providers.first else { return false }
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in
                        store.inspect(url: url)
                    }
                }
                return true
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
                        store.switchToSinglePlayerVINCO()
                    }
                    .controlSize(.small)
                    Button("Use SixM Only") {
                        store.switchToMultiplayerSixM()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
            }

            Text("In game, press \(keyName(store.keybinds.modsHudKey)) to see your loaded mods.")
                .font(.callout)
                .foregroundStyle(.secondary)

            // Search & bulk toggles
            HStack(spacing: 8) {
                TextField("Filter mods…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                Picker("Show", selection: $show) {
                    Text("All").tag("all")
                    Text("On").tag("on")
                    Text("Off").tag("off")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                Button("Enable All") { store.setAllModsEnabled(true) }
                    .controlSize(.small)
                    .disabled(store.installedMods.isEmpty)
                Button("Disable All") { store.setAllModsEnabled(false) }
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
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(groups) { group in
                            ModGroupRow(store: store, group: group)
                                .modifier(HoverRow())
                                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: store.installedMods)
                }
            }
        }
        .padding(16)
    }

    private func openModPicker() {
        let panel = NSOpenPanel()
        panel.title = "Select a mod ZIP, DLL, or ASI"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let asi = UTType(filenameExtension: "asi"), let dll = UTType(filenameExtension: "dll") {
            panel.allowedContentTypes = [.zip, dll, asi]
        } else {
            panel.allowedContentTypes = [.zip]
        }
        if panel.runModal() == .OK, let url = panel.url {
            store.inspect(url: url)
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
            Text("The file is deleted from your mods folder.")
        }
    }

    private func name(_ mod: InstalledMod) -> String {
        (mod.fileName as NSString).deletingPathExtension
    }

    private var header: some View {
        let first = group.mods[0]
        return HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { group.mods.allSatisfy(\.enabled) },
                set: { on in
                    for mod in group.mods where mod.enabled != on { store.toggleMod(mod) }
                }))
                .toggleStyle(.switch)
                .labelsHidden()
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
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func row(_ mod: InstalledMod, title: String, detail: String, showKeys: Bool) -> some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { mod.enabled }, set: { _ in store.toggleMod(mod) }))
                .toggleStyle(.switch)
                .labelsHidden()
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
            .help("Remove \(title)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([mod.url])
            }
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
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("noAnimations") private var noAnimations = false
    @AppStorage("lowMemory") private var lowMemory = false
    @AppStorage("onLaunch") private var onLaunch = "stay"
    @AppStorage("autoLaunch") private var autoLaunch = false
    @AppStorage("confirmRemove") private var confirmRemove = true

    var body: some View {
        Form {
            Section("Look") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Toggle("Disable animations", isOn: $noAnimations)
            }
            Section("Performance") {
                Toggle(isOn: $lowMemory) {
                    Text("Low resource mode")
                    Text("Stops live SixM updates. The SixM UI, logs and Game Live light pause.")
                }
                Picker("When the game starts", selection: $onLaunch) {
                    Text("Keep the loader open").tag("stay")
                    Text("Hide the loader").tag("hide")
                    Text("Quit the loader").tag("quit")
                }
                if onLaunch == "quit" {
                    Text("Quits after 15 seconds if the game is still running.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Behaviour") {
                Toggle("Launch the game when the loader opens", isOn: $autoLaunch)
                Toggle("Ask before removing a mod", isOn: $confirmRemove)
            }
            Section("Tools") {
                Button("Run setup wizard") { showSetupWizard = true }
                Button("Open mods folder") { store.openModsFolder() }
                    .disabled(store.modsDir == nil)
                Button("Show last launch log") {
                    if let root = store.repoRoot {
                        NSWorkspace.shared.open(root.appendingPathComponent("bench-logs/mod-loader-last.log"))
                    }
                }
                .disabled(store.repoRoot == nil)
            }
            Section("About") {
                LabeledContent("Leonida Mod Loader", value: "1.0.0")
                Text("Supports WinMac only. Licensed under GPL-3.0-or-later.")
                Link("WinMac on GitHub", destination: URL(string: "https://github.com/sahib453/WinMac")!)
                Text("Shortcuts: ⌘O add a mod, ⌘R refresh, ⌘Return launch.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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

    private var color: Color {
        let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .green]
        let sum = mod.id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14))
            .foregroundStyle(color)
            .symbolEffect(.bounce, value: mod.enabled)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(color.opacity(0.14)))
            .opacity(mod.enabled ? 1 : 0.45)
            .accessibilityHidden(true)
    }
}

struct LogsPageView: View {
    @ObservedObject var monitor: SixMUIMonitor
    @State private var filterText = ""

    private var filteredLines: [String] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return monitor.logLines }
        return monitor.logLines.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SixM Host Log")
                        .font(.title2.weight(.semibold))
                    Text("Showing latest \(filteredLines.count) line(s) (tailed efficiently).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                TextField("Filter logs…", text: $filterText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 190)
                Button("Copy") { monitor.copyLogs() }
                    .controlSize(.small)
                Button("Open File") { monitor.openLogFile() }
                    .controlSize(.small)
                Button {
                    monitor.refreshAll()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .controlSize(.small)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(filteredLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(colorForLogLine(line))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        }
        .padding(16)
    }

    private func colorForLogLine(_ line: String) -> Color {
        if line.contains(" ERROR ") { return .red }
        if line.contains(" WARN ") { return .orange }
        return .secondary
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
                    .tint(report.verdict == .incompatible ? .red : .accentColor)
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
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hovering ? Color.orange.opacity(0.55) : Color.primary.opacity(0.07), lineWidth: 1))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

private let sunset = LinearGradient(
    colors: [Color(red: 0.91, green: 0.43, blue: 0.24), Color(red: 0.82, green: 0.22, blue: 0.47)],
    startPoint: .topLeading, endPoint: .bottomTrailing)

/// The banner's striped sun. It rises a little while the game is live.
private struct SunsetMark: View {
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(sunset)
                .frame(width: 26, height: 26)
                .offset(y: live ? -1 : 3)
            VStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Rectangle().fill(Color(red: 0.08, green: 0.07, blue: 0.15)).frame(height: 1.5)
                }
            }
            .offset(y: 9)
        }
        .frame(width: 34, height: 34)
        .background(Color(red: 0.08, green: 0.07, blue: 0.15))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.7), value: live)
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
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(.white)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 9).fill(sunset))
                .brightness(hovering && enabled ? 0.06 : 0)
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : (hovering && enabled ? 1.02 : 1)))
                .opacity(enabled ? 1 : 0.45)
                .onHover { hovering = $0 }
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: hovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}
