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
    let engineDownloadURL: URL?
    let publishedAt: String
}

/// Bridges URLSessionDownloadDelegate callbacks into async/await with live byte progress.
private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: (Int64, Int64) -> Void
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var movedFileURL: URL?

    init(onProgress: @escaping (Int64, Int64) -> Void) {
        self.onProgress = onProgress
    }

    func download(request: URLRequest) async throws -> (URL, URLResponse) {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 30
            cfg.timeoutIntervalForResource = 300
            let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Move to a temp location we own before URLSession deletes `location` upon return.
        let fm = FileManager.default
        let safeTemp = fm.temporaryDirectory.appendingPathComponent("lml-dl-\(UUID().uuidString).zip")
        do {
            try fm.moveItem(at: location, to: safeTemp)
            self.movedFileURL = safeTemp
        } catch {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer {
            session.finishTasksAndInvalidate()
        }
        guard let cont = continuation else { return }
        continuation = nil

        if let error {
            cont.resume(throwing: error)
            return
        }
        guard let fileURL = movedFileURL, let response = task.response else {
            cont.resume(throwing: NSError(domain: "WinMacUpdate", code: -1, userInfo: [NSLocalizedDescriptionKey: "Download finished without a file."]))
            return
        }
        cont.resume(returning: (fileURL, response))
    }
}

/// Checks for upstream WinMac releases without overwriting the user's checkout automatically.
/// When the user chooses to install, shows a live progress bar, backs up patched files,
/// downloads the WinMac source zipball (never `crossover-sources-*.tar.gz`), overlays files
/// safely, and triggers `store.checkAndAutoRepatchWinMac()` so patches are preserved.
@MainActor
final class WinMacUpdateChecker: ObservableObject {
    static let shared = WinMacUpdateChecker()

    @Published var availableUpdate: WinMacUpdateInfo?
    @Published var installedVersion: String = "Unknown"
    @Published var isChecking: Bool = false
    @Published var isInstalling: Bool = false
    @Published var statusMessage: String = ""
    @Published var showPrompt: Bool = false

    // Live progress overlay state
    @Published var showProgressOverlay: Bool = false
    @Published var progressValue: Double = 0 // 0.0 ... 1.0
    @Published var progressIndeterminate: Bool = false
    @Published var progressStage: String = ""
    @Published var progressDetail: String = ""
    @Published var progressError: String? = nil
    @Published var progressFinished: Bool = false

    @AppStorage("winmacSkippedUpdateTag") private var skippedTag: String = ""
    @AppStorage("winmacAutoCheckUpdates") var autoCheckEnabled: Bool = true

    private var installTask: Task<Void, Never>?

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
        req.timeoutInterval = 10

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

            // ALWAYS prefer the WinMac source zipball — never accidentally grab
            // `crossover-sources-*.tar.gz` (~149 MB Wine source) or `.sha256` files!
            var dlURL: URL?
            var dlName: String?
            if let zipStr = json["zipball_url"] as? String, let zipURL = URL(string: zipStr) {
                dlURL = zipURL
                dlName = "WinMac-\(tag)-source.zip"
            }

            // Also capture the matching prebuilt engine tarball so `winmac.exe` stays
            // ABI-compatible with the rebuilt Metal bridge (prevents white-screen ABI mismatch).
            var engineURL: URL?
            if let assets = json["assets"] as? [[String: Any]] {
                for asset in assets {
                    guard let aName = asset["name"] as? String,
                          aName.hasPrefix("WinMac-engine-"),
                          aName.hasSuffix(".tar.xz"),
                          let urlStr = asset["browser_download_url"] as? String,
                          let url = URL(string: urlStr) else { continue }
                    engineURL = url
                    break
                }
            }

            guard isRemoteNewer(remoteTag: tag, localVersion: installedVersion) else {
                availableUpdate = nil
                if manual { statusMessage = "WinMac is up to date (\(installedVersion))." }
                return
            }

            let info = WinMacUpdateInfo(
                tag: tag, name: name, notes: body, htmlURL: htmlURL,
                downloadURL: dlURL, downloadName: dlName,
                engineDownloadURL: engineURL, publishedAt: published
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

    func dismissOverlay() {
        showProgressOverlay = false
        progressError = nil
        progressFinished = false
    }

    func cancelInstall() {
        installTask?.cancel()
        installTask = nil
        isInstalling = false
        progressError = "Update cancelled."
        progressStage = "Cancelled"
        progressDetail = "Your existing WinMac files were not modified."
    }

    /// Backs up current patched files, updates a git checkout (if applicable) or downloads
    /// the source zipball with a live progress bar, and reapplies all Leonida patches.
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
        showProgressOverlay = true
        progressFinished = false
        progressError = nil
        progressIndeterminate = true
        progressValue = 0.05
        progressStage = "Backing up Leonida patches…"
        progressDetail = "Saving current Metal bridge headers"

        // 1. Back up currently patched WinMac files so nothing is ever lost.
        let backupURL = backupPatchedFiles(root: root, tag: update.tag)
        if let backupURL {
            statusMessage = "Backed up patches to \(backupURL.lastPathComponent). Updating WinMac…"
        } else {
            statusMessage = "Updating WinMac…"
        }

        let fm = FileManager.default
        let isGitRepo = fm.fileExists(atPath: root.appendingPathComponent(".git").path)

        guard isGitRepo else {
            await downloadExtractAndOverlay(update: update, root: root, backupURL: backupURL, store: store)
            isInstalling = false
            return
        }

        // 2. Pull upstream changes safely via git on a background task.
        progressStage = "Pulling WinMac \(update.tag)…"
        progressDetail = "Running git pull --ff-only"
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
            let err = "Git pull skipped (local edits or conflict). Backup kept safe. \(output.suffix(120))"
            statusMessage = err
            progressError = err
            progressStage = "Update Failed"
            progressIndeterminate = false
            isInstalling = false
            return
        }

        // 3. Immediately reapply bundled Leonida patches & rebuild Metal bridges.
        progressStage = "Reapplying Leonida patches…"
        progressDetail = "Checking headers & Metal bridges"
        progressValue = 0.90
        installedVersion = detectLocalVersion(root: root)
        store.checkAndAutoRepatchWinMac()
        availableUpdate = nil
        skippedTag = ""
        progressValue = 1.0
        progressIndeterminate = false
        progressFinished = true
        progressStage = "WinMac Updated to \(installedVersion)"
        progressDetail = "Leonida patches preserved & reapplied."
        statusMessage = "Updated WinMac to \(installedVersion) and preserved/reapplied Leonida patches!"
        isInstalling = false
    }

    /// Automatically downloads the WinMac source zipball with live byte progress, extracts it,
    /// overlays files into `root` (preserving `winmac.toml`, `bench-logs/`, and Wine prefixes),
    /// and reapplies patches.
    private func downloadExtractAndOverlay(update: WinMacUpdateInfo, root: URL, backupURL: URL?, store: ModStore) async {
        guard let dlURL = update.downloadURL else {
            let msg = "No downloadable source archive found for WinMac \(update.tag)."
            statusMessage = msg
            progressError = msg
            progressStage = "Update Failed"
            progressIndeterminate = false
            return
        }

        progressStage = "Downloading WinMac \(update.tag)…"
        progressDetail = "Connecting to GitHub…"
        progressIndeterminate = true
        progressValue = 0.08
        statusMessage = "Downloading WinMac \(update.tag)…"

        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("lml-winmac-update-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        do {
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            var req = URLRequest(url: dlURL)
            req.setValue("LeonidaModLoader", forHTTPHeaderField: "User-Agent")
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.timeoutInterval = 300

            let delegate = DownloadProgressDelegate { [weak self] written, expected in
                Task { @MainActor in
                    guard let self else { return }
                    let mbWritten = Double(written) / 1_048_576.0
                    if expected > 0 {
                        let frac = min(1.0, max(0.0, Double(written) / Double(expected)))
                        let mbTotal = Double(expected) / 1_048_576.0
                        self.progressIndeterminate = false
                        // Download spans 10% -> 72% of overall progress bar
                        self.progressValue = 0.10 + frac * 0.62
                        self.progressDetail = String(format: "%.1f / %.1f MB (%.0f%%)", mbWritten, mbTotal, frac * 100.0)
                    } else {
                        self.progressIndeterminate = true
                        self.progressDetail = String(format: "%.1f MB downloaded…", mbWritten)
                    }
                }
            }

            let (tmpFile, resp) = try await delegate.download(request: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status) else {
                try? fm.removeItem(at: tmpFile)
                let msg = "Download failed (HTTP \(status)). Your backup is safe."
                statusMessage = msg
                progressError = msg
                progressStage = "Update Failed"
                progressIndeterminate = false
                return
            }

            let fileName = update.downloadName ?? "WinMac-\(update.tag)-source.zip"
            let archiveURL = tempRoot.appendingPathComponent(fileName)
            try fm.moveItem(at: tmpFile, to: archiveURL)

            progressStage = "Extracting WinMac \(update.tag)…"
            progressDetail = "Unpacking source archive"
            progressIndeterminate = true
            progressValue = 0.76
            statusMessage = "Extracting WinMac \(update.tag)…"

            let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

            let (okExtract, extractErr) = await Task.detached { () -> (Bool, String) in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-x", "-k", archiveURL.path, extractDir.path]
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
                let msg = "Extraction failed: \(extractErr.suffix(120))"
                statusMessage = msg
                progressError = msg
                progressStage = "Update Failed"
                progressIndeterminate = false
                return
            }

            // Unwrap single top-level folder (standard GitHub zipball layout).
            let entries = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
            let sourceRoot: URL
            if entries.count == 1,
               (try? entries[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                sourceRoot = entries[0]
            } else {
                sourceRoot = extractDir
            }

            progressStage = "Installing WinMac \(update.tag)…"
            progressDetail = "Updating files while preserving config & Wine prefix"
            progressValue = 0.86
            statusMessage = "Installing WinMac \(update.tag) files…"

            let (okSync, syncErr) = await Task.detached { () -> (Bool, String) in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/rsync")
                proc.arguments = [
                    "-a",
                    "--exclude=winmac.toml",
                    "--exclude=bench-logs/",
                    "--exclude=target/",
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
                let msg = "Failed to replace WinMac files: \(syncErr.suffix(120))"
                statusMessage = msg
                progressError = msg
                progressStage = "Update Failed"
                progressIndeterminate = false
                return
            }

            // Update winmac.exe from the matching release engine tarball so the Metal bridge ABI stays in sync.
            if let engineURL = update.engineDownloadURL {
                progressStage = "Updating WinMac engine (\(update.tag))…"
                progressDetail = "Downloading matching winmac.exe to match Metal bridge ABI"
                progressIndeterminate = true
                progressValue = 0.89
                await updateEngineBinary(from: engineURL, root: root, tempRoot: tempRoot)
            }

            progressStage = "Reapplying Leonida patches…"
            progressDetail = "Checking headers & Metal bridges"
            progressValue = 0.94
            installedVersion = update.tag
            store.checkAndAutoRepatchWinMac()
            availableUpdate = nil
            skippedTag = ""

            let note = backupURL != nil ? "Backup saved & patches reapplied." : "Patches reapplied."
            progressValue = 1.0
            progressIndeterminate = false
            progressFinished = true
            progressStage = "WinMac Updated to \(update.tag)"
            progressDetail = note
            statusMessage = "Automatically updated WinMac to \(update.tag) and reapplied Leonida patches!"
        } catch {
            let msg = "Automatic update failed: \(error.localizedDescription)"
            statusMessage = msg
            progressError = msg
            progressStage = "Update Failed"
            progressIndeterminate = false
        }
    }

    /// Downloads the release's `WinMac-engine-*.tar.xz` and replaces only `winmac.exe`
    /// (leaving Wine prefixes and `wine-cx` intact) so it matches the updated Metal bridge ABI.
    private func updateEngineBinary(from url: URL, root: URL, tempRoot: URL) async {
        let fm = FileManager.default
        let archiveURL = tempRoot.appendingPathComponent("engine.tar.xz")
        let extractDir = tempRoot.appendingPathComponent("engine-extract", isDirectory: true)
        var req = URLRequest(url: url)
        req.setValue("LeonidaModLoader", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 300
        guard let (tmpFile, resp) = try? await URLSession.shared.download(for: req),
              let code = (resp as? HTTPURLResponse)?.statusCode, (200...299).contains(code) else {
            return
        }
        try? fm.removeItem(at: archiveURL)
        try? fm.moveItem(at: tmpFile, to: archiveURL)
        try? fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let ok = await Task.detached { () -> Bool in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            proc.arguments = ["-xf", archiveURL.path, "-C", extractDir.path, "target/engine/x86_64-pc-windows-gnullvm/release/winmac.exe"]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            guard (try? proc.run()) != nil else { return false }
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        }.value
        guard ok else { return }

        let extractedExe = extractDir.appendingPathComponent("target/engine/x86_64-pc-windows-gnullvm/release/winmac.exe")
        let destExe = root.appendingPathComponent("target/engine/x86_64-pc-windows-gnullvm/release/winmac.exe")
        guard fm.fileExists(atPath: extractedExe.path) else { return }
        if fm.fileExists(atPath: destExe.path) {
            let bak = destExe.appendingPathExtension("bak")
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: destExe, to: bak)
            try? fm.removeItem(at: destExe)
        }
        try? fm.createDirectory(at: destExe.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.copyItem(at: extractedExe, to: destExe)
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
