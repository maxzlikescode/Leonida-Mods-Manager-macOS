import AppKit
import Carbon.HIToolbox
import CryptoKit
import Foundation

struct InstalledMod: Identifiable, Equatable {
    let id: String // lowercase filename
    let fileName: String
    let url: URL
    let size: Int64
    var enabled: Bool
    let tag: String // e.g. "Host Bridge", "Overlay Trainer", "Managed Client", "Plugin"
}

@MainActor
final class ModStore: ObservableObject {
    @Published var gameExePath: String = ""
    @Published var gameDirPath: String = ""
    @Published var installedMods: [InstalledMod] = []
    @Published var hasOverrideFolder: Bool = false
    @Published var statusMessage: String = "Drop a .zip, .dll, or .asi file to check compatibility."
    @Published var pendingReport: ModAnalysisReport?
    @Published var isAnalyzing: Bool = false
    @Published var isLaunching: Bool = false
    @Published var repoRoot: URL?
    @Published var updateVersion: String?
    @Published var gameRunning = false
    fileprivate var launchIsMultiplayer = false
    fileprivate var launchIsVanilla = false
    /// Set by the Online tab for the next launch only.
    @Published var bundledConflict: [String]?
    @Published var undoAction: UndoAction?
    /// Downloads waiting for the current install prompt to be answered.
    private var installQueue: [(url: URL, provides: [String])] = []
    @Published var updateStatus = ""
    @Published var release: AppRelease?
    @Published var showUpdatePopup = false
    @Published var updateStage: String?
    @Published var updateProgress: Double?
    @Published var updateError: String?
    @Published var updateLog: URL?
    var updateTask: Task<Void, Never>?
    @Published var customLauncherPath: String = UserDefaults.standard.string(forKey: "launcherPath") ?? ""
    @Published var keybinds: ModKeybindConfig = ModKeybindConfig()
    @Published var detectedWebViewMods: [WebViewModMatch] = []

    var modsDir: URL? {
        // Beside the game executable when there is one, else in the chosen game folder.
        let folder: URL
        if !gameExePath.isEmpty, FileManager.default.fileExists(atPath: gameExePath) {
            folder = URL(fileURLWithPath: gameExePath).deletingLastPathComponent()
        } else if !gameDirPath.isEmpty {
            folder = URL(fileURLWithPath: gameDirPath)
        } else {
            return nil
        }
        return folder.appendingPathComponent("mods", isDirectory: true)
    }

    init() {
        detectRepoRoot()
        if let saved = UserDefaults.standard.string(forKey: "winmacPath"),
           FileManager.default.fileExists(atPath: saved) {
            repoRoot = URL(fileURLWithPath: saved)
        }
        checkForUpdates()
        watchGame()
        ModHUD.shared.register(
            { [weak self] in self?.modStatusText() ?? "" },
            hudKey: keybinds.modsHudKey,
            isAllowed: { [weak self] in self?.gameRunning == true }
        )
        detectGamePath()
        prepareModsFolder()
        loadKeybinds()
        refresh()
    }

    func loadKeybinds() {
        if let data = UserDefaults.standard.data(forKey: "modKeybinds"),
           let decoded = try? JSONDecoder().decode(ModKeybindConfig.self, from: data) {
            keybinds = decoded
        }
    }

    func saveKeybinds() {
        if let data = try? JSONEncoder().encode(keybinds) {
            UserDefaults.standard.set(data, forKey: "modKeybinds")
            if let dir = modsDir?.appendingPathComponent(".sixm-ui", isDirectory: true) {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try? data.write(to: dir.appendingPathComponent("keybinds.json"), options: .atomic)
            }
        }
        statusMessage = "Saved mod UI keybinds."
    }

    private func detectRepoRoot() {
        // Walk upward from the app bundle to find setup.sh / .winmac-root
        var dir = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<5 {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent(".winmac-root").path) {
                repoRoot = dir
                return
            }
            dir = dir.deletingLastPathComponent()
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        if FileManager.default.fileExists(atPath: cwd.appendingPathComponent(".winmac-root").path) {
            repoRoot = cwd
        }
    }

    private func detectGamePath() {
        let fm = FileManager.default
        var winmac: [String: Any] = [:]
        if let defaults = UserDefaults(suiteName: "com.sahib453.winmac.launcher"),
           let data = defaults.data(forKey: "settings"),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            winmac = json
        }
        let winmacExe = winmac["exe"] as? String ?? ""
        let savedDir = UserDefaults.standard.string(forKey: "gameDirPath") ?? ""
        let savedExe = UserDefaults.standard.string(forKey: "gameExePath") ?? ""

        // 1. A location picked in this app wins, as long as it still exists.
        if !savedDir.isEmpty, fm.fileExists(atPath: savedDir) {
            gameDirPath = savedDir
            if !savedExe.isEmpty, fm.fileExists(atPath: savedExe) {
                gameExePath = savedExe
            } else if winmacExe.hasPrefix(savedDir + "/") {
                gameExePath = winmacExe
            }
            return
        }
        // 2. Otherwise use what WinMac.app saved.
        if !winmacExe.isEmpty {
            gameExePath = winmacExe
            gameDirPath = (winmac["folder"] as? String) ?? URL(fileURLWithPath: winmacExe).deletingLastPathComponent().path
            return
        }
        if let folder = winmac["folder"] as? String, !folder.isEmpty {
            gameDirPath = folder
            return
        }
        // 3. Keep the old choice even if it is missing, such as on an unplugged drive.
        gameDirPath = savedDir
        gameExePath = savedExe
    }

    /// The hand-picked launch script if it still exists, otherwise the one in the detected checkout.
    var launcherURL: URL? {
        if !customLauncherPath.isEmpty, FileManager.default.fileExists(atPath: customLauncherPath) {
            return URL(fileURLWithPath: customLauncherPath)
        }
        guard let url = repoRoot?.appendingPathComponent("tools/macos/repro-native.sh"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Folder the script runs from: the checkout containing tools/macos, else the script's own folder.
    var launchRoot: URL? {
        guard let script = launcherURL else { return repoRoot }
        let folder = script.deletingLastPathComponent()
        if folder.path.hasSuffix("/tools/macos") {
            return folder.deletingLastPathComponent().deletingLastPathComponent()
        }
        return folder
    }

    func chooseWinMacFolder() {
        let panel = NSOpenPanel()
        panel.title = "Select your WinMac folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let script = url.appendingPathComponent("tools/macos/repro-native.sh")
        guard FileManager.default.fileExists(atPath: script.path) else {
            let alert = NSAlert()
            alert.messageText = "That folder can't launch the game"
            alert.informativeText = "Choose the WinMac folder that contains tools/macos/repro-native.sh."
            alert.runModal()
            return
        }
        repoRoot = url
        UserDefaults.standard.set(url.path, forKey: "winmacPath")
        // Use the script from this folder, not one picked earlier.
        customLauncherPath = ""
        UserDefaults.standard.removeObject(forKey: "launcherPath")
    }

    func chooseLauncherScript() {
        let panel = NSOpenPanel()
        panel.title = "Select repro-native.sh"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.shellScript]
        if panel.runModal() == .OK, let url = panel.url {
            customLauncherPath = url.path
            UserDefaults.standard.set(url.path, forKey: "launcherPath")
        }
    }

    func chooseGameFolderOrExe() {
        let panel = NSOpenPanel()
        panel.title = "Select your game executable or folder"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.exe, .folder]
        if panel.runModal() == .OK, let url = panel.url {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    gameDirPath = url.path
                    // Forget an executable that belongs to a different folder.
                    if !gameExePath.hasPrefix(url.path + "/") { gameExePath = "" }
                } else {
                    gameExePath = url.path
                    gameDirPath = url.deletingLastPathComponent().path
                }
                UserDefaults.standard.set(gameDirPath, forKey: "gameDirPath")
                UserDefaults.standard.set(gameExePath, forKey: "gameExePath")
                prepareModsFolder()
                refresh()
            }
        }
    }

    /// Creates any missing folders and files under mods/. Existing files are left alone.
    @discardableResult
    func prepareModsFolder() -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        // Never build a folder tree for a game location that is gone.
        guard let dir = modsDir, fm.fileExists(atPath: dir.deletingLastPathComponent().path, isDirectory: &isDir), isDir.boolValue else {
            return true
        }
        do {
            for sub in ["scripts/lib", "scripts/.data", "plugins", "override", ".sixm-ui"] {
                try fm.createDirectory(at: dir.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
            }
            // Write a Wine-safe vi_radio.toml when Wavestar Radio is installed to avoid winhttp.dll crashes.
            let viRadioASI = dir.appendingPathComponent("vi_radio.asi")
            let viRadioToml = dir.appendingPathComponent("vi_radio.toml")
            if fm.fileExists(atPath: viRadioASI.path) && !fm.fileExists(atPath: viRadioToml.path) {
                let cfg = """
                # Generated by Leonida Mod Loader for macOS / Wine compatibility.
                auto_update = false
                auto_update_rc = false
                """
                try? cfg.write(to: viRadioToml, atomically: true, encoding: .utf8)
            }
            // Auto-install our companion macOS radio sync plugin alongside vi_radio.asi.
            if fm.fileExists(atPath: viRadioASI.path) {
                let syncDest = dir.appendingPathComponent("vi_radio_mac_sync.asi")
                let syncDisabled = dir.appendingPathComponent("vi_radio_mac_sync.asi.disabled")
                if !fm.fileExists(atPath: syncDest.path) && !fm.fileExists(atPath: syncDisabled.path),
                   let bundled = Bundle.main.resourceURL?.appendingPathComponent("vi-radio-mac-sync/vi_radio_mac_sync.asi"),
                   fm.fileExists(atPath: bundled.path) {
                    try? fm.copyItem(at: bundled, to: syncDest)
                }
            }
            // Auto-install vise_game_image_bridge.dll alongside vise_core.dll so stock WinMac
            // builds (e.g. v0.1.22+) pass the real winmac-image-*.dll base to vise_core under CrossArch.
            let viseCoreDLL = dir.appendingPathComponent("vise_core.dll")
            if fm.fileExists(atPath: viseCoreDLL.path) {
                let bridgeDest = dir.appendingPathComponent("vise_game_image_bridge.dll")
                if !fm.fileExists(atPath: bridgeDest.path),
                   let bundled = Bundle.main.resourceURL?.appendingPathComponent("vise-bridge/vise_game_image_bridge.dll"),
                   fm.fileExists(atPath: bundled.path) {
                    try? fm.copyItem(at: bundled, to: bridgeDest)
                }
            }
            return true
        } catch {
            statusMessage = "Could not create the mods folder: \(error.localizedDescription)"
            return false
        }
    }

    func compatibilityBadges(for mod: InstalledMod) -> [(text: String, tone: String, detail: String)] {
        let lower = mod.fileName.lowercased()
        let stem = (lower as NSString).deletingPathExtension
        let hasViceHook = installedMods.contains { $0.fileName.lowercased() == "vicehook.dll" && $0.enabled }
        let hasViseCore = installedMods.contains { $0.fileName.lowercased() == "vise_core.dll" && $0.enabled }
        var badges: [(String, String, String)] = []

        if let webHit = detectedWebViewMods.first(where: {
            let bin = URL(fileURLWithPath: $0.binaryPath).lastPathComponent.lowercased()
            return bin == lower || $0.name.lowercased().contains(stem) || stem.contains($0.name.lowercased().replacingOccurrences(of: "-host", with: ""))
        }) {
            let text = webHit.engine == .webView2 ? "WKWebView" : webHit.engine.rawValue
            badges.append((text, "cyan", "Detected \(webHit.engine.rawValue) host — paired with Leonida's native macOS WKWebView bridge."))
        }

        if lower.hasSuffix(".asi") && !lower.hasPrefix("vise-") && !hasViceHook {
            badges.append(("Needs ViceHook", "orange", "ASI plugin requires vicehook.dll enabled to load."))
        } else if lower.hasPrefix("vise-") && !hasViseCore {
            badges.append(("Needs VISE", "orange", "VISE plugin requires vise_core.dll enabled to load."))
        }

        if lower == "sixm.dll" || lower == "sixm_host.dll" {
            badges.append(("Rosetta", "orange", "Online client is recommended under Rosetta 2."))
        } else if lower == "vi_radio.asi" {
            badges.append(("Rosetta", "orange", "Uses WinRT GSMTC & winhttp.dll (macOS desktop playback control uses Leonida's built-in Radio)."))
        } else if lower.contains("gta6master") || lower == "homestead.dll" {
            badges.append(("Rosetta", "orange", "Uses x64 hooks best tested under Rosetta 2."))
        } else if lower == "vicehook.dll" || lower == "vise_core.dll" || lower == "xinput1_4.dll" {
            badges.append(("ARM64*", "orange", "Needs rebuilt ARM64 Wine with Leonida unwind patches (otherwise use Rosetta 2)."))
        }

        return badges
    }

    func refresh() {
        guard let dir = modsDir else {
            installedMods = []
            detectedWebViewMods = []
            hasOverrideFolder = false
            return
        }
        Task.detached(priority: .utility) {
            let found = WebViewBridge.scan(modsDir: dir)
            await MainActor.run {
                if self.detectedWebViewMods != found {
                    self.detectedWebViewMods = found
                }
            }
        }
        let fm = FileManager.default
        adoptOldProfiles()
        // An empty override/ folder does not count as active.
        let overrides = (try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent("override").path)) ?? []
        hasOverrideFolder = overrides.contains { !$0.hasPrefix(".") }
        let disabled = readDisabledSet(in: dir)
        // Enabling a mod brings it back here only when no game process is running.
        if !isLaunching && !gameRunning {
            let exeName = gameExePath.isEmpty ? "winmac.exe" : URL(fileURLWithPath: gameExePath).lastPathComponent.lowercased()
            if !Self.processExists(exeName) {
                OnlineParking.restore(dir, keeping: disabled)
            }
        }

        var mods: [InstalledMod] = []
        let scanDirs: [(url: URL, prefix: String)] = [
            (dir, ""),
            (dir.appendingPathComponent("plugins", isDirectory: true), "plugins/")
        ]
        for scan in scanDirs {
            guard var dirEntries = try? fm.contentsOfDirectory(at: scan.url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { continue }
            if scan.prefix.isEmpty {
                let present = Set(dirEntries.map { $0.lastPathComponent.lowercased() })
                let aside = (try? fm.contentsOfDirectory(at: OnlineParking.folder(in: dir), includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])) ?? []
                dirEntries += aside.filter { !present.contains($0.lastPathComponent.lowercased()) }
            }
            for url in dirEntries {
                let rawName = url.lastPathComponent
                let rawLower = rawName.lowercased()
                let isRenamedDisabled = rawLower.hasSuffix(".dll.disabled") || rawLower.hasSuffix(".asi.disabled")
                let name = isRenamedDisabled ? String(rawName.dropLast(".disabled".count)) : rawName
                let lower = name.lowercased()
                let ext = (name as NSString).pathExtension.lowercased()
                guard ext == "dll" || ext == "asi" else { continue }
                // Hide internal backend plugins from the Mods list.
                if lower == "lml_coop_sync.asi" { continue }
                let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard vals?.isRegularFile == true else { continue }
                let size = Int64(vals?.fileSize ?? 0)
                let id = scan.prefix + lower
                let tag: String
                if !scan.prefix.isEmpty {
                    tag = lower.hasPrefix("vise-") ? "VISE Runtime" : "VISE Plugin"
                } else if lower == "sixm_host.dll" {
                    tag = "Host Bridge"
                } else if lower == "sixm.dll" {
                    tag = "SixM Client"
                } else if lower == "vicehook.dll" {
                    tag = "ASI Host"
                } else if lower.contains("gta6master") {
                    tag = "Overlay Trainer"
                } else if ModAnalyzer.isHelperLibrary(lower) {
                    tag = "Library"
                } else if ext == "asi" {
                    tag = "ASI Plugin"
                } else {
                    tag = "DLL Plugin"
                }
                mods.append(InstalledMod(
                    id: id,
                    fileName: name,
                    url: url,
                    size: size,
                    enabled: !isRenamedDisabled,
                    tag: tag
                ))
            }
        }
        mods.sort { $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending }
        installedMods = mods
    }

    func inspect(url: URL) {
        isAnalyzing = true
        statusMessage = "Analyzing \(url.lastPathComponent)..."
        let targetURL = url
        Task.detached(priority: .userInitiated) {
            let report = ModAnalyzer.analyze(url: targetURL)
            await MainActor.run {
                self.isAnalyzing = false
                self.pendingReport = report
                self.statusMessage = "\(report.displayName): \(report.verdict.rawValue)"
            }
        }
    }

    func queueInspect(url: URL, provides: [String]) {
        installQueue.append((url, provides))
        inspectNext()
    }

    /// True when every one of these files is somewhere under mods/.
    func hasModFiles(_ names: [String]) -> Bool {
        guard let dir = modsDir,
              let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return false }
        var found = Set<String>()
        for case let url as URL in walker { found.insert(url.lastPathComponent.lowercased()) }
        return names.allSatisfy { found.contains($0.lowercased()) }
    }

    private func inspectNext() {
        guard pendingReport == nil, !isAnalyzing else { return }
        while !installQueue.isEmpty {
            let next = installQueue.removeFirst()
            // An earlier install may already have brought this dependency along.
            if !next.provides.isEmpty, hasModFiles(next.provides) { continue }
            inspect(url: next.url)
            return
        }
    }

    func cancelPending() {
        if let staging = pendingReport?.stagingDir {
            try? FileManager.default.removeItem(at: staging)
        }
        pendingReport = nil
        statusMessage = "Cancelled. Nothing was added."
        inspectNext()
    }

    /// Tracks optional GitHub repositories linked to installed mods (`modId -> "owner/repo"`).
    @Published var modRepos: [String: String] = ModStore.loadModRepos()

    static var modReposURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("LeonidaModLoader", isDirectory: true)
        return base.appendingPathComponent("mod-repos.json")
    }

    static func normalizeGitHubRepo(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        for prefix in ["https://github.com/", "http://github.com/", "github.com/"] {
            if s.lowercased().hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        if s.hasSuffix("/") { s = String(s.dropLast()) }
        if s.lowercased().hasSuffix(".git") { s = String(s.dropLast(4)) }
        let parts = s.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let owner = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !owner.isEmpty, !repo.isEmpty,
              !owner.contains(" "), !repo.contains(" ") else { return nil }
        return "\(owner)/\(repo)"
    }

    private static func loadModRepos() -> [String: String] {
        guard let data = try? Data(contentsOf: modReposURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    func setModRepo(_ raw: String, for modIds: [String]) {
        guard !modIds.isEmpty else { return }
        if let normalized = Self.normalizeGitHubRepo(raw) {
            for id in modIds {
                modRepos[id.lowercased()] = normalized
            }
        } else if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            for id in modIds {
                modRepos.removeValue(forKey: id.lowercased())
            }
        } else {
            return
        }
        let dir = Self.modReposURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(modRepos) {
            try? data.write(to: Self.modReposURL, options: .atomic)
        }
    }

    func installPending(replacingBundled: Bool = false, githubRepo: String = "") {
        guard let report = pendingReport else { return }
        let shipped = BundledDependencies.conflicts(report.installableFiles.compactMap(\.installTarget))
        if !shipped.isEmpty && !replacingBundled {
            bundledConflict = shipped
            return
        }
        bundledConflict = nil
        guard let targetDir = modsDir else {
            statusMessage = "Please select your game folder first."
            return
        }
        let fm = FileManager.default
        // Replaced files are kept here until the whole install has succeeded.
        let backupDir = targetDir.appendingPathComponent(".install-backup-\(UUID().uuidString)", isDirectory: true)
        var written: [(dest: URL, old: URL?)] = []
        do {
            try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
            var installed = Set<String>()
            for item in report.installableFiles {
                guard let rel = item.installTarget, !rel.isEmpty else { continue }
                let dest = targetDir.appendingPathComponent(rel)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dest.path) {
                    let old = backupDir.appendingPathComponent("\(written.count)")
                    try fm.moveItem(at: dest, to: old)
                    written.append((dest, old))
                } else {
                    written.append((dest, nil))
                }
                try fm.copyItem(at: item.sourceURL, to: dest)
                installed.insert(rel.lowercased())

                // Older versions put these loose in mods/. Clear an identical leftover copy.
                let folder = rel.lowercased()
                if folder.hasPrefix("plugins/") || folder.hasPrefix("profiles/") {
                    let stale = targetDir.appendingPathComponent(dest.lastPathComponent)
                    if fm.fileExists(atPath: stale.path), fm.contentsEqual(atPath: stale.path, andPath: dest.path) {
                        let old = backupDir.appendingPathComponent("\(written.count)")
                        try fm.moveItem(at: stale, to: old)
                        written.append((stale, old))
                    }
                }
            }
            // 14: keep what was overwritten, outside mods so nothing loads it.
            let replaced = written.filter { $0.old != nil }
            if !replaced.isEmpty {
                let keep = targetDir.deletingLastPathComponent()
                    .appendingPathComponent("mods-replaced/\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4))")
                for entry in replaced {
                    let rel = String(entry.dest.path.dropFirst(targetDir.path.count + 1))
                    let dest = keep.appendingPathComponent(rel)
                    try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if let old = entry.old { try? fm.moveItem(at: old, to: dest) }
                }
            }
            // Anything that could not be moved stays in the hidden backup folder.
            if (try? fm.contentsOfDirectory(atPath: backupDir.path))?.isEmpty == true {
                try? fm.removeItem(at: backupDir)
            }
            if let staging = report.stagingDir {
                try? fm.removeItem(at: staging)
            }
            let normalizedRepo = Self.normalizeGitHubRepo(githubRepo)
            if normalizedRepo != nil {
                let trackedIds = installed.filter { $0.hasSuffix(".dll") || $0.hasSuffix(".asi") }
                setModRepo(githubRepo, for: Array(trackedIds))
            }
            pendingReport = nil
            refresh()
            if let normalizedRepo {
                statusMessage = "Added \(installed.count) file(s) from \(report.displayName) · tracking \(normalizedRepo)."
            } else {
                statusMessage = "Added \(installed.count) file(s) from \(report.displayName)."
            }
            inspectNext()
        } catch {
            // Undo newest first, so the mods folder ends up as it was.
            var restored = true
            for entry in written.reversed() {
                try? fm.removeItem(at: entry.dest)
                if let old = entry.old {
                    do { try fm.moveItem(at: old, to: entry.dest) } catch { restored = false }
                }
            }
            if restored { try? fm.removeItem(at: backupDir) }
            refresh()
            statusMessage = restored
                ? "Install failed, nothing was changed: \(error.localizedDescription)"
                : "Install failed. Your old files are in mods/\(backupDir.lastPathComponent)."
        }
    }

    /// Renames a mod in place between `foo.dll`/`.asi` and `foo.dll.disabled`/`.asi.disabled`
    /// so neither WinMac nor ViceHook can load it, without moving files into another folder.
    private func applyDisabledExtension(in dir: URL, disabled: Set<String>) {
        let fm = FileManager.default
        let scanDirs: [(url: URL, prefix: String)] = [
            (dir, ""),
            (dir.appendingPathComponent("plugins", isDirectory: true), "plugins/")
        ]
        for scan in scanDirs {
            guard let entries = try? fm.contentsOfDirectory(at: scan.url, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for url in entries {
                let rawName = url.lastPathComponent
                let rawLower = rawName.lowercased()
                let isDisabledExt = rawLower.hasSuffix(".dll.disabled") || rawLower.hasSuffix(".asi.disabled")
                let isEnabledExt = rawLower.hasSuffix(".dll") || rawLower.hasSuffix(".asi")
                guard isDisabledExt || isEnabledExt else { continue }
                let activeName = isDisabledExt ? String(rawName.dropLast(".disabled".count)) : rawName
                let activeLower = activeName.lowercased()
                let wantDisabled = disabled.contains(scan.prefix + activeLower) || (scan.prefix.isEmpty && disabled.contains(activeLower))
                if wantDisabled && isEnabledExt {
                    let target = scan.url.appendingPathComponent(activeName + ".disabled")
                    if !fm.fileExists(atPath: target.path) {
                        try? fm.moveItem(at: url, to: target)
                    }
                } else if !wantDisabled && isDisabledExt {
                    let target = scan.url.appendingPathComponent(activeName)
                    if !fm.fileExists(atPath: target.path) {
                        try? fm.moveItem(at: url, to: target)
                    }
                }
            }
        }
    }

    func toggleMod(_ mod: InstalledMod) {
        guard let dir = modsDir else { return }
        var disabled = readDisabledSet(in: dir)
        if mod.enabled {
            disabled.insert(mod.id)
        } else {
            disabled.remove(mod.id)
        }
        applyDisabledExtension(in: dir, disabled: disabled)
        refresh()
        statusMessage = "\(mod.fileName) \(mod.enabled ? "disabled" : "enabled")."
    }

    var hasSixMHostEnabled: Bool {
        installedMods.contains { $0.id == "sixm_host.dll" && $0.enabled }
    }

    var hasViceHookEnabled: Bool {
        installedMods.contains { $0.id == "vicehook.dll" && $0.enabled }
    }

    var hasSinglePlayerMultiplayerConflict: Bool {
        hasSixMHostEnabled && hasViceHookEnabled
    }

    /// Real cross-mod conflicts detected across enabled plugins and scripts.
    var detectedConflicts: [String] {
        var warnings: [String] = []
        let enabledNames = Set(installedMods.filter(\.enabled).map { $0.fileName.lowercased() })

        // 1. Duplicate plugin filenames between mods/ and mods/plugins/.
        var seen: [String: [String]] = [:]
        for mod in installedMods where mod.enabled {
            seen[mod.fileName.lowercased(), default: []].append(mod.id)
        }
        for (name, ids) in seen where ids.count > 1 {
            warnings.append("Duplicate plugin enabled: \(name) appears in both mods/ and mods/plugins/.")
        }

        // 2. Overlapping speedometers.
        if enabledNames.contains("betterspeedometer.asi") && enabledNames.contains("speedometer.asi") {
            warnings.append("Two speedometers are enabled (BetterSpeedometer.asi and Speedometer.asi). Disable one to avoid overlapping HUDs.")
        }

        // 3. Duplicate Discord RPC plugins.
        if let dir = modsDir {
            let luaRPC = FileManager.default.fileExists(atPath: dir.appendingPathComponent("scripts/lml_rpc/main.lua").path)
            if enabledNames.contains("vi_rpc.asi") && luaRPC {
                warnings.append("Two Discord RPC mods are active (vi_rpc.asi and scripts/lml_rpc). Disable vi_rpc.asi to avoid duplicate presence updates.")
            }
        }

        return warnings.sorted()
    }

    func switchToSinglePlayerVINCO() {
        guard let dir = modsDir else { return }
        var disabled = readDisabledSet(in: dir)
        disabled.insert("sixm_host.dll")
        disabled.insert("sixm.dll")
        disabled.remove("vicehook.dll")
        disabled.remove("vicemenu.asi")
        applyDisabledExtension(in: dir, disabled: disabled)
        refresh()
        statusMessage = "Switched to Single-Player (SixM disabled, ViceHook/VINCO enabled)."
    }

    func switchToMultiplayerSixM() {
        guard let dir = modsDir else { return }
        var disabled = readDisabledSet(in: dir)
        disabled.insert("vicehook.dll")
        disabled.insert("vicemenu.asi")
        disabled.remove("sixm_host.dll")
        disabled.remove("sixm.dll")
        applyDisabledExtension(in: dir, disabled: disabled)
        refresh()
        statusMessage = "Switched to Multiplayer (ViceHook/VINCO disabled, SixM enabled)."
    }

    func setAllModsEnabled(_ enabled: Bool) {
        guard let dir = modsDir else { return }
        // Libraries stay on, since plugins depend on them.
        let disabled: Set<String> = enabled ? [] : Set(installedMods.filter { $0.tag != "Library" }.map(\.id))
        applyDisabledExtension(in: dir, disabled: disabled)
        refresh()
        statusMessage = enabled ? "Enabled all \(installedMods.count) mods." : "Disabled \(disabled.count) mods. Libraries stay on."
    }

    func removeMod(_ mod: InstalledMod) {
        do {
            var trashed: NSURL?
            try FileManager.default.trashItem(at: mod.url, resultingItemURL: &trashed)
            refresh()
            statusMessage = "Moved \(mod.fileName) to the Trash."
            if let trashed = trashed as URL? {
                undoAction = UndoAction(label: "removing \(mod.fileName)") { [weak self] in
                    self?.restoreRemoved(mod, from: trashed)
                }
            }
        } catch {
            statusMessage = "Could not remove \(mod.fileName): \(error.localizedDescription)"
        }
    }

    /// Detects if a WinMac update wiped any bundled patch sentinels and automatically reapplies them.
    func checkAndAutoRepatchWinMac() {
        guard let root = repoRoot,
              let patchDir = Bundle.main.resourceURL?.appendingPathComponent("winmac-nui-patch", isDirectory: true) else { return }
        let script = patchDir.appendingPathComponent("apply-nui-patch.py")
        let fm = FileManager.default
        guard fm.fileExists(atPath: script.path) else { return }

        // Only auto-repatch if the user has already patched at least once (or has WinMac repo checked out).
        let mbPath = root.appendingPathComponent("tools/macos/metal-bridge.sh")
        let modsPath = root.appendingPathComponent("apps/winmac/src/mods.rs")
        let libPath = root.appendingPathComponent("crates/winmac-gpu/src/lib.rs")
        guard fm.fileExists(atPath: mbPath.path), fm.fileExists(atPath: modsPath.path) else { return }

        let mbText = (try? String(contentsOf: mbPath, encoding: .utf8)) ?? ""
        let modsText = (try? String(contentsOf: modsPath, encoding: .utf8)) ?? ""
        let libText = (try? String(contentsOf: libPath, encoding: .utf8)) ?? ""
        let giPath = root.appendingPathComponent("crates/winmac-hle/src/modules/gameinput.rs")
        let giText = (try? String(contentsOf: giPath, encoding: .utf8)) ?? ""
        let runPath = root.appendingPathComponent("apps/winmac/src/run.rs")
        let runText = (try? String(contentsOf: runPath, encoding: .utf8)) ?? ""
        let w12Dir = root.appendingPathComponent("tools/macos/patches-wine12")
        let missingArm64Patches = fm.fileExists(atPath: w12Dir.path) && (
            !fm.fileExists(atPath: w12Dir.appendingPathComponent("wine-ntdll-arm64ec-xstate-bounds.patch").path)
            || !fm.fileExists(atPath: w12Dir.appendingPathComponent("wine-ntdll-arm64ec-rtliseccode-bounds.patch").path)
        )
        let fgTriplePath = root.appendingPathComponent("tools/metal/bridge/fg-triple.h")
        let layerHudPath = root.appendingPathComponent("tools/metal/bridge/layer-hud.h")
        let missingFgPatch = !mbText.contains("#include \"fg-triple.h\"")
            || !fm.fileExists(atPath: fgTriplePath.path)
            || !fm.fileExists(atPath: layerHudPath.path)
        let metalSo = root.appendingPathComponent("target/metal/x86_64-unix/winmac_metal.so")
        let arm64So = root.appendingPathComponent("target/metal-arm64/aarch64-unix/winmac_metal.so")
        let arm64ccPath = root.appendingPathComponent("target/llvm-mingw/bin/arm64ec-w64-mingw32-clang").path
        func isOlder(_ target: URL, than deps: [URL]) -> Bool {
            guard let tDate = (try? fm.attributesOfItem(atPath: target.path))?[.modificationDate] as? Date else {
                return true
            }
            for dep in deps {
                if let dDate = (try? fm.attributesOfItem(atPath: dep.path))?[.modificationDate] as? Date, dDate > tDate {
                    return true
                }
            }
            return false
        }
        let fgDeps = [
            fgTriplePath,
            layerHudPath,
            root.appendingPathComponent("tools/metal/bridge/fg-settle-source.h"),
            root.appendingPathComponent("tools/metal/bridge/fg-triple-clock.h"),
        ]
        // Auto-install split-screen.h into WinMac's bridge folder if missing.
        let splitHeaderPath = root.appendingPathComponent("tools/metal/bridge/split-screen.h")
        if let splitSrc = Bundle.main.resourceURL?.appendingPathComponent("winmac-split-patch/split-screen.h"),
           fm.fileExists(atPath: splitSrc.path),
           !fm.fileExists(atPath: splitHeaderPath.path) {
            try? fm.copyItem(at: splitSrc, to: splitHeaderPath)
        }
        let splitIncluded = mbText.contains("#include \"split-screen.h\"")
        let needsBridgeRebuild = !missingFgPatch && (
            !splitIncluded
            || isOlder(metalSo, than: fgDeps)
            || (fm.fileExists(atPath: arm64ccPath) && isOlder(arm64So, than: fgDeps))
        )
        let needsPatch = !mbText.contains("mod_nui_call,")
            || !modsText.contains("start_sixm_copy_watcher")
            || !modsText.contains("let (skip_all, skip_names) = skip_list_from_env();")
            || !libText.contains("pub mod nui_stage;")
            || !giText.contains("WINMAC_NO_F7_FP")
            || !runText.contains("wipe the DOS/PE header before freeing")
            || missingArm64Patches
            || missingFgPatch
        guard needsPatch || needsBridgeRebuild else { return }
        guard !isAutoRepatching else { return }
        isAutoRepatching = true
        statusMessage = needsPatch
            ? "WinMac update detected — reapplying patches & rebuilding bridge…"
            : "FG bridge update detected — rebuilding Metal bridges…"

        Task.detached(priority: .utility) {
            func run(_ exe: String, _ args: [String]) -> (Int32, String) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                p.currentDirectoryURL = root
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:/usr/local/bin:\(root.path)/target/llvm-mingw/bin:\(NSHomeDirectory())/.cargo/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                p.environment = env
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                do {
                    try p.run()
                    p.waitUntilExit()
                    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    return (p.terminationStatus, out)
                } catch {
                    return (-1, error.localizedDescription)
                }
            }
            if needsPatch {
                let (s1, o1) = run("/usr/bin/python3", [script.path, root.path, "--features", "nui,mod_filter,pause_menu,no_f7_fp,ghost_pe_wipe,arm64ec_unwind,fg_factor"])
                guard s1 == 0 else {
                    await MainActor.run {
                        self.isAutoRepatching = false
                        self.statusMessage = "Auto-repatch failed: \(o1.suffix(120))"
                    }
                    return
                }
            }
            let mingw = fm.fileExists(atPath: "/opt/homebrew/bin/x86_64-w64-mingw32-gcc")
                ? "/opt/homebrew/bin/x86_64-w64-mingw32-gcc" : "/usr/local/bin/x86_64-w64-mingw32-gcc"
            let (s2, o2) = run("/bin/sh", ["tools/macos/metal-bridge.sh", "target/metal", mingw])
            guard s2 == 0 else {
                await MainActor.run {
                    self.isAutoRepatching = false
                    self.statusMessage = "Auto-repatch bridge build failed: \(o2.suffix(120))"
                }
                return
            }
            if fm.fileExists(atPath: arm64ccPath) {
                let (s2b, o2b) = run("/usr/bin/env", ["WINMAC_BRIDGE_ARCH=arm64", "/bin/sh", "tools/macos/metal-bridge.sh", "target/metal-arm64", arm64ccPath])
                if s2b != 0 {
                    await MainActor.run {
                        self.isAutoRepatching = false
                        self.statusMessage = "CrossArch bridge build failed: \(o2b.suffix(120))"
                    }
                    return
                }
            }
            if !needsPatch {
                await MainActor.run {
                    self.isAutoRepatching = false
                    self.statusMessage = "Metal bridges rebuilt — 3×/4× FG is ready."
                }
                return
            }
            let (hasCargo, _) = run("/usr/bin/which", ["cargo"])
            guard hasCargo == 0 else {
                await MainActor.run {
                    self.isAutoRepatching = false
                    self.statusMessage = "FG patches applied & Metal bridges rebuilt."
                }
                return
            }
            let (s3, o3) = run("/usr/bin/env", ["cargo", "build", "--release", "-p", "winmac", "--target", "x86_64-pc-windows-gnullvm"])
            if s3 == 0 {
                let built = root.appendingPathComponent("target/x86_64-pc-windows-gnullvm/release/winmac.exe")
                let engineCopy = root.appendingPathComponent("target/engine/x86_64-pc-windows-gnullvm/release/winmac.exe")
                if fm.fileExists(atPath: built.path), fm.fileExists(atPath: engineCopy.path) {
                    try? fm.removeItem(at: engineCopy)
                    try? fm.copyItem(at: built, to: engineCopy)
                }
            }
            await MainActor.run {
                self.isAutoRepatching = false
                if s3 == 0 {
                    self.statusMessage = "WinMac updated — patches reapplied and rebuilt."
                } else {
                    self.statusMessage = "Auto-repatch build failed: \(o3.suffix(120))"
                }
            }
        }
    }

    private var isAutoRepatching = false

    /// Checks whether WinMac's winmac.exe PE32+ header targets ARM64 or ARM64EC instead of x86-64.
    private static func detectedArm64WinMacExe(at root: URL) -> String? {
        let candidates = [
            root.appendingPathComponent("target/engine/x86_64-pc-windows-gnullvm/release/winmac.exe"),
            root.appendingPathComponent("target/x86_64-pc-windows-gnullvm/release/winmac.exe"),
        ]
        for url in candidates {
            guard let fh = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? fh.close() }
            guard let dos = try? fh.read(upToCount: 0x40), dos.count >= 0x40,
                  dos[0] == 0x4D, dos[1] == 0x5A else { continue }
            let peOff = UInt64(dos.withUnsafeBytes { $0.load(fromByteOffset: 0x3C, as: UInt32.self).littleEndian })
            guard (try? fh.seek(toOffset: peOff)) != nil,
                  let pe = try? fh.read(upToCount: 6), pe.count >= 6,
                  pe[0] == 0x50, pe[1] == 0x45, pe[2] == 0x00, pe[3] == 0x00 else { continue }
            let machine = pe.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt16.self).littleEndian }
            if machine == 0xA641 { return "ARM64EC" }
            if machine == 0xAA64 { return "ARM64" }
            return nil
        }
        return nil
    }

    func openModsFolder() {
        guard let dir = modsDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    /// Every launch states what it is for. Anything that does not say is Story Mode.
    func launchGameWithMods(_ context: LaunchContext = .story, allowSplitScreen: Bool = false) {
        guard let launcher = launcherURL, let root = launchRoot else {
            statusMessage = "repro-native.sh not found. Choose it in Settings → Tools."
            return
        }
        guard !gameExePath.isEmpty, FileManager.default.fileExists(atPath: gameExePath) else {
            statusMessage = "Select your game executable first."
            return
        }
        guard prepareModsFolder() else { return }

        // If the user played Split-Screen, ask whether to continue that save or restore their backed-up singleplayer save.
        if case .story = context, SplitScreenSession.hasPendingSingleplayerPrompt() {
            let modeLabel = SplitScreenSession.lastModeDisplayName()
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Split-Screen Save Detected"
            alert.informativeText = "Your last session used Split-Screen (\(modeLabel)). Leonida backed up your original Singleplayer Story save before switching.\n\nWould you like to restore your backed-up Singleplayer save, or continue playing the split-screen save?"
            alert.addButton(withTitle: "Restore Backed-Up Save")
            alert.addButton(withTitle: "Continue Split-Screen Save")
            alert.addButton(withTitle: "Cancel Launch")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                statusMessage = SplitScreenSession.restoreSingleplayerBackupStatic()
            } else if response == .alertSecondButtonReturn {
                statusMessage = SplitScreenSession.continueSplitScreenSaveStatic()
            } else {
                statusMessage = "Launch cancelled — both saves kept safe."
                return
            }
        }

        // Warn before launch if CrossArch/ARM64EC winmac.exe is installed with x86_64 ASI mods.
        if let arch = Self.detectedArm64WinMacExe(at: root) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Incompatible winmac.exe Architecture (\(arch))"
            alert.informativeText = "Your WinMac folder contains an \(arch) winmac.exe instead of standard x86-64. Launching with x86-64 mods like ViceHook.dll or Kerosene.asi can crash ~9 seconds after start (0xc000001d).\n\nRun Setup to install the x86-64 winmac.exe, or launch anyway if you know this build is intentional."
            alert.addButton(withTitle: "Cancel Launch")
            alert.addButton(withTitle: "Launch Anyway")
            if alert.runModal() == .alertFirstButtonReturn {
                statusMessage = "Launch cancelled — install x86-64 winmac.exe in Setup."
                return
            }
        }

        isLaunching = true
        statusMessage = "Launching game with WinMac mods..."

        var env = ProcessInfo.processInfo.environment
        env["WINMAC_MODS"] = "1"
        env["WINMAC_PREWARM"] = "auto"
        env["WINMAC_NO_F7_FP"] = "1"
        if UserDefaults.standard.bool(forKey: "experimentalMetalOverlay") {
            env["WINMAC_METAL_OVERLAY"] = "1"
        }
        env["WINMAC_MODS_HUD_KEY"] = keybinds.modsHudKey
        env["WINMAC_SIXM_MENU_KEY"] = keybinds.sixmMenuKey
        saveKeybinds()

        // Merge saved WinMac.app settings so 16GB / FSR4 / DualSense defaults match.
        if let defaults = UserDefaults(suiteName: "com.sahib453.winmac.launcher"),
           let data = defaults.data(forKey: "settings"),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let values = json["values"] as? [String: String] {
                for (k, v) in values {
                    if k == "WINMAC_FIDELITYFX_METALFX", v.hasPrefix("fsr4-") {
                        env[k] = "temporal"
                        env["WINMAC_FSR4"] = "412"
                        env["WINMAC_FSR4_MODE"] = String(v.dropFirst(5))
                    } else if k == "WINMAC_WINE_RUNTIME" {
                        switch v {
                        case "arm64-crossarch":
                            env["WINMAC_WINE_ARM64"] = "1"
                            env["WINMAC_ARM64_TRANSLATOR"] = "crossarch"
                        case "arm64-fex":
                            env["WINMAC_WINE_ARM64"] = "1"
                            env["WINMAC_ARM64_TRANSLATOR"] = "fex"
                        default:
                            env["WINMAC_WINE_ARM64"] = nil
                            env["WINMAC_ARM64_TRANSLATOR"] = nil
                        }
                    } else if k != "WINMAC_PREWARM" {
                        env[k] = v
                    }
                }
            }
            if let extra = json["extra"] as? [String: String] {
                for (k, v) in extra { env[k] = v }
            }
        }
        // WinMac's experimental WINMAC_HDR=1 path can blow out menus without XDR tone mapping.
        // Enable Apple XDR HDR with BT.2390 tone mapping when the user opts in via perfHdrXdr.
        let ud = UserDefaults.standard
        if ud.bool(forKey: "perfHdrXdr") {
            env["WINMAC_ALLOW_HDR"] = "1"
            env["WINMAC_HDR"] = "1"
            // Do not force WINMAC_HDR_TONE_MAP=1: when macOS briefly reports 0.00x screen headroom
            // at launch, BT.2390 tone mapping crushes the image to 0 nits (pure black screen).
            env["WINMAC_HDR_TONE_MAP"] = "0"
            env["WINMAC_HDR_MAX_NITS"] = "1000"
            env["WINMAC_HDR_PAPER_WHITE"] = "203"
            env["WINMAC_HDR_SLIDERS"] = "1000/35/25"
            env["WINMAC_HDR_SHADOWS"] = "1.0"
            env["WINMAC_HDR_HUD"] = "200"
        } else if env["WINMAC_ALLOW_HDR"] != "1" {
            env["WINMAC_HDR"] = "0"
            env["WINMAC_HDR_MAX_NITS"] = nil
            env["WINMAC_HDR_PAPER_WHITE"] = nil
        }

        // Performance tab — Tab 1: Audited experimental patches.
        // Every experimental patch starts DISABLED (false) by default and only activates when the user explicitly turns it on.
        // Leave untouched/disabled toggles unset (nil) instead of forcing "0" over WinMac.app settings.
        func patchBool(_ key: String, defaultValue: Bool) -> Bool {
            ud.object(forKey: key) == nil ? defaultValue : ud.bool(forKey: key)
        }
        func applyOptIn(_ key: String, _ envKey: String, onValue: String = "1") {
            if patchBool(key, defaultValue: false) {
                env[envKey] = onValue
            }
        }
        applyOptIn("perfOptIn_series_s_pools", "WINMAC_SERIES_S_POOLS", onValue: "fit")
        applyOptIn("perfOptIn_drop_pipeline_copies", "WINMAC_DROP_PIPELINE_COPIES")
        applyOptIn("perfOptIn_zeroed_slot_tables", "WINMAC_ZEROED_SLOT_TABLES")
        applyOptIn("perfOptIn_spill_list", "WINMAC_SPILL_LIST")
        applyOptIn("perfOptIn_sweep_spread", "WINMAC_METAL_SWEEP_SPREAD")
        applyOptIn("perfOptIn_fast_stream_resolve", "WINMAC_FAST_STREAM_RESOLVE")
        applyOptIn("perfOptIn_fast_row_bounds", "WINMAC_FAST_ROW_BOUNDS")
        applyOptIn("perfOptIn_lamp_shadows", "WINMAC_LAMP_SHADOWS", onValue: "3")
        applyOptIn("perfOptIn_fault_priority", "WINMAC_FAULT_PRIORITY")
        applyOptIn("perfOptIn_clamp_barrier", "WINMAC_MTL4_CLAMP_BARRIER")
        applyOptIn("perfOptIn_reuse_mfx_prewarm", "WINMAC_REUSE_MFX_PREWARM")
        applyOptIn("perfOptIn_d3d12_overlay", "WINMAC_D3D12_OVERLAY")

        // Performance tab — Tab 2: Graphics & Performance Settings.
        func applyChoice(_ defaultsKey: String, _ envKey: String) {
            if let value = ud.string(forKey: defaultsKey), value != "default", !value.isEmpty {
                env[envKey] = value
            }
        }
        applyChoice("perfOutputSize", "WINMAC_OUTPUT")
        applyChoice("perfRenderMode", "WINMAC_UPSCALER_MODE")
        // Translate fsr4-* choices properly instead of overwriting WINMAC_FIDELITYFX_METALFX raw.
        if let upscaler = ud.string(forKey: "perfUpscaler"), upscaler != "default", !upscaler.isEmpty {
            if upscaler.hasPrefix("fsr4-") {
                env["WINMAC_FIDELITYFX_METALFX"] = "temporal"
                env["WINMAC_FSR4"] = "412"
                env["WINMAC_FSR4_MODE"] = String(upscaler.dropFirst(5))
            } else {
                env["WINMAC_FIDELITYFX_METALFX"] = upscaler
                env["WINMAC_FSR4"] = nil
                env["WINMAC_FSR4_MODE"] = nil
            }
        }
        applyChoice("perfPresentFilter", "WINMAC_METAL_PRESENT_FILTER")
        applyChoice("perfRetina", "WINMAC_METAL_RETINA")
        applyChoice("perfFrameGen", "WINMAC_METALFX_FG")
        applyChoice("perfFrameGenProject", "WINMAC_METALFX_FG_PROJECT")
        applyChoice("perfFrameGenFactor", "WINMAC_METALFX_FG_FACTOR")
        if ud.object(forKey: "perfFrameGenAuto") != nil {
            let autoOn = ud.bool(forKey: "perfFrameGenAuto")
            env["WINMAC_METALFX_FG_AUTO"] = autoOn ? "1" : "0"
            if !autoOn {
                env["WINMAC_METALFX_FG_HITCH_SKIP"] = "0"
            }
        }
        let fgFactor = ud.string(forKey: "perfFrameGenFactor") ?? "default"
        let activeFgProfile = ud.string(forKey: "perfFgProfile") ?? ""
        if fgFactor == "3" || fgFactor == "4" {
            // 3x / 4x FG requires motion projection and settle (fg-triple.h); otherwise it silently falls back to 2x.
            if env["WINMAC_METALFX_FG_PROJECT"] == nil { env["WINMAC_METALFX_FG_PROJECT"] = "1" }
            if env["WINMAC_METALFX_FG_SETTLE"] == nil { env["WINMAC_METALFX_FG_SETTLE"] = "1" }
            // Only apply the tuned 3x/4x FG profile if the user explicitly accepted it via the prompt.
            if activeFgProfile == fgFactor {
                let flowChoice = ud.string(forKey: "perfFgFlowDiv") ?? (fgFactor == "4" ? "2" : "default")
                env["WINMAC_METALFX_FG_FLOW_DIV"] = (flowChoice == "2") ? "2" : "4"
                if env["WINMAC_METALFX_FG_HITCH_SKIP"] == nil {
                    env["WINMAC_METALFX_FG_HITCH_SKIP"] = ud.bool(forKey: "perfFrameGenAuto") ? "1" : "0"
                }
                if env["WINMAC_METALFX_SHARPNESS"] == nil { env["WINMAC_METALFX_SHARPNESS"] = "0.3" }
            } else if let flowChoice = ud.string(forKey: "perfFgFlowDiv"), flowChoice == "2" {
                env["WINMAC_METALFX_FG_FLOW_DIV"] = "2"
            }
        }
        // Hardware Ray Tracing: matches WinMac's tools/macos/rays.sh so real Metal RT
        // actually activates (RAYS=1, WINMAC_METAL_RT=only, stand-ins off, RAY_SKIP=0).
        let rtMode = ud.string(forKey: "perfLightRayTracing") ?? "default"
        if rtMode == "hwrt-standard" || rtMode == "hwrt-lite" || rtMode == "hwrt-ultra" {
            env["RAYS"] = "1"
            env["WINMAC_METAL_RT"] = "only"
            env["WINMAC_RAY_QUERIES"] = "1"
            env["WINMAC_RAY_SKIP"] = "0"
            env["WINMAC_AMBIENT"] = ""
            env["WINMAC_ALPHA_LIGHT"] = ""
            env["WINMAC_METAL_RT_FREE"] = "1"
            env["WINMAC_METAL_RT_REFIT"] = "1"
            env["WINMAC_METAL_RT_COPY"] = "1"
            env["WINMAC_METAL_RT_COMPACT"] = "1"
            env["WINMAC_METAL_RT_ORDERED"] = "1"
            let memBytes = ProcessInfo.processInfo.physicalMemory
            env["WINMAC_METAL_RT_POSITIONS_MB"] = (memBytes >= 25_769_803_776) ? "512" : "256"
            env["WINMAC_SHADER_CLEAN"] = "1"
            env["WINMAC_METAL_RT_TOP_REFIT"] = (rtMode == "hwrt-ultra") ? "24" : "12"
            if rtMode == "hwrt-lite" || rtMode == "hwrt-ultra" {
                env["WINMAC_SHADER_CLEAN_PASSES"] = "223"
                env["WINMAC_METAL_RT_TOP_REFIT_NEW"] = "64"
                env["WINMAC_METAL_RT_REBUILD_EVERY"] = (rtMode == "hwrt-ultra") ? "8" : "4"
                env["WINMAC_METAL_RT_FAST_TRACE"] = "2"
                env["WINMAC_METAL_RT_SKIP_STATIC_TLAS"] = "1"
                env["WINMAC_METAL_RT_COALESCE_CALLS"] = "1"
                if rtMode == "hwrt-ultra" {
                    // Skips 2nd-tier world radiance cache (~+0.9 base / +2.7 fps on 3x FG).
                    env["WINMAC_RAY_EMPTY_PROGRAMS"] = "b58eb3ca6ee46427"
                }
                // Keep optical flow on fast quarter-res when paired with 3x/4x FG unless user chose Crisp.
                if (fgFactor == "3" || fgFactor == "4"), ud.string(forKey: "perfFgFlowDiv") != "2" {
                    env["WINMAC_METALFX_FG_FLOW_DIV"] = "4"
                }
            }
        }
        // Inherit WinMac.app's preset by default; only override WINMAC_SET=16gb when explicitly enabled in Leonida.
        if ud.object(forKey: "perf16gbPreset") != nil {
            if ud.bool(forKey: "perf16gbPreset") {
                env["WINMAC_SET"] = "16gb"
                if env["WINMAC_KEPT_MIPS_MB"] == nil { env["WINMAC_KEPT_MIPS_MB"] = "192" }
            } else if env["WINMAC_SET"] == "16gb" {
                env["WINMAC_SET"] = nil
            }
        }
        if patchBool("perfSpillShaders", defaultValue: false) {
            env["WINMAC_SPILL_SHADERS"] = "1"
        } else if ud.object(forKey: "perfSpillShaders") != nil {
            env["WINMAC_SPILL_SHADERS"] = "0"
        }
        applyChoice("perfMetalGovernor", "WINMAC_METAL_GOVERNOR")
        applyChoice("perfTexMipDrop", "WINMAC_METAL_TEX_MIP_DROP")
        if ud.object(forKey: "perfCrowdDensity") != nil {
            env["WINMAC_CROWD_DENSITY"] = String(format: "%.2f", ud.double(forKey: "perfCrowdDensity"))
        }
        if ud.object(forKey: "perfTrafficDensity") != nil {
            env["WINMAC_TRAFFIC_DENSITY"] = String(format: "%.2f", ud.double(forKey: "perfTrafficDensity"))
        }
        if ud.object(forKey: "perfDrawScale") != nil {
            env["WINMAC_DRAW_SCALE"] = String(format: "%.2f", ud.double(forKey: "perfDrawScale"))
        }
        applyChoice("perfFrameRate", "WINMAC_FRAME_RATE")
        applyChoice("perfDepthOfField", "WINMAC_DEPTH_OF_FIELD")
        applyChoice("perfVignette", "WINMAC_VIGNETTE")
        applyChoice("perfDarkEdges", "WINMAC_DARK_EDGES")
        applyChoice("perfWireOverlay", "WINMAC_WIRE_OVERLAY")
        applyChoice("perfAudioCushion", "WINMAC_AUDIO_CUSHION_MS")
        if ud.bool(forKey: "perfAudioOutputRT") {
            env["WINMAC_AUDIO_STEADY"] = "1"
            env["WINMAC_AUDIO_PRIORITY"] = "1"
            env["WINMAC_AUDIO_RT"] = "1"
            env["WINMAC_AUDIO_OUTPUT_RT"] = "1"
        }
        applyChoice("perfPrewarm", "WINMAC_PREWARM")
        // CPU Runtime: default modded launches to Rosetta 2 explicitly so WinMac.app's vanilla
        // Native ARM64 setting is never silently inherited. Only use ARM64EC when explicitly opted in.
        let selectedRuntime = ud.string(forKey: "perfWineRuntime") ?? (context.isVanilla ? "default" : "rosetta")
        switch selectedRuntime {
        case "arm64-crossarch":
            env["WINMAC_WINE_ARM64"] = "1"
            env["WINMAC_ARM64_TRANSLATOR"] = "crossarch"
        case "arm64-fex":
            env["WINMAC_WINE_ARM64"] = "1"
            env["WINMAC_ARM64_TRANSLATOR"] = "fex"
        case "rosetta":
            env["WINMAC_WINE_ARM64"] = nil
            env["WINMAC_ARM64_TRANSLATOR"] = nil
        default:
            // "default" inherits WinMac.app's setting, except modded launches stay on Rosetta unless opted in.
            if !context.isVanilla {
                env["WINMAC_WINE_ARM64"] = nil
                env["WINMAC_ARM64_TRANSLATOR"] = nil
            }
        }
        // Verify Native ARM64 Wine is installed before attempting a CrossArch/FEX launch.
        if env["WINMAC_WINE_ARM64"] == "1" {
            let fm = FileManager.default
            let localArm64 = root.appendingPathComponent("target/wine-arm64/bin/wine").path
            let cachedArm64 = fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/winmac-macos-arm64/target/wine-arm64/bin/wine").path
            if !fm.fileExists(atPath: localArm64) && !fm.fileExists(atPath: cachedArm64) {
                isLaunching = false
                statusMessage = "Native ARM64 Wine is not installed yet. Run tools/macos/setup-arm64.sh (or WinMac.app → Setup → Native ARM64 Wine)."
                return
            }
            // Clear Rosetta-only bridge overrides when running ARM64EC.
            if env["BRIDGE_DIR"] == "metal-speaker-trial" {
                env["BRIDGE_DIR"] = nil
            }
            // Pre-flight check: warn if any enabled mod is flagged Rosetta-only.
            if !context.isVanilla {
                let rosettaMods = installedMods
                    .filter { $0.enabled && compatibilityBadges(for: $0).contains(where: { $0.text == "Rosetta" }) }
                    .map(\.fileName)
                if !rosettaMods.isEmpty {
                    let names = rosettaMods.prefix(3).joined(separator: ", ")
                    statusMessage = "Warning: Experimental ARM64EC enabled with Rosetta-flagged mod(s): \(names). Switch CPU Runtime to Rosetta 2 if unstable."
                }
            }
        }
        if patchBool("perfNoHangWatchdog", defaultValue: false) {
            env["WINMAC_NO_HANG_WATCHDOG"] = "1"
        } else if ud.object(forKey: "perfNoHangWatchdog") != nil {
            env["WINMAC_NO_HANG_WATCHDOG"] = "0"
        }
        // Visual compatibility fixes (off by default), tuned to avoid unnecessary FPS/RAM loss.
        if patchBool("perfFixSkinRgb", defaultValue: false) {
            // Only disable non-exact math/rounding flags that can cause NaN/Inf RGB specks on skin.
            env["WINMAC_DXIL_FAST_MATH"] = "0"
            env["WINMAC_FAST_LEGACY_MUL"] = "0"
            env["WINMAC_FAST_MINMAX"] = "0"
            env["WINMAC_NATIVE_F16"] = "0"
            env["WINMAC_F16_HOST"] = "0"
            // Keep bit-for-bit exact fast paths ON for free GPU speed, and leave WINMAC_METAL_TEX_MIP_DROP untouched to save RAM.
            env["WINMAC_FAST_MATH"] = "1"
            env["WINMAC_FAST_FLUSH"] = "1"
            env["WINMAC_F16_LEAN"] = "1"
            env["WINMAC_METALFX_TEMPORAL_CLAMP"] = "1"
        }
        if patchBool("perfFixBlackFlicker", defaultValue: false) {
            // Zero-cost fix for black-frame flashes: never evict in-flight render targets.
            // (Dropped WINMAC_WAIT_FOR_CULL=1 here because it is for distant scenery blinking and costs ~9 FPS.)
            env["WINMAC_METAL_TARGET_EVICT_ANY"] = "0"
        }
        // Export native macOS WKWebView bridge details whenever any installed mod uses WebView2.
        if let mods = modsDir {
            let webMods = WebViewBridge.scan(modsDir: mods)
            detectedWebViewMods = webMods
            if !webMods.isEmpty, let host = WebViewBridge.bundledHostURL {
                env["WINMAC_WEBVIEW2_MAC_HOST"] = host.path
                env["WINMAC_WEBVIEW2_MODS"] = webMods.map(\.name).joined(separator: ",")
                env["WINMAC_WEBVIEW2_MANIFEST"] = WebViewBridge.manifestURL.path
            }
        }

        // Ensure the Online overlay only stays active for multiplayer sessions.
        if !context.isMultiplayer {
            FasterMPOverlay.shared.stopTracking()
        }
        // Multiplayer variables never carry over from the shell or saved WinMac settings.
        for key in env.keys where key.hasPrefix("SIXM_") || key.hasPrefix("LARP_") { env[key] = nil }
        if context.isMultiplayer, let mods = modsDir {
            // Ensure sixm.dll and sixm_host.dll are not left renamed as .disabled from Story Mode.
            let fm = FileManager.default
            var disabled = readDisabledSet(in: mods)
            for name in ["sixm.dll", "sixm_host.dll"] {
                disabled.remove(name)
                let disabledURL = mods.appendingPathComponent(name + ".disabled")
                let activeURL = mods.appendingPathComponent(name)
                if fm.fileExists(atPath: disabledURL.path) && !fm.fileExists(atPath: activeURL.path) {
                    try? fm.moveItem(at: disabledURL, to: activeURL)
                }
            }
            applyDisabledExtension(in: mods, disabled: disabled)

            let wine = { (url: URL) in "Z:" + url.path.replacingOccurrences(of: "/", with: "\\") }
            try? FileManager.default.createDirectory(at: FasterMP.dataRoot, withIntermediateDirectories: true)
            env["SIXM_LAUNCH_JOIN"] = "1"
            // Edge WebView2 cannot install under Wine; prevent the failed installer popup.
            env["SIXM_NO_WEBVIEW2_INSTALL"] = "1"
            // Always keep game keys working in multiplayer while a menu is open.
            env["SIXM_KEEP_KEYS"] = "1"
            env["LARP_MODS"] = wine(mods)
            env["LARP_DATA_DIR"] = wine(FasterMP.dataRoot)
            // Disable all personal/cheat mods cleanly inside WinMac without moving files.
            env["WINMAC_MODS_ONLINE_ONLY"] = "1"
        } else if context.isVanilla {
            env["WINMAC_MODS_SKIP"] = "*"
        } else {
            env["WINMAC_MODS_SKIP"] = "sixm.dll,sixm_host.dll"
        }

        // WINMAC_MODS alone loads mods/ beside winmac.exe, not beside the game. Name the folder
        // this app manages, so that switching a mod off (and setting SixM aside) takes effect.
        if let mods = modsDir {
            env["WINMAC_MODS"] = nil
            env["WINMAC_MODS_DIR"] = "Z:" + mods.path.replacingOccurrences(of: "/", with: "\\")
        }

        // Always clear multiplayer / co-op / split-screen env vars so solo Story Mode stays clean.
        for key in [
            "VICTORY_SCRIPTHOOK", "VICTORY_SCRIPTHOOK_DIR",
            "WINMAC_SPLIT_SCREEN", "WINMAC_SPLIT_EYE_FILE",
            "WINMAC_COOP_OVERLAY_FILE", "WINMAC_COOP_OVERLAY_CMD",
            "WINMAC_DATA_DIR", "WINMAC_SAVES_FOLDER", "WINMAC_CONTROLS_FILE",
        ] {
            env[key] = nil
        }

        // Only enable 4PlayersCoop (and Split-Screen Metal compositor when selected) when explicitly launched from Same Screen.
        if allowSplitScreen {
            var layout = "shared_screen"
            var sessionMode = "story_start"
            if let mods = modsDir {
                let duoDir = mods.appendingPathComponent("scripts/lml_duo", isDirectory: true)
                let splitURL = duoDir.appendingPathComponent("split_screen.json")
                let lockURL = duoDir.appendingPathComponent("mp_lock.json")
                let srcURL = FileManager.default.fileExists(atPath: splitURL.path) ? splitURL : lockURL
                if let data = try? Data(contentsOf: srcURL),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    layout = (json["split_layout"] as? String) ?? "shared_screen"
                    sessionMode = (json["session_mode"] as? String) ?? "story_start"
                }
                if layout == "side_by_side" || layout == "top_bottom" {
                    env["WINMAC_SPLIT_SCREEN"] = layout
                    let eyeFile = duoDir.appendingPathComponent("split_eye.bin")
                    env["WINMAC_SPLIT_EYE_FILE"] = eyeFile.path
                    // Disable FG during split-screen so metal-bridge.sh always acquires a drawable and composites both halves.
                    env["WINMAC_METALFX_FG"] = "0"
                } else {
                    env["WINMAC_SPLIT_SCREEN"] = nil
                    env["WINMAC_SPLIT_EYE_FILE"] = nil
                }
            }
            // True engine-level save isolation via WINMAC_DATA_DIR (never modifies or deletes original Story saves).
            let isolatedRoot = SplitScreenSession.prepareIsolatedDataDir(modeRaw: sessionMode)
            env["WINMAC_SAVES_FOLDER"] = "0"
            env["WINMAC_DATA_DIR"] = "Z:" + isolatedRoot.path.replacingOccurrences(of: "/", with: "\\")
            let isolatedControls = isolatedRoot.appendingPathComponent("controls.ini")
            if FileManager.default.fileExists(atPath: isolatedControls.path) {
                env["WINMAC_CONTROLS_FILE"] = "Z:" + isolatedControls.path.replacingOccurrences(of: "/", with: "\\")
            }
            env["VICTORY_SCRIPTHOOK"] = "1"
            let runtimeRoot = CoopOverlayController.runtimeRoot
            let dstShvi = runtimeRoot.appendingPathComponent("shvi", isDirectory: true)
            if !FileManager.default.fileExists(atPath: dstShvi.appendingPathComponent("shvi_core.dll").path),
               let srcShvi = Bundle.main.resourceURL?.appendingPathComponent("shvi", isDirectory: true),
               FileManager.default.fileExists(atPath: srcShvi.path) {
                try? FileManager.default.createDirectory(at: runtimeRoot, withIntermediateDirectories: true)
                try? FileManager.default.copyItem(at: srcShvi, to: dstShvi)
            }
            // Official 4PlayersCoop marker: disables the Windows D3D12 overlay (which cannot attach on Metal)
            // and flips story_probe.asi's g_menuAvailable=false so direct Ctrl+1/2/3/6/0/7/8/9/Q/E/R hotkeys work.
            let overlayOff = dstShvi.appendingPathComponent("overlay.off")
            if !FileManager.default.fileExists(atPath: overlayOff.path) {
                try? FileManager.default.createDirectory(at: dstShvi, withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: overlayOff.path, contents: Data())
            }
            env["VICTORY_SCRIPTHOOK_DIR"] = "Z:" + runtimeRoot.path.replacingOccurrences(of: "/", with: "\\")
            env["WINMAC_COOP_OVERLAY_FILE"] = CoopOverlayController.overlayFileURL.path
            env["WINMAC_COOP_OVERLAY_CMD"] = CoopOverlayController.cmdFileURL.path
        }

        // Only enable verbose Wine DLL load tracing when diagnostics are opted in.
        if UserDefaults.standard.bool(forKey: "launchWithDiagnostics") {
            env["WINEDEBUG"] = [env["WINEDEBUG"], "+loaddll"].compactMap { $0 }.joined(separator: ",")
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        let run = spaceFreePaths(launcher: launcher, root: root)
        proc.arguments = [run.script, gameExePath]
        proc.currentDirectoryURL = URL(fileURLWithPath: run.root)
        env["PWD"] = run.root
        proc.environment = env

        // Fixed copies, so they can be handed to the task below.
        let environment = env
        let quitAfter = UserDefaults.standard.string(forKey: "onLaunch") == "quit"
        Task {
            // Add bundled files first, so the backup and the log list what the game will really load.
            BundledDependencies.prepare(self, multiplayer: context.isMultiplayer || context.isVanilla)
            refresh()
            await autoBackup()
            statusMessage = "Launching game with WinMac mods..."
            if let mods = modsDir {
                do {
                    let disabled = Set(installedMods.filter { !$0.enabled }.map(\.id))
                    try OnlineParking.park(mods, context: context, disabled: disabled)
                    try context.prepareJoinFiles(mods: mods)
                } catch {
                    OnlineParking.restore(mods, keeping: Set(installedMods.filter { !$0.enabled }.map(\.id)))
                    isLaunching = false
                    statusMessage = "Could not prepare the launch: \(error.localizedDescription)"
                    return
                }
            }
            launchIsMultiplayer = context.isMultiplayer
            launchIsVanilla = context.isVanilla
            startGame(proc, environment: environment, root: root, quitAfter: quitAfter)
            context.keepJoinFresh(while: self)
        }
    }

    private func startGame(_ proc: Process, environment: [String: String], root: URL, quitAfter: Bool) {
        // Capture stdout/stderr so black screens, shader compilation, and mod errors are always inspectable.
        let logsDir = root.appendingPathComponent("bench-logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let logURL = logsDir.appendingPathComponent("mod-loader-last.log")
        // Keep the previous run, so relaunching does not erase the evidence.
        let previousURL = logsDir.appendingPathComponent("mod-loader-previous.log")
        try? FileManager.default.removeItem(at: previousURL)
        try? FileManager.default.moveItem(at: logURL, to: previousURL)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let logHandle = try? FileHandle(forWritingTo: logURL)
        if let logHandle {
            let header = diagnosticSummary(environment: environment) + "\n=== Launcher output ===\n"
            try? logHandle.write(contentsOf: Data(header.utf8))
            proc.standardOutput = logHandle
            proc.standardError = logHandle
        }
        let started = Date()
        proc.terminationHandler = { [weak self] p in
            let how = p.terminationReason == .uncaughtSignal ? "killed by signal" : "exit code"
            let footer = "\n=== Launcher ended: \(how) \(p.terminationStatus) after \(Int(Date().timeIntervalSince(started))) s ===\n"
            _ = try? logHandle?.seekToEnd()
            try? logHandle?.write(contentsOf: Data(footer.utf8))
            Task { @MainActor in
                let seconds = Int(Date().timeIntervalSince(started))
                // A quick or failed exit keeps the loader open, so the error can be read.
                let quitting = quitAfter && p.terminationReason == .exit && p.terminationStatus == 0 && seconds >= 15
                self?.isLaunching = false
                FasterMPOverlay.shared.stopTracking()
                // Ensure the game process has truly exited before restoring isolated Story Mode mods.
                if let mods = self?.modsDir, let exe = self?.gameExePath {
                    let exeName = exe.isEmpty ? "winmac.exe" : URL(fileURLWithPath: exe).lastPathComponent.lowercased()
                    if !Self.processExists(exeName) {
                        let disabled = self?.readDisabledSet(in: mods) ?? []
                        OnlineParking.restore(mods, keeping: disabled)
                    }
                }
                self?.refresh()
                self?.statusMessage = "Game exited (code \(p.terminationStatus)). Log: bench-logs/mod-loader-last.log"
                if self?.launchIsVanilla != true { self?.reportFailedMods() }
                self?.sessionEnded(seconds: seconds, quitting: quitting)
                self?.reportMultiplayerFailures(since: started)
                if quitting { NSApp.terminate(nil) }
            }
        }
        do {
            try proc.run()
        } catch {
            isLaunching = false
            statusMessage = "Launch failed: \(error.localizedDescription)"
            try? logHandle?.write(contentsOf: Data("Launch failed: \(error.localizedDescription)\n".utf8))
            NSApp.unhide(nil)
        }
    }

    /// Wine breaks on paths with spaces, so run such a checkout through a space-free link.
    private func spaceFreePaths(launcher: URL, root: URL) -> (script: String, root: String) {
        let original = (script: launcher.path, root: root.path)
        guard root.path.contains(" "), launcher.path.hasPrefix(root.path + "/") else { return original }
        let fm = FileManager.default
        let cache = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/leonida-mod-loader")
        let link = cache.appendingPathComponent("winmac-root").path
        guard !link.contains(" ") else { return original }
        do {
            try fm.createDirectory(at: cache, withIntermediateDirectories: true)
            if (try? fm.destinationOfSymbolicLink(atPath: link)) != nil { try fm.removeItem(atPath: link) }
            try fm.createSymbolicLink(atPath: link, withDestinationPath: root.path)
        } catch { return original }
        return (link + String(launcher.path.dropFirst(root.path.count)), link)
    }

    /// Single source of truth: `.dll.disabled` / `.asi.disabled` file renames on disk.
    private func readDisabledSet(in dir: URL) -> Set<String> {
        let fm = FileManager.default
        var out = Set<String>()
        let scanDirs: [(url: URL, prefix: String)] = [
            (dir, ""),
            (dir.appendingPathComponent("plugins", isDirectory: true), "plugins/")
        ]
        for scan in scanDirs {
            guard let entries = try? fm.contentsOfDirectory(at: scan.url, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for url in entries {
                let rawLower = url.lastPathComponent.lowercased()
                if rawLower.hasSuffix(".dll.disabled") || rawLower.hasSuffix(".asi.disabled") {
                    let activeLower = String(rawLower.dropLast(".disabled".count))
                    out.insert(scan.prefix + activeLower)
                }
            }
        }
        return out
    }
}

// MARK: - Diagnostics

extension ModStore {
    /// Says so when FasterMP logged that its browser UI did not start.
    fileprivate func reportMultiplayerFailures(since start: Date) {
        guard launchIsMultiplayer, let url = modsDir?.appendingPathComponent("sixm-host.log"),
              let changed = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              changed >= start, let data = try? Data(contentsOf: url) else { return }
        let log = String(decoding: data.suffix(200_000), as: UTF8.self)
        if log.contains("webview2: install failed") || log.contains("could not preload NUI") {
            statusMessage = "Multiplayer UI failed to load: WebView2 is unavailable under Wine. See Logs."
        }
    }

    /// Setup facts that usually explain why mods did not load.
    func diagnosticSummary(environment: [String: String]? = nil) -> String {
        let fm = FileManager.default
        var out = ["=== Leonida Mod Loader diagnostics ===",
                   "Date: \(Date())",
                   "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
                   "Memory: \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB",
                   "Launch script: \(launcherURL?.path ?? "NOT FOUND")",
                   "WinMac folder: \(launchRoot?.path ?? "NOT FOUND")",
                   "Game executable: \(gameExePath.isEmpty ? "NOT SET" : gameExePath)",
                   "Mods folder: \(modsDir?.path ?? "NOT SET")"]

        if !gameExePath.isEmpty {
            if !fm.fileExists(atPath: gameExePath) {
                out.append("WARNING: the game executable does not exist.")
            }
        }

        out.append("")
        out.append("Mods (\(installedMods.count)):")
        if installedMods.isEmpty { out.append("WARNING: no .dll or .asi files found in the mods folder.") }
        for mod in installedMods {
            let hash = FileHash.sha256(mod.url).map { String($0.prefix(12)) } ?? "UNREADABLE"
            out.append("  [\(mod.enabled ? "on" : "off")] \(mod.fileName), \(mod.size) bytes, sha256 \(hash)")
        }
        if hasSinglePlayerMultiplayerConflict {
            out.append("WARNING: SixM and ViceHook are both enabled.")
        }
        if let dir = modsDir {
            let disabled = readDisabledSet(in: dir)
            if !disabled.isEmpty {
                out.append("")
                out.append("Disabled (.disabled renames):")
                for name in disabled.sorted() { out.append("  \(name)") }
            }
        }

        if let environment {
            out.append("")
            out.append("WINMAC settings:")
            for key in environment.keys.filter({ $0.hasPrefix("WINMAC_") || $0.hasPrefix("SIXM_") }).sorted() {
                let secret = ["TOKEN", "SECRET", "PASSWORD"].contains { key.contains($0) }
                out.append("  \(key)=\(secret ? "(hidden)" : environment[key] ?? "")")
            }
        }
        // Hide the account name, since people share these reports.
        return out.joined(separator: "\n").replacingOccurrences(of: NSHomeDirectory(), with: "~") + "\n"
    }

    /// Puts the current setup and the end of the last launch log on the clipboard.
    func copyDiagnostics() {
        var report = diagnosticSummary() + "\n=== Load check ===\n" + modStatusText() + "\n"
        if let url = launchRoot?.appendingPathComponent("bench-logs/mod-loader-last.log"),
           let data = try? Data(contentsOf: url) {
            let tail = String(decoding: data, as: UTF8.self)
                .components(separatedBy: "\n").suffix(200).joined(separator: "\n")
            report += "\n=== Last launch log (last 200 lines) ===\n"
            report += tail.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        } else {
            report += "\nNo launch log found.\n"
        }
        // FasterMP explains startup failures in its own logs, beside its DLL.
        for name in ["sixm-host.log", "sixm-title-fault.log"] {
            guard let url = modsDir?.appendingPathComponent(name),
                  let data = try? Data(contentsOf: url) else {
                report += "\nNo \(name) found.\n"
                continue
            }
            let tail = String(decoding: data, as: UTF8.self)
                .components(separatedBy: "\n").suffix(100).joined(separator: "\n")
            report += "\n=== \(name) (last 100 lines) ===\n"
            report += tail.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
        // Every input and UI line from the whole run, which the short tails above can miss.
        if let url = modsDir?.appendingPathComponent("sixm-host.log"), let data = try? Data(contentsOf: url) {
            let lines = String(decoding: data.suffix(2_000_000), as: UTF8.self).components(separatedBy: "\n")
                .filter { line in ["input:", "webview2:", "menu:", "NUI"].contains { line.contains($0) } }
                .suffix(150).joined(separator: "\n")
            report += "\n=== FasterMP input and UI lines ===\n" + lines.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        statusMessage = "Diagnostics copied. Paste them into your bug report."
    }
}


// MARK: - In-game mod status

extension ModStore {
    /// Which mods Wine reported loading during the last launch.
    func modStatusText() -> String {
        refresh()
        // Wine's loader and WinMac's own mod loader report a loaded DLL differently.
        var loads: [String] = []
        var deferred: [String] = []
        if let url = launchRoot?.appendingPathComponent("bench-logs/mod-loader-last.log"),
           let data = try? Data(contentsOf: url) {
            for raw in cleanLog(data).lowercased().components(separatedBy: "\n") {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.contains("loaddll") && line.contains("loaded l\"") {
                    loads.append(line)
                } else if line.hasPrefix("mod "),
                          line.dropFirst(4).drop(while: { $0 == " " }).hasPrefix("loaded ") {
                    loads.append(line + "\"")  // same ending as Wine's quoted path
                } else if line.contains("mods: loadlibraryw failed") {
                    loads.append("")  // proof the loader ran, so failures still show
                } else if line.contains("mods: deferred .asi to plugin host") {
                    deferred.append(line)
                }
            }
        }
        var lines = [gameRunning ? "Mods (game running)" : "Mods (last launch)"]
        if loads.isEmpty {
            lines.append("Cannot verify: the log has no DLL load messages.")
        }
        if installedMods.isEmpty { lines.append("No mods installed.") }
        for mod in installedMods {
            let seen = loads.contains { $0.contains("mods") && $0.contains("\\\(mod.id)\"") }
            // Handed to an ASI host, which may not log it: not proof of failure.
            let hostLoaded = loads.contains { $0.contains("\\vicehook.dll\"") }
            let handedOff = (hostLoaded && mod.id.hasSuffix(".asi"))
                || deferred.contains { $0.contains("\\\(mod.id) ") }
            let state: String
            if seen {
                state = mod.enabled ? "✅ loaded" : "⚠️ loaded, although off"
            } else if !mod.enabled {
                state = "➖ off"
            } else {
                state = loads.isEmpty || handedOff ? "❔ unknown" : "❌ not seen loading"
            }
            lines.append("\(mod.fileName): \(state)")
        }
        return lines.joined(separator: "\n")
    }
}

/// A click-through panel toggled by Fn+F2 (or Control+Option+M), even while the game has focus.
@MainActor
final class ModHUD {
    static let shared = ModHUD()
    private var panel: NSPanel?
    private var content: (() -> String)?
    private var isAllowed: (() -> Bool)?
    private var hotKey: EventHotKeyRef?
    private var fKeyHotKey: EventHotKeyRef?

    private static func carbonKeyCode(for key: String) -> UInt32 {
        switch key.lowercased() {
        case "f1": return UInt32(kVK_F1)
        case "f2": return UInt32(kVK_F2)
        case "f3": return UInt32(kVK_F3)
        case "f4": return UInt32(kVK_F4)
        case "f5": return UInt32(kVK_F5)
        case "f6": return UInt32(kVK_F6)
        case "f7": return UInt32(kVK_F7)
        case "f8": return UInt32(kVK_F8)
        case "f9": return UInt32(kVK_F9)
        case "f10": return UInt32(kVK_F10)
        case "f11": return UInt32(kVK_F11)
        case "f12": return UInt32(kVK_F12)
        default: return UInt32(kVK_F2)
        }
    }

    func register(_ content: @escaping () -> String, hudKey: String = "f2", isAllowed: (@escaping () -> Bool) = { true }) {
        self.content = content
        self.isAllowed = isAllowed
        guard hotKey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { ModHUD.shared.toggle() } }
            return noErr
        }, 1, &spec, nil, nil)
        let id1 = EventHotKeyID(signature: OSType(0x4C4D4844), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey), id1,
                            GetApplicationEventTarget(), 0, &hotKey)
        let id2 = EventHotKeyID(signature: OSType(0x4C4D4844), id: 2)
        RegisterEventHotKey(Self.carbonKeyCode(for: hudKey), 0, id2,
                            GetApplicationEventTarget(), 0, &fKeyHotKey)
    }

    func updateHudKey(_ hudKey: String) {
        if let old = fKeyHotKey {
            UnregisterEventHotKey(old)
            fKeyHotKey = nil
        }
        let id2 = EventHotKeyID(signature: OSType(0x4C4D4844), id: 2)
        RegisterEventHotKey(Self.carbonKeyCode(for: hudKey), 0, id2,
                            GetApplicationEventTarget(), 0, &fKeyHotKey)
    }

    func toggle() {
        if let open = panel {
            open.orderOut(nil)
            panel = nil
            return
        }
        // Only open when Leonida itself launched the active game.
        if let isAllowed, !isAllowed() {
            return
        }
        let text = content?() ?? "No mods loaded."
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .monospacedSystemFont(ofSize: 13.5, weight: .medium)
        label.textColor = .white
        label.preferredMaxLayoutWidth = 520
        let size = label.sizeThatFits(NSSize(width: 520, height: 2000))
        let box = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 36, height: size.height + 32))
        label.frame = NSRect(x: 18, y: 16, width: size.width, height: size.height)
        box.addSubview(label)
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.84).cgColor
        box.layer?.cornerRadius = 14
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let new = NSPanel(contentRect: box.frame, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        new.isOpaque = false
        new.backgroundColor = .clear
        new.level = .screenSaver
        new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        new.hidesOnDeactivate = false
        new.ignoresMouseEvents = true
        new.isReleasedWhenClosed = false
        new.contentView = box
        if let screen = NSScreen.main {
            new.setFrameTopLeftPoint(NSPoint(x: screen.frame.minX + 24, y: screen.frame.maxY - 48))
        }
        new.orderFrontRegardless()
        panel = new
    }
}

// MARK: - Game detection

extension ModStore {
    /// Checks every 5 seconds whether the game's process exists, however it was started.
    func watchGame() {
        Task { [weak self] in
            while !Task.isCancelled {
                guard let exe = self?.gameExePath else { return }
                let name = URL(fileURLWithPath: exe).lastPathComponent.lowercased()
                let running = await Task.detached(priority: .utility) { Self.processExists(name) }.value
                // Publish only changes, to avoid redrawing the window while playing.
                if self?.gameRunning != running { self?.gameRunning = running }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    nonisolated static func processExists(_ exeName: String) -> Bool {
        guard exeName.hasSuffix(".exe") else { return false }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axww", "-o", "command="]
        let out = Pipe()
        proc.standardOutput = out
        do { try proc.run() } catch { return false }
        // Read before waiting, so a long process list cannot fill the pipe and hang.
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(decoding: data, as: UTF8.self).lowercased()
            .split(separator: "\n")
            // The launch script has the game path in its arguments but is not the game.
            .contains { $0.contains(exeName) && !$0.contains(".sh ") }
    }

    /// Checks whether the installed ARM64 Wine build includes the exact current
    /// `tools/macos/patches-wine12/*.patch` set (matching build-wine-arm64.sh's SHA-256 stamp).
    nonisolated static func arm64WinePatchStatus(at root: URL) -> (needsRebuild: Bool, canRebuild: Bool, reason: String) {
        let fm = FileManager.default
        let w12Dir = root.appendingPathComponent("tools/macos/patches-wine12")
        let buildScript = root.appendingPathComponent("tools/macos/build-wine-arm64.sh")
        let localSrc = root.appendingPathComponent("target/wine-arm64-src")
        let cachedSrc = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/winmac-macos-arm64/target/wine-arm64-src")
        let srcDir = fm.fileExists(atPath: localSrc.path) ? localSrc : cachedSrc
        let canRebuild = fm.fileExists(atPath: buildScript.path) && fm.fileExists(atPath: srcDir.path)

        let patchFiles = ((try? fm.contentsOfDirectory(at: w12Dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "patch" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        let requiredNames = [
            "wine-ntdll-arm64ec-xstate-bounds.patch",
            "wine-ntdll-arm64ec-rtliseccode-bounds.patch",
        ]
        let names = Set(patchFiles.map(\.lastPathComponent))
        if !requiredNames.allSatisfy({ names.contains($0) }) {
            return (true, canRebuild, "Leonida's ARM64EC ntdll unwind patches aren't installed in tools/macos/patches-wine12/ yet.")
        }

        let stampURL = srcDir.appendingPathComponent(".winmac-patches-sha")
        guard fm.fileExists(atPath: stampURL.path),
              let stamp = (try? String(contentsOf: stampURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
              !stamp.isEmpty else {
            return (true, canRebuild, "No compiled patch stamp found for ARM64 Wine (prebuilt wine-arm64 may lack the ntdll unwind patches).")
        }

        var hasher = SHA256()
        for url in patchFiles {
            if let data = try? Data(contentsOf: url) {
                hasher.update(data: data)
            }
        }
        let expected = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        if stamp != expected {
            return (true, canRebuild, "tools/macos/patches-wine12/*.patch changed since ARM64 Wine was last built.")
        }
        return (false, canRebuild, "")
    }

    /// Rebuilds ARM64 Wine (`ntdll.dll` + unwind patches) using WinMac's own `build-wine-arm64.sh`.
    func rebuildArm64Wine(at root: URL) {
        let script = root.appendingPathComponent("tools/macos/build-wine-arm64.sh")
        guard FileManager.default.fileExists(atPath: script.path) else {
            statusMessage = "Missing tools/macos/build-wine-arm64.sh in WinMac folder."
            return
        }
        guard !isAutoRepatching else { return }
        isAutoRepatching = true
        statusMessage = "Rebuilding ARM64 Wine with ntdll unwind patches (this takes a few minutes)…"

        Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = [script.path]
            p.currentDirectoryURL = root
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.cargo/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            p.environment = env
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            var exitCode: Int32 = -1
            var tail = ""
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                exitCode = p.terminationStatus
                let out = String(decoding: data, as: UTF8.self)
                tail = String(out.suffix(160)).trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                tail = error.localizedDescription
            }
            let finalExitCode = exitCode
            let finalTail = tail
            await MainActor.run {
                self.isAutoRepatching = false
                if finalExitCode == 0 {
                    self.statusMessage = "ARM64 Wine rebuilt with unwind patches — safe to launch CrossArch."
                } else {
                    self.statusMessage = "ARM64 Wine rebuild failed (\(finalExitCode)): \(finalTail)"
                }
            }
        }
    }
}
