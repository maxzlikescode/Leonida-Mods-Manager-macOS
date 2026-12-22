import AppKit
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
    @Published var keybinds: ModKeybindConfig = ModKeybindConfig()

    var modsDir: URL? {
        guard !gameDirPath.isEmpty else { return nil }
        return URL(fileURLWithPath: gameDirPath).appendingPathComponent("mods", isDirectory: true)
    }

    init() {
        detectRepoRoot()
        detectGamePath()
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
        // 1. Read saved WinMac.app preferences
        if let defaults = UserDefaults(suiteName: "com.sahib453.winmac.launcher"),
           let data = defaults.data(forKey: "settings"),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let exe = json["exe"] as? String, !exe.isEmpty {
                gameExePath = exe
                gameDirPath = (json["folder"] as? String) ?? URL(fileURLWithPath: exe).deletingLastPathComponent().path
                return
            }
            if let folder = json["folder"] as? String, !folder.isEmpty {
                gameDirPath = folder
                return
            }
        }
        // 2. Fallback to saved mod loader preference
        if let saved = UserDefaults.standard.string(forKey: "gameDirPath"), !saved.isEmpty {
            gameDirPath = saved
            gameExePath = UserDefaults.standard.string(forKey: "gameExePath") ?? ""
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
                } else {
                    gameExePath = url.path
                    gameDirPath = url.deletingLastPathComponent().path
                }
                UserDefaults.standard.set(gameDirPath, forKey: "gameDirPath")
                UserDefaults.standard.set(gameExePath, forKey: "gameExePath")
                refresh()
            }
        }
    }

    func refresh() {
        guard let dir = modsDir else {
            installedMods = []
            hasOverrideFolder = false
            return
        }
        let fm = FileManager.default
        hasOverrideFolder = fm.fileExists(atPath: dir.appendingPathComponent("override").path)
        let disabled = readDisabledSet(in: dir)

        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else {
            installedMods = []
            return
        }
        var mods: [InstalledMod] = []
        for url in entries {
            let ext = url.pathExtension.lowercased()
            guard ext == "dll" || ext == "asi" else { continue }
            let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard vals?.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            let lower = name.lowercased()
            let size = Int64(vals?.fileSize ?? 0)
            let tag: String
            if lower == "sixm_host.dll" {
                tag = "Host Bridge"
            } else if lower == "sixm.dll" {
                tag = "SixM Client"
            } else if lower == "vicehook.dll" {
                tag = "ASI Host"
            } else if lower.contains("gta6master") {
                tag = "Overlay Trainer"
            } else if ext == "asi" {
                tag = "ASI Plugin"
            } else {
                tag = "DLL Plugin"
            }
            mods.append(InstalledMod(
                id: lower,
                fileName: name,
                url: url,
                size: size,
                enabled: !disabled.contains(lower),
                tag: tag
            ))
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

    func cancelPending() {
        if let staging = pendingReport?.stagingDir {
            try? FileManager.default.removeItem(at: staging)
        }
        pendingReport = nil
        statusMessage = "Cancelled. Nothing was added."
    }

    func installPending() {
        guard let report = pendingReport else { return }
        guard let targetDir = modsDir else {
            statusMessage = "Please select your game folder first."
            return
        }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            var installedCount = 0
            for item in report.installableFiles {
                guard let rel = item.installTarget, !rel.isEmpty else { continue }
                let dest = targetDir.appendingPathComponent(rel)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                try fm.copyItem(at: item.sourceURL, to: dest)
                installedCount += 1
            }
            if let staging = report.stagingDir {
                try? fm.removeItem(at: staging)
            }
            pendingReport = nil
            refresh()
            statusMessage = "Added \(installedCount) file(s) from \(report.displayName)."
        } catch {
            statusMessage = "Install failed: \(error.localizedDescription)"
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
        writeDisabledSet(disabled, in: dir)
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

    func switchToSinglePlayerVINCO() {
        guard let dir = modsDir else { return }
        var disabled = readDisabledSet(in: dir)
        disabled.insert("sixm_host.dll")
        disabled.insert("sixm.dll")
        disabled.remove("vicehook.dll")
        disabled.remove("vicemenu.asi")
        writeDisabledSet(disabled, in: dir)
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
        writeDisabledSet(disabled, in: dir)
        refresh()
        statusMessage = "Switched to Multiplayer (ViceHook/VINCO disabled, SixM enabled)."
    }

    func setAllModsEnabled(_ enabled: Bool) {
        guard let dir = modsDir else { return }
        let disabled: Set<String> = enabled ? [] : Set(installedMods.map(\.id))
        writeDisabledSet(disabled, in: dir)
        refresh()
        statusMessage = enabled ? "Enabled all \(installedMods.count) mods." : "Disabled all \(installedMods.count) mods."
    }

    func removeMod(_ mod: InstalledMod) {
        do {
            try FileManager.default.removeItem(at: mod.url)
            if let dir = modsDir {
                var disabled = readDisabledSet(in: dir)
                if disabled.remove(mod.id) != nil {
                    writeDisabledSet(disabled, in: dir)
                }
            }
            refresh()
            statusMessage = "Removed \(mod.fileName)."
        } catch {
            statusMessage = "Could not remove \(mod.fileName): \(error.localizedDescription)"
        }
    }

    func openModsFolder() {
        guard let dir = modsDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func launchGameWithMods() {
        guard let root = repoRoot else {
            statusMessage = "Could not locate WinMac repo root next to this app."
            return
        }
        guard !gameExePath.isEmpty, FileManager.default.fileExists(atPath: gameExePath) else {
            statusMessage = "Select your game executable first."
            return
        }
        isLaunching = true
        statusMessage = "Launching game with WinMac mods..."

        let launcher = root.appendingPathComponent("tools/macos/repro-native.sh")
        var env = ProcessInfo.processInfo.environment
        env["WINMAC_MODS"] = "1"
        env["WINMAC_PREWARM"] = "auto"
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
                    } else if k != "WINMAC_PREWARM" {
                        env[k] = v
                    }
                }
            }
            if let extra = json["extra"] as? [String: String] {
                for (k, v) in extra { env[k] = v }
            }
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = [launcher.path, gameExePath]
        proc.currentDirectoryURL = root
        proc.environment = env
        // Capture stdout/stderr so black screens, shader compilation, and mod errors are always inspectable.
        let logsDir = root.appendingPathComponent("bench-logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let logURL = logsDir.appendingPathComponent("mod-loader-last.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let fh = try? FileHandle(forWritingTo: logURL) {
            proc.standardOutput = fh
            proc.standardError = fh
        }
        proc.terminationHandler = { [weak self] p in
            Task { @MainActor in
                self?.isLaunching = false
                self?.statusMessage = "Game exited (code \(p.terminationStatus)). Log: bench-logs/mod-loader-last.log"
            }
        }
        do {
            try proc.run()
        } catch {
            isLaunching = false
            statusMessage = "Launch failed: \(error.localizedDescription)"
        }
    }

    private func loadOrderURL(in dir: URL) -> URL {
        dir.appendingPathComponent("loadorder.txt")
    }

    private func readDisabledSet(in dir: URL) -> Set<String> {
        let url = loadOrderURL(in: dir)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out = Set<String>()
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("-") || line.hasPrefix("!") {
                let name = line.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
                if !name.isEmpty && name != "*" && name != "all" {
                    out.insert(name)
                }
            }
        }
        return out
    }

    private func writeDisabledSet(_ disabled: Set<String>, in dir: URL) {
        let url = loadOrderURL(in: dir)
        var lines: [String] = []
        if let existing = try? String(contentsOf: url, encoding: .utf8) {
            for raw in existing.components(separatedBy: .newlines) {
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("-") || trimmed.hasPrefix("!") {
                    let name = trimmed.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
                    if name == "*" || name == "all" {
                        lines.append(raw)
                    }
                    // drop old disabled entries; we re-emit active set below
                } else if !trimmed.isEmpty {
                    lines.append(raw)
                }
            }
        } else {
            lines.append("# Managed by Leonida Mod Loader")
        }
        for name in disabled.sorted() {
            lines.append("-\(name)")
        }
        let content = lines.joined(separator: "\n") + "\n"
        try? content.write(to: url, atomically: true, encoding: .utf8)
    }
}
