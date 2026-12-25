import AppKit

/// Script packages (.tar.gz or .zip): Lua/Luau scripts plus an optional Python companion.
@MainActor
enum ScriptPackages {
    private static var running: [URL: Process] = [:]
    private static var watchingQuit = false
    static let companionExited = Notification.Name("LMLCompanionExited")

    /// Copies a package into mods/. Existing files are never overwritten.
    /// The package's own install scripts are never copied or run.
    nonisolated static func install(_ archive: URL, mods: URL, enabled: Bool) throws -> String {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }

        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xf", archive.path, "-C", temp.path]
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }

        // Regular files only, so links inside a package are ignored.
        var files: [String] = []
        let walker = fm.enumerator(atPath: temp.path)
        while let path = walker?.nextObject() as? String {
            // Skip the hidden files macOS adds to zips.
            let parts = path.split(separator: "/")
            if parts.contains("__MACOSX") || parts.last?.hasPrefix("._") == true || parts.last == ".DS_Store" { continue }
            if walker?.fileAttributes?[.type] as? FileAttributeType == .typeRegular { files.append(path) }
        }
        // Packages often wrap everything in one top folder.
        let tops = Set(files.map { String($0.split(separator: "/")[0]) })
        var root = ""
        if tops.count == 1, let top = tops.first, top != "scripts", !files.contains(top) { root = top + "/" }

        let name = archive.lastPathComponent.components(separatedBy: ".")[0]
        let companion = mods.appendingPathComponent("companions/\(name)")
        let hasPython = files.contains { $0.hasSuffix(".py") }
        var added = 0, kept = 0

        for path in files {
            let rel = String(path.dropFirst(root.count))
            let source = temp.appendingPathComponent(path)
            let dest: URL
            if ScriptFiles.isScript(source) {
                let inScripts = rel.hasPrefix("scripts/") ? String(rel.dropFirst(8)) : rel
                if inScripts.contains("/") {
                    dest = mods.appendingPathComponent("scripts/\(inScripts)") // libraries
                } else {
                    let taken = [true, false].contains {
                        fm.fileExists(atPath: ScriptFiles.folder(mods, enabled: $0).appendingPathComponent(inScripts).path)
                    }
                    if taken { kept += 1; continue }
                    dest = ScriptFiles.folder(mods, enabled: enabled).appendingPathComponent(inScripts)
                }
            } else if hasPython && !rel.hasSuffix(".sh") && !rel.hasSuffix(".cmd") {
                dest = companion.appendingPathComponent(rel)
            } else {
                continue
            }
            if fm.fileExists(atPath: dest.path) { kept += 1; continue }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: dest)
            added += 1
        }
        return "Added \(added) files. Left \(kept) existing files unchanged."
    }

    /// Modules that enabled scripts require() but that are not in mods/scripts.
    static func missingLibraries(_ mods: URL) -> [String] {
        let scripts = mods.appendingPathComponent("scripts")
        guard let pattern = try? NSRegularExpression(pattern: #"require\(\s*["']([A-Za-z0-9_]+)["']"#) else { return [] }
        var missing = Set<String>()
        for url in ScriptFiles.list(mods, enabled: true) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let module = String(text[range])
                let found = ["", "lib/"].contains { dir in
                    ["lua", "luau"].contains {
                        FileManager.default.fileExists(atPath: scripts.appendingPathComponent("\(dir)\(module).\($0)").path)
                    }
                }
                if !found { missing.insert(module) }
            }
        }
        return missing.sorted()
    }

    static func companions(_ mods: URL) -> [URL] {
        let dirs = (try? FileManager.default.contentsOfDirectory(
            at: mods.appendingPathComponent("companions"), includingPropertiesForKeys: nil)) ?? []
        return dirs.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("gta6_rpc.py").path) }
    }

    static func isRunning(_ dir: URL) -> Bool { running[dir]?.isRunning == true }

    static func stop(_ dir: URL) {
        running[dir]?.terminationHandler = nil
        running[dir]?.terminate()
        running[dir] = nil
    }

    /// Runs the Discord presence companion through a small macOS adapter.
    static func start(_ dir: URL, mods: URL, gameExe: String) throws {
        if !watchingQuit {
            watchingQuit = true
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                   object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { running.values.forEach { $0.terminate() } }
            }
        }
        let adapter = dir.appendingPathComponent("mac_adapter.py")
        try macAdapter.write(to: adapter, atomically: true, encoding: .utf8)
        let log = dir.appendingPathComponent("companion.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [adapter.path]
        proc.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["LML_STATE"] = mods.appendingPathComponent("scripts/.data/discord_rpc.json").path
        env["LML_GAME"] = URL(fileURLWithPath: gameExe).lastPathComponent
        proc.environment = env
        let handle = try FileHandle(forWritingTo: log)
        proc.standardOutput = handle
        proc.standardError = handle
        proc.terminationHandler = { _ in
            Task { @MainActor in NotificationCenter.default.post(name: companionExited, object: nil) }
        }
        try proc.run()
        running[dir] = proc
    }

    private static let macAdapter = """
# Written by Leonida Mod Loader. gta6_rpc.py itself is not modified.
import json, os, re, subprocess, sys
from pathlib import Path
here = Path(__file__).resolve().parent
sys.path.insert(0, str(here))
import gta6_rpc

def find_running_game(process_names):
    names = [n for n in list(process_names) + [os.environ.get("LML_GAME", "")] if n]
    try:
        out = subprocess.check_output(["/bin/ps", "-axo", "command="], text=True, errors="ignore")
    except (OSError, subprocess.SubprocessError):
        return None, None, [], None
    for line in out.splitlines():
        for name in names:
            if re.search(r"(^|[/\\\\\\\\])" + re.escape(name) + r"($| )", line, re.I):
                return True, None, [], None
    return False, None, [], None

gta6_rpc.find_running_game = find_running_game

mac_config = here / "config.mac.json"
# Keep your edits, but always point at the current game folder.
source = mac_config if mac_config.exists() else here / "config.json"
config = json.loads(source.read_text(encoding="utf-8-sig"))
config.setdefault("paths", {})["vise_json"] = os.environ["LML_STATE"]
mac_config.write_text(json.dumps(config, indent=2), encoding="utf-8")
sys.argv = ["gta6_rpc.py", "--config-file", str(mac_config), "--verbose"]
sys.exit(gta6_rpc.main())
"""
}
