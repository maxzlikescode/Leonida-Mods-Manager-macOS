import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Mod profiles, backups and the after-game report. Never edits mod files or scripts.
@MainActor
extension ModStore {
    /// Profiles belong to one mods folder, so another game's setup can't be applied by mistake.
    var profiles: [String: [String]] {
        guard let key = modsDir?.standardizedFileURL.path else { return [:] }
        return profilesByFolder[key] ?? [:]
    }

    private var profilesByFolder: [String: [String: [String]]] {
        UserDefaults.standard.dictionary(forKey: "modProfilesByFolder") as? [String: [String: [String]]] ?? [:]
    }

    private func storeProfiles(_ profiles: [String: [String]]) {
        guard let key = modsDir?.standardizedFileURL.path else { return }
        var all = profilesByFolder
        all[key] = profiles
        UserDefaults.standard.set(all, forKey: "modProfilesByFolder")
    }

    /// Profiles saved by older versions go to the first game folder found.
    func adoptOldProfiles() {
        guard let dir = modsDir, FileManager.default.fileExists(atPath: dir.path),
              let old = UserDefaults.standard.dictionary(forKey: "modProfiles") as? [String: [String]] else { return }
        storeProfiles(old.merging(profiles) { _, current in current })
        UserDefaults.standard.removeObject(forKey: "modProfiles")
    }

    func saveProfile() {
        guard modsDir != nil else {
            statusMessage = "Choose your game first."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Save current mod setup"
        alert.informativeText = "Saving under an existing name replaces it."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "e.g. Story mode"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        let answer = alert.runModal()
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard answer == .alertFirstButtonReturn, !name.isEmpty else { return }
        var all = profiles
        all[name] = installedMods.filter(\.enabled).map(\.id)
        storeProfiles(all)
        statusMessage = "Saved profile “\(name)”."
    }

    /// Turns on exactly the mods in the profile. 
    func applyProfile(_ name: String) {
        let wanted = Set(profiles[name] ?? [])
        undoable("applying “\(name)”") {
            for mod in installedMods where mod.enabled != wanted.contains(mod.id) { toggleMod(mod) }
        }
        let absent = wanted.subtracting(installedMods.map(\.id))
        statusMessage = "Applied “\(name)”."
        if !absent.isEmpty { statusMessage += " Not installed: \(absent.sorted().joined(separator: ", "))" }
    }

    func deleteProfile(_ name: String) {
        var all = profiles
        all[name] = nil
        storeProfiles(all)
        statusMessage = "Deleted profile “\(name)”."
    }

    func backupMods() {
        guard let dir = modsDir, FileManager.default.fileExists(atPath: dir.path) else {
            statusMessage = "No mods folder to back up."
            return
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        let zip = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mods-backup-\(stamp.string(from: Date())).zip")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--keepParent", dir.path, zip.path]
        proc.terminationHandler = { [weak self] p in
            let ok = p.terminationStatus == 0
            Task { @MainActor in
                self?.statusMessage = ok ? "Backup saved to Downloads." : "Backup failed."
                if ok { NSWorkspace.shared.activateFileViewerSelecting([zip]) }
            }
        }
        statusMessage = "Backing up mods…"
        do { try proc.run() } catch { statusMessage = "Backup failed: \(error.localizedDescription)" }
    }

    var launchLogURL: URL? {
        launchRoot?.appendingPathComponent("bench-logs/mod-loader-last.log")
    }

    /// Enabled mods the log explicitly says Windows could not load.
    private func modsWithLoadErrors() -> [InstalledMod] {
        guard let url = launchLogURL, let data = try? Data(contentsOf: url) else { return [] }
        let errors = cleanLog(data).lowercased().split(separator: "\n")
            .filter { $0.contains("mods: loadlibraryw failed") }
        return installedMods.filter { mod in
            mod.enabled && errors.contains { line in
                line.contains("\\\(mod.id) ") || line.contains("/\(mod.id) ")
            }
        }
    }

    /// After the game closes: switches off mods with load errors and names any that never loaded.
    func reportFailedMods() {
        refresh()
        let auto = UserDefaults.standard.object(forKey: "autoDisableFailed") as? Bool ?? true
        let broken = auto && finder == nil ? modsWithLoadErrors() : []
        for mod in broken { toggleMod(mod) }
        let unseen = modStatusText().split(separator: "\n").filter { $0.contains("❌") }
        guard !broken.isEmpty || !unseen.isEmpty else { return }

        var text: [String] = []
        if !broken.isEmpty {
            text.append("Turned off because they failed to load:\n" + broken.map(\.fileName).joined(separator: "\n"))
        }
        if !unseen.isEmpty {
            text.append("Not seen loading (left on):\n" + unseen.joined(separator: "\n"))
        }
        let alert = NSAlert()
        NSApp.unhide(nil)
        NSApp.activate()
        alert.messageText = "Some mods didn’t load"
        alert.informativeText = text.joined(separator: "\n\n")
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Copy Bug Report")
        if !broken.isEmpty { alert.addButton(withTitle: "Turn Back On") }
        let answer = alert.runModal()
        if answer == .alertSecondButtonReturn { copyDiagnostics() }
        if answer == .alertThirdButtonReturn {
            let ids = Set(broken.map(\.id))
            for mod in installedMods where ids.contains(mod.id) && !mod.enabled { toggleMod(mod) }
        }
    }
}

/// Removes terminal colour codes.
func cleanLog(_ data: Data) -> String {
    String(decoding: data, as: UTF8.self)
        .replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
}

struct LogsPageView: View {
    @ObservedObject var store: ModStore
    @AppStorage("autoDisableFailed") private var autoDisable = true
    @State private var lines: [String] = []
    @State private var query = ""
    @State private var errorsOnly = false
    @State private var previousRun = false

    private var logURL: URL? {
        previousRun
            ? store.launchLogURL?.deletingLastPathComponent().appendingPathComponent("mod-loader-previous.log")
            : store.launchLogURL
    }

    private var shown: [String] {
        lines.filter { line in
            (query.isEmpty || line.localizedCaseInsensitiveContains(query))
                && (!errorsOnly || isError(line))
        }
    }

    private func isError(_ line: String) -> Bool {
        let l = line.lowercased()
        return l.contains("error") || l.contains("fail") || l.contains("err:")
    }

    /// Only the end of the file, so huge logs stay fast.
    private func reload() {
        guard let url = logURL, let file = try? FileHandle(forReadingFrom: url) else {
            lines = []
            return
        }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
        let data = (try? file.readToEnd()) ?? Data()
        lines = cleanLog(data).split(separator: "\n").suffix(2000).map(String.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Logs").font(.title2.weight(.bold))
                Spacer()
                Button("Refresh") { reload() }
                Button("Copy Shown") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shown.joined(separator: "\n"), forType: .string)
                }
                Button("Open File") {
                    if let url = logURL { NSWorkspace.shared.open(url) }
                }
                .disabled(lines.isEmpty)
            }
            HStack(spacing: 16) {
                Picker("Run", selection: $previousRun) {
                    Text("Last run").tag(false)
                    Text("Run before").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                TextField("Search log", text: $query).textFieldStyle(.roundedBorder)
                Toggle("Errors only", isOn: $errorsOnly)
            }
            Toggle("Turn off mods that fail to load (after the game closes)", isOn: $autoDisable)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if shown.isEmpty {
                        Text(lines.isEmpty ? (previousRun ? "No earlier log yet." : "No log yet. Launch the game first.") : "Nothing matches.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(isError(line) ? Color.red : Color.primary)
                            .textSelection(.enabled)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .textBackgroundColor)))
        }
        .padding(24)
        .onAppear { reload() }
        .onChange(of: store.isLaunching) { reload() }
        .onChange(of: previousRun) { reload() }
    }
}

// MARK: - Crash finder, restore and auto backup

@MainActor
extension ModStore {
    /// original = setup to restore, suspects = still possible, testing = on for this launch.
    var finder: [String: [String]]? {
        UserDefaults.standard.dictionary(forKey: "crashFinder") as? [String: [String]]
    }

    private func turnOn(only ids: Set<String>) {
        for mod in installedMods where mod.enabled != ids.contains(mod.id) { toggleMod(mod) }
    }

    /// Mods other mods depend on stay on throughout.
    private var hostIDs: Set<String> {
        Set(installedMods.filter { $0.tag == "Host Bridge" || $0.tag == "ASI Host" }.map(\.id))
    }

    private func test(suspects: [String], original: [String]) {
        let half = Array(suspects.prefix((suspects.count + 1) / 2))
        UserDefaults.standard.set(["original": original, "suspects": suspects, "testing": half], forKey: "crashFinder")
        turnOn(only: Set(half).union(hostIDs.intersection(original)))
        statusMessage = "Crash finder: \(suspects.count) suspects. Launch the game, then answer in Profiles & Backup."
    }

    func startFinder() {
        let original = installedMods.filter(\.enabled).map(\.id)
        let suspects = original.filter { !hostIDs.contains($0) }
        guard suspects.count > 1 else {
            statusMessage = "Turn on at least two non-host mods first."
            return
        }
        test(suspects: suspects, original: original)
    }

    func answerFinder(crashed: Bool) {
        guard let state = finder, let suspects = state["suspects"],
              let testing = state["testing"], let original = state["original"] else { return }
        let left = crashed ? testing : suspects.filter { !testing.contains($0) }
        guard left.count == 1, let culprit = left.first else {
            test(suspects: left, original: original)
            return
        }
        UserDefaults.standard.removeObject(forKey: "crashFinder")
        turnOn(only: Set(original).subtracting([culprit]))
        let alert = NSAlert()
        alert.messageText = "Likely culprit: \(culprit)"
        alert.informativeText = "It’s now off and your other mods are back on. Launch again to confirm."
        alert.runModal()
        statusMessage = "Crash finder turned off \(culprit)."
    }

    func cancelFinder() {
        if let original = finder?["original"] { turnOn(only: Set(original)) }
        UserDefaults.standard.removeObject(forKey: "crashFinder")
        statusMessage = "Crash finder cancelled. Your setup is restored."
    }

    /// Replaces the mods folder with a backup, keeping the current one beside it.
    func restoreBackup() {
        guard let dir = modsDir else { return }
        guard !gameRunning, !isLaunching else { statusMessage = "Close the game before restoring mods."; return }
        let panel = NSOpenPanel()
        panel.title = "Choose a mods backup (.zip)"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let zip = panel.url else { return }
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("mod-restore-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        do {
            guard try ditto(["-x", "-k", zip.path, temp.path]),
                  fm.fileExists(atPath: temp.appendingPathComponent("mods").path) else {
                statusMessage = "That zip isn’t a mods backup."
                return
            }
            let old = dir.deletingLastPathComponent()
                .appendingPathComponent("mods-before-restore-\(Int(Date().timeIntervalSince1970))")
            // Check the process list now; the 5 second watcher may be behind.
            guard !isLaunching, !ModStore.processExists(URL(fileURLWithPath: gameExePath).lastPathComponent.lowercased()) else {
                statusMessage = "Close the game before restoring mods."
                return
            }
            if fm.fileExists(atPath: dir.path) { try fm.moveItem(at: dir, to: old) }
            do {
                try fm.moveItem(at: temp.appendingPathComponent("mods"), to: dir)
            } catch {
                try? fm.moveItem(at: old, to: dir)
                throw error
            }
            refresh()
            statusMessage = "Restored. Your previous mods are in \(old.lastPathComponent)."
        } catch {
            statusMessage = "Restore failed: \(error.localizedDescription)"
        }
    }

    private func ditto(_ arguments: [String]) throws -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = arguments
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus == 0
    }

    /// Before launch, if switched on. Keeps the newest five. The window stays usable meanwhile.
    func autoBackup() async {
        let fm = FileManager.default
        guard UserDefaults.standard.bool(forKey: "autoBackup"), let dir = modsDir,
              fm.fileExists(atPath: dir.path) else { return }
        let folder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Leonida Mod Loader/Backups")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("auto-\(Int(Date().timeIntervalSince1970)).zip")
        statusMessage = "Backing up mods before launch…"
        guard await Self.zipFolder(dir, to: zip) else {
            try? fm.removeItem(at: zip)
            return
        }
        let all = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("auto-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for extra in all.dropFirst(5) { try? fm.removeItem(at: extra) }
    }

    private nonisolated static func zipFolder(_ folder: URL, to zip: URL) async -> Bool {
        await withCheckedContinuation { done in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            proc.arguments = ["-c", "-k", "--keepParent", folder.path, zip.path]
            proc.terminationHandler = { done.resume(returning: $0.terminationStatus == 0) }
            do { try proc.run() } catch { done.resume(returning: false) }
        }
    }

    func openAutoBackups() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Leonida Mod Loader/Backups")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

struct FinderMenu: View {
    @ObservedObject var store: ModStore
    @AppStorage("autoBackup") private var auto = false

    var body: some View {
        if store.finder == nil {
            Button("Find the Mod That’s Crashing…") { store.startFinder() }
        } else {
            Button("Crash Finder: It Crashed") { store.answerFinder(crashed: true) }
            Button("Crash Finder: It Worked") { store.answerFinder(crashed: false) }
            Button("Cancel Crash Finder") { store.cancelFinder() }
        }
        Divider()
        Button("Restore From Backup…") { store.restoreBackup() }
        Toggle("Back Up Before Each Launch", isOn: $auto)
        Button("Open Automatic Backups") { store.openAutoBackups() }
    }
}

// MARK: - Shortcuts, menu bar and play session

@MainActor
extension ModStore {
    /// Launch Game, following the "When the game starts" setting.
    func launchUsingSettings() {
        ScriptFiles.parkIfMultiplayer(self, joining: false)
        launchGameWithMods()
        guard isLaunching else { return }
        let choice = UserDefaults.standard.string(forKey: "onLaunch")
        if choice == "hide" || choice == "quit" { NSApp.hide(nil) }
    }

    /// Plain Story Mode, to check whether a mod is causing a problem. Mod settings are not changed.
    func launchWithoutMods() {
        ScriptFiles.parkIfMultiplayer(self, joining: false)
        launchGameWithMods(.vanilla)
    }

    func openGameFolder() {
        guard !gameDirPath.isEmpty else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: gameDirPath, isDirectory: true))
    }

    /// A readable list to paste to someone who wants the same setup.
    func copyModList() {
        let text = installedMods.map { "\($0.enabled ? "[on] " : "[off]") \($0.fileName)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        statusMessage = "Mod list copied."
    }

    func useOnly(_ mod: InstalledMod) {
        undoable("Use Only This Mod") { turnOn(only: hostIDs.union([mod.id])) }
        statusMessage = "Only \(mod.fileName) and host mods are on."
    }

    func sessionEnded(seconds: Int, quitting: Bool = false) {
        // Bring back mods set aside for an online session.
        if let modsDir { OnlineParking.restore(modsDir, keeping: Set(installedMods.filter { !$0.enabled }.map(\.id))) }
        refresh()
        let total = UserDefaults.standard.integer(forKey: "playSeconds") + seconds
        UserDefaults.standard.set(total, forKey: "playSeconds")
        // Stay out of sight if the loader is about to quit.
        if !quitting {
            NSApp.unhide(nil)
            NSApp.activate()
        }
        statusMessage = "Played \(seconds / 60) min (\(total / 3600) h \(total % 3600 / 60) min total)."
        guard finder != nil else { return }
        NSApp.unhide(nil)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Crash finder: did the game crash?"
        alert.addButton(withTitle: "It Crashed")
        alert.addButton(withTitle: "It Worked")
        alert.addButton(withTitle: "Ask Later")
        switch alert.runModal() {
        case .alertFirstButtonReturn: answerFinder(crashed: true)
        case .alertSecondButtonReturn: answerFinder(crashed: false)
        default: break
        }
    }
}

/// Shared by the top menu bar and the menu bar icon.
struct QuickActions: View {
    @ObservedObject var store: ModStore

    var body: some View {
        let busy = store.gameRunning || store.isLaunching
        Button("Launch Game") { store.launchUsingSettings() }
            .disabled(busy || store.gameExePath.isEmpty)
        Button("Launch Without Mods") { store.launchWithoutMods() }
            .keyboardShortcut(.return, modifiers: [.command, .shift])
            .disabled(busy || store.gameExePath.isEmpty)
        Menu("Profiles") {
            ForEach(store.profiles.keys.sorted(), id: \.self) { name in
                Button((store.isActiveProfile(name) ? "✓ " : "") + name) { store.applyProfile(name) }
            }
            Button("Save Current Setup…") { store.saveProfile() }
                .keyboardShortcut("s")
        }
        .disabled(busy)
        Divider()
        Button("Open Mods Folder") { store.openModsFolder() }
            .keyboardShortcut("m", modifiers: [.command, .shift])
        Button("Open Game Folder") { store.openGameFolder() }
            .keyboardShortcut("g", modifiers: [.command, .shift])
        Button("Open Automatic Backups") { store.openAutoBackups() }
        Button("Check for Updates") { store.checkForUpdates() }
        Button("Back Up Mods") { store.backupMods() }
            .keyboardShortcut("b")
        Button("Copy Mod List") { store.copyModList() }
        Button("Copy Bug Report") { store.copyDiagnostics() }
            .keyboardShortcut("c", modifiers: [.command, .shift])
    }
}
