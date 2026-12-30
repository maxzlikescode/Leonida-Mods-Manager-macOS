import AppKit
import Foundation
import SwiftUI

struct WinMacUpdateInfo: Identifiable, Equatable {
    var id: String { tag }
    let tag: String
    let name: String
    let notes: String
    let htmlURL: URL
    let downloadURL: URL?
    let downloadName: String?
    let publishedAt: String
}

/// Checks for upstream WinMac releases without overwriting the user's checkout automatically.
/// When the user chooses to install, backs up patched files first and triggers
/// `store.checkAndAutoRepatchWinMac()` so Leonida patches and Metal bridges are preserved.
@MainActor
final class WinMacUpdateChecker: ObservableObject {
    static let shared = WinMacUpdateChecker()

    @Published var availableUpdate: WinMacUpdateInfo?
    @Published var installedVersion: String = "Unknown"
    @Published var isChecking: Bool = false
    @Published var isInstalling: Bool = false
    @Published var statusMessage: String = ""
    @Published var showPrompt: Bool = false

    @AppStorage("winmacSkippedUpdateTag") private var skippedTag: String = ""
    @AppStorage("winmacAutoCheckUpdates") var autoCheckEnabled: Bool = true

    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/sahib453/WinMac/releases/latest")!
    private static let backupFiles = [
        "tools/macos/metal-bridge.sh",
        "tools/metal/bridge/fg-triple.h",
        "tools/metal/bridge/fg-triple-clock.h",
        "tools/metal/bridge/fg-settle-source.h",
        "tools/metal/bridge/fg-overlay.h",
        "tools/metal/bridge/layer-hud.h",
        "tools/metal/bridge/mtl4-fx.h",
        "tools/metal/bridge/wire-overlay.h",
        "tools/metal/bridge/ambient-source.h",
        "tools/metal/bridge/ambient-cache.h",
    ]

    func check(store: ModStore, manual: Bool = false) async {
        guard !isChecking else { return }
        if !manual && !autoCheckEnabled { return }

        isChecking = true
        defer { isChecking = false }

        installedVersion = detectLocalVersion(root: store.repoRoot)

        var req = URLRequest(url: Self.latestReleaseAPI)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("LeonidaModLoader", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 8

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let html = json["html_url"] as? String,
                  let htmlURL = URL(string: html) else {
                if manual { statusMessage = "Could not fetch latest WinMac release." }
                return
            }

            let name = (json["name"] as? String) ?? tag
            let body = (json["body"] as? String) ?? ""
            let published = String(((json["published_at"] as? String) ?? "").prefix(10))

            // Prefer a .zip / .tar.gz release asset, falling back to GitHub's zipball_url.
            var dlURL: URL?
            var dlName: String?
            if let assets = json["assets"] as? [[String: Any]] {
                for asset in assets {
                    guard let aName = asset["name"] as? String,
                          let aURLStr = asset["browser_download_url"] as? String,
                          let aURL = URL(string: aURLStr) else { continue }
                    let lower = aName.lowercased()
                    if lower.hasSuffix(".zip") || lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") {
                        dlURL = aURL
                        dlName = aName
                        break
                    }
                }
            }
            if dlURL == nil, let zipStr = json["zipball_url"] as? String, let zipURL = URL(string: zipStr) {
                dlURL = zipURL
                dlName = "winmac-\(tag).zip"
            }

            guard isRemoteNewer(remoteTag: tag, localVersion: installedVersion) else {
                availableUpdate = nil
                if manual { statusMessage = "WinMac is up to date (\(installedVersion))." }
                return
            }

            let info = WinMacUpdateInfo(
                tag: tag, name: name, notes: body, htmlURL: htmlURL,
                downloadURL: dlURL, downloadName: dlName, publishedAt: published
            )
            availableUpdate = info
            statusMessage = "WinMac update available: \(tag) (installed: \(installedVersion))."

            if manual || skippedTag != tag {
                showPrompt = true
            }
        } catch {
            if manual { statusMessage = "Update check failed: \(error.localizedDescription)" }
        }
    }

    func skipCurrentUpdate() {
        if let tag = availableUpdate?.tag {
            skippedTag = tag
            statusMessage = "Skipped WinMac \(tag). You can check again anytime in Settings."
        }
        showPrompt = false
    }

    /// Backs up current patched files, updates a git checkout (if applicable),
    /// and re-applies all Leonida patches + rebuilds Metal bridges.
    func installUpdateKeepingPatches(store: ModStore) async {
        guard let update = availableUpdate, let root = store.repoRoot else {
            if let url = availableUpdate?.htmlURL {
                NSWorkspace.shared.open(url)
            }
            showPrompt = false
            return
        }

        isInstalling = true
        showPrompt = false
        defer { isInstalling = false }

        // 1. Back up currently patched WinMac files so nothing is ever lost.
        let backupURL = backupPatchedFiles(root: root, tag: update.tag)
        if let backupURL {
            statusMessage = "Backed up patches to \(backupURL.lastPathComponent). Updating WinMac..."
        } else {
            statusMessage = "Updating WinMac..."
        }

        let fm = FileManager.default
        let isGitRepo = fm.fileExists(atPath: root.appendingPathComponent(".git").path)

        guard isGitRepo else {
            await downloadExtractAndOverlay(update: update, root: root, backupURL: backupURL, store: store)
            return
        }

        // 2. Pull upstream changes safely via git on a background task.
        let (ok, output) = await Task.detached { () -> (Bool, String) in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            proc.currentDirectoryURL = root
            proc.arguments = ["pull", "--ff-only"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                return (proc.terminationStatus == 0, String(decoding: data, as: UTF8.self))
            } catch {
                return (false, error.localizedDescription)
            }
        }.value

        guard ok else {
            statusMessage = "Git pull skipped (local edits or conflict). Backup kept safe. Output: \(output.suffix(120))"
            return
        }

        // 3. Immediately reapply bundled Leonida patches & rebuild Metal bridges.
        installedVersion = detectLocalVersion(root: root)
        store.checkAndAutoRepatchWinMac()
        availableUpdate = nil
        skippedTag = ""
        statusMessage = "Updated WinMac to \(installedVersion) and preserved/reapplied Leonida patches!"
    }

    /// Automatically downloads the latest release archive, extracts it, overlays files into
    /// `root` (preserving `winmac.toml`, `bench-logs/`, and Wine prefixes), and reapplies patches.
    private func downloadExtractAndOverlay(update: WinMacUpdateInfo, root: URL, backupURL: URL?, store: ModStore) async {
        guard let dlURL = update.downloadURL else {
            statusMessage = "No downloadable archive found for WinMac \(update.tag)."
            return
        }

        statusMessage = "Downloading WinMac \(update.tag)..."
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("lml-winmac-update-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        do {
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            var req = URLRequest(url: dlURL)
            req.setValue("LeonidaModLoader", forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 180
            let (tmpFile, resp) = try await URLSession.shared.download(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status) else {
                statusMessage = "Download failed (HTTP \(status)). Backup kept safe."
                return
            }

            let fileName = update.downloadName ?? "winmac-\(update.tag).zip"
            let archiveURL = tempRoot.appendingPathComponent(fileName)
            try fm.moveItem(at: tmpFile, to: archiveURL)

            statusMessage = "Extracting WinMac \(update.tag)..."
            let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

            let lower = fileName.lowercased()
            let (okExtract, extractErr) = await Task.detached { () -> (Bool, String) in
                let proc = Process()
                if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") {
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                    proc.arguments = ["-xzf", archiveURL.path, "-C", extractDir.path]
                } else {
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    proc.arguments = ["-x", "-k", archiveURL.path, extractDir.path]
                }
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe
                do {
                    try proc.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    return (proc.terminationStatus == 0, String(decoding: data, as: UTF8.self))
                } catch {
                    return (false, error.localizedDescription)
                }
            }.value

            guard okExtract else {
                statusMessage = "Extraction failed: \(extractErr.suffix(120))"
                return
            }

            // Unwrap single top-level folder (standard GitHub zipball/release layout).
            let entries = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
            let sourceRoot: URL
            if entries.count == 1,
               (try? entries[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                sourceRoot = entries[0]
            } else {
                sourceRoot = extractDir
            }

            statusMessage = "Installing WinMac \(update.tag) files..."
            // rsync safely updates files while preserving user config, logs, and Wine prefixes.
            let (okSync, syncErr) = await Task.detached { () -> (Bool, String) in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/rsync")
                proc.arguments = [
                    "-a",
                    "--exclude=winmac.toml",
                    "--exclude=bench-logs/",
                    "--exclude=target/wineprefix*",
                    "--exclude=.git/",
                    sourceRoot.path + "/",
                    root.path + "/",
                ]
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe
                do {
                    try proc.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    return (proc.terminationStatus == 0, String(decoding: data, as: UTF8.self))
                } catch {
                    return (false, error.localizedDescription)
                }
            }.value

            guard okSync else {
                statusMessage = "Failed to replace WinMac files: \(syncErr.suffix(120))"
                return
            }

            installedVersion = update.tag
            store.checkAndAutoRepatchWinMac()
            availableUpdate = nil
            skippedTag = ""
            let note = backupURL != nil ? " (backup saved)" : ""
            statusMessage = "Automatically updated WinMac to \(update.tag) and reapplied Leonida patches\(note)!"
        } catch {
            statusMessage = "Automatic update failed: \(error.localizedDescription)"
        }
    }

    private func backupPatchedFiles(root: URL, tag: String) -> URL? {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Leonida Mod Loader/WinMacBackup", isDirectory: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let dstRoot = support.appendingPathComponent("\(tag)-\(stamp)", isDirectory: true)
        var copiedAny = false

        for rel in Self.backupFiles {
            let src = root.appendingPathComponent(rel)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = dstRoot.appendingPathComponent(rel)
            do {
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: dst)
                copiedAny = true
            } catch {
                continue
            }
        }
        return copiedAny ? dstRoot : nil
    }

    private func detectLocalVersion(root: URL?) -> String {
        guard let root else { return "Not found" }
        let fm = FileManager.default

        // Try git describe --tags --abbrev=0 first if inside a git repo.
        if fm.fileExists(atPath: root.appendingPathComponent(".git").path) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            proc.currentDirectoryURL = root
            proc.arguments = ["describe", "--tags", "--abbrev=0"]
            let out = Pipe()
            proc.standardOutput = out
            proc.standardError = Pipe()
            if (try? proc.run()) != nil {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                let tag = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if proc.terminationStatus == 0 && !tag.isEmpty {
                    return tag
                }
            }
        }

        // Fallback: workspace version from Cargo.toml
        let cargoPath = root.appendingPathComponent("Cargo.toml")
        if let text = try? String(contentsOf: cargoPath, encoding: .utf8) {
            if let range = text.range(of: #"version\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+[^"]*)""#, options: .regularExpression) {
                let line = String(text[range])
                if let q1 = line.firstIndex(of: "\""), let q2 = line.lastIndex(of: "\""), q1 < q2 {
                    return "v" + String(line[line.index(after: q1)..<q2])
                }
            }
        }
        return "Unknown"
    }

    private func parseSemver(_ text: String) -> [Int]? {
        guard let range = text.range(of: #"\d+(\.\d+)+"#, options: .regularExpression) else { return nil }
        return text[range].split(separator: ".").compactMap { Int($0) }
    }

    private func isRemoteNewer(remoteTag: String, localVersion: String) -> Bool {
        guard let r = parseSemver(remoteTag) else { return false }
        guard let l = parseSemver(localVersion) else { return true }
        let n = max(r.count, l.count)
        let left = l + Array(repeating: 0, count: n - l.count)
        let right = r + Array(repeating: 0, count: n - r.count)
        return left.lexicographicallyPrecedes(right)
    }
}
