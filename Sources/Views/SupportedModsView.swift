import AppKit
import SwiftUI

struct SupportedModEntry: Identifiable {
    let id: String
    let name: String
    let files: [String]
    let badge: String
    let badgeColor: Color
    let mode: String
    let hotkeys: String
    let summary: String
    let notes: String
    let githubRepo: String?
    let githubURL: String?
    let assetKeywords: [String]
}

struct SupportedModsView: View {
    @ObservedObject var store: ModStore
    @State private var downloadingID: String?
    @State private var downloadMessage: String = ""
    @State private var rpcInstalled: Bool = false
    @State private var rpcRunning: Bool = false

    private let rpcDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/WinMac/gta6-discord-rpc")
    private let rpcPlist = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/com.winmac.gta6-discord-rpc.plist")

    static let catalog: [SupportedModEntry] = [
        SupportedModEntry(
            id: "discord-rpc",
            name: "Game Discord Rich Presence",
            files: ["vise-luau.asi", "discord_rpc.luau", "gta6_rpc.py"],
            badge: "macOS Bridge",
            badgeColor: .indigo,
            mode: "Discord Status & Telemetry",
            hotkeys: "Auto-runs via LaunchAgent",
            summary: "Shows your exact map region, vehicle, character, wanted stars, and live radio track + progress bar on Discord using a native macOS Python bridge and vise-luau.asi.",
            notes: "Requires Discord open. Uses ~/Library/Application Support/WinMac/gta6-discord-rpc/ and writes live telemetry to mods/scripts/.data/discord_rpc.json.",
            githubRepo: "michaelpopi1/GTA-VI-Rich-Presence",
            githubURL: "https://github.com/michaelpopi1/GTA-VI-Rich-Presence",
            assetKeywords: ["linux", "tar.gz", "zip"]
        ),
        SupportedModEntry(
            id: "kerosene",
            name: "Kerosene Trainer",
            files: ["kerosene.asi"],
            badge: "ViceHook Host",
            badgeColor: .green,
            mode: "Single-Player Trainer",
            hotkeys: "In-Game Menu (via ViceHook overlay)",
            summary: "Full trainer with weapon spawning, wardrobe, themes, restricted area toggles, and persistent options running through ViceHook’s VISE ABI host.",
            notes: "Pairs with ViceHook.dll and SDL3.dll for controller input.",
            githubRepo: "ACDevkit/Kerosene",
            githubURL: "https://github.com/ACDevkit/Kerosene",
            assetKeywords: ["zip", "asi"]
        ),
        SupportedModEntry(
            id: "vinco",
            name: "VINCO / ViceHook Mod Menu",
            files: ["vicehook.dll", "vicemenu.asi"],
            badge: "WinMac-Native Host",
            badgeColor: .blue,
            mode: "Single-Player (Partial Online)",
            hotkeys: "Fn+F4 Menu · ` Console · Insert Reload",
            summary: "ViceHook.dll hosts VISE ABI 1.8 plugins and Lua mods with a GDI + software overlay fallback so menus work cleanly under Wine without Direct2D DC failures.",
            notes: "Supports .asi plugins, console commands, and live reload.",
            githubRepo: "BattleOnTheRock/VINCO",
            githubURL: "https://github.com/BattleOnTheRock/VINCO",
            assetKeywords: ["win64", "zip"]
        ),
        SupportedModEntry(
            id: "vicehook",
            name: "ViceHook Script Host",
            files: ["vicehook.dll"],
            badge: "Core Host · ABI 1.8",
            badgeColor: .cyan,
            mode: "Plugin & Console Host",
            hotkeys: "` Console · Insert Reload",
            summary: "Core hook and VISE ABI compatibility host that loads .asi plugins, exposes the interactive console, and runs script ticks on the game’s script thread.",
            notes: "Required for Kerosene.asi, BrutalFistfightsVI.asi, GoreVI.asi, and vise-luau.asi.",
            githubRepo: "0x000NULL/vicehook",
            githubURL: "https://github.com/0x000NULL/vicehook",
            assetKeywords: ["zip", "dll"]
        ),
        SupportedModEntry(
            id: "vise",
            name: "VISE Script Extender",
            files: ["vise_core.dll", "vise-luau.asi"],
            badge: "Luau Runtime",
            badgeColor: .purple,
            mode: "Luau Scripts & Extensions",
            hotkeys: "Fn+F4 Menu · Insert Overlay",
            summary: "Script extender and Luau runtime used by mods like Game Discord Rich Presence. vise-luau.asi also loads standalone under ViceHook’s VISE ABI 1.8 host.",
            notes: "Keep helper libraries in mods/scripts/lib/ so Luau require() calls resolve cleanly.",
            githubRepo: "letilav0/VISE",
            githubURL: "https://github.com/letilav0/VISE",
            assetKeywords: ["runner-bundle", "windows-x64", "zip"]
        ),
        SupportedModEntry(
            id: "sixm",
            name: "SixM Multiplayer",
            files: ["sixm_host.dll", "sixm.dll"],
            badge: "Metal Bridge",
            badgeColor: .green,
            mode: "Online / Free Roam",
            hotkeys: "Fn+F8 Menu · Fn+F9 Console · Ctrl+Shift+F8 Release",
            summary: "Online multiplayer client wired straight into WinMac’s native Metal overlay with positioned panels, alpha transparency, and live mirroring in this app.",
            notes: "Close the menu with Fn+F8 when loading in so WASD and item controls work normally.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: []
        ),
        SupportedModEntry(
            id: "gta6master",
            name: "Overlay Trainer",
            files: ["gta6master.dll"],
            badge: "IPC Deferred",
            badgeColor: .green,
            mode: "Single-Player & Online",
            hotkeys: "Trainer Window (F-key / focus capture)",
            summary: "Deferred overlay trainer that waits for the game window before launching its IPC menu and automatically holds game input while focused.",
            notes: "Works standalone or alongside SixM.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: []
        ),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Officially Supported Mods")
                            .font(.title2.weight(.semibold))
                        Text("Tested on WinMac’s native Metal backend, with GitHub links and instant downloads.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        store.openModsFolder()
                    } label: {
                        Label("Open Mods Folder", systemImage: "folder")
                    }
                    .controlSize(.small)
                    .disabled(store.modsDir == nil)
                }

                Label("Use these mods at your own risk, and only if you trust the GitHub pages they come from. Downloads are not checked for malware.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))

                if !downloadMessage.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(.tint)
                        Text(downloadMessage)
                            .font(.caption)
                        Spacer()
                        Button("Dismiss") {
                            downloadMessage = ""
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.10)))
                }

                ForEach(Self.catalog) { entry in
                    supportedCard(entry)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Adding other Windows mods")
                        .font(.subheadline.weight(.semibold))
                    Text("Drop any .zip, .dll, or .asi into the Mods page. The analyzer checks x64 architecture, DirectX/WebView2 dependencies, host bridges, and safety before installing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            }
            .padding(16)
        }
        .onAppear {
            refreshRPCStatus()
        }
    }

    private func installState(for entry: SupportedModEntry) -> (label: String, color: Color, mods: [InstalledMod]) {
        if entry.id == "discord-rpc" {
            let hasScript = store.modsDir.map {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent("scripts/discord_rpc.luau").path)
            } ?? false
            let hasLuau = store.installedMods.contains { $0.id == "vise-luau.asi" && $0.enabled }
            if rpcInstalled && rpcRunning && hasScript && hasLuau {
                return ("Active (Bridge Running)", .green, [])
            }
            if rpcInstalled && hasScript {
                return ("Installed (Bridge Stopped)", .orange, [])
            }
            if hasScript {
                return ("Script Only (Bridge Missing)", .orange, [])
            }
            return ("Not Installed", .secondary, [])
        }
        let matched = store.installedMods.filter { entry.files.contains($0.id) }
        if matched.isEmpty {
            return ("Not Installed", .secondary, [])
        }
        if matched.allSatisfy(\.enabled) {
            return ("Installed & Active", .green, matched)
        }
        if matched.contains(where: \.enabled) {
            return ("Partially Enabled", .orange, matched)
        }
        return ("Installed (Disabled)", .orange, matched)
    }

    private func supportedCard(_ entry: SupportedModEntry) -> some View {
        let state = installState(for: entry)
        let isDownloading = downloadingID == entry.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(entry.name)
                            .font(.headline)
                        pill(entry.badge, entry.badgeColor)
                        pill(state.label, state.color)
                    }
                    Text("\(entry.mode)  ·  \(entry.hotkeys)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    if entry.id == "discord-rpc" && rpcInstalled {
                        Button(rpcRunning ? "Restart RPC" : "Start RPC") {
                            restartRPCBridge()
                        }
                        .controlSize(.small)
                        Button {
                            NSWorkspace.shared.open(rpcDir)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .controlSize(.small)
                        .help("Open Discord RPC bridge folder")
                    }
                    if let urlString = entry.githubURL, let url = URL(string: urlString) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("GitHub", systemImage: "arrow.up.right.square")
                        }
                        .controlSize(.small)
                        .help("Open \(urlString)")
                    }
                    if entry.githubRepo != nil {
                        Button {
                            downloadLatestRelease(for: entry)
                        } label: {
                            if isDownloading {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 14, height: 14)
                            } else {
                                Label("Download", systemImage: "arrow.down.circle")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(downloadingID != nil)
                    }
                    if !state.mods.isEmpty {
                        let allEnabled = state.mods.allSatisfy(\.enabled)
                        Button(allEnabled ? "Disable" : "Enable") {
                            for m in state.mods where m.enabled == allEnabled {
                                store.toggleMod(m)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }

            Text(entry.summary)
                .font(.subheadline)

            HStack(spacing: 6) {
                ForEach(entry.files, id: \.self) { fname in
                    Text(fname)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.14)))
                }
                Spacer()
            }

            Text(entry.notes)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
    }

    private func pill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }

    private func refreshRPCStatus() {
        let scriptPath = rpcDir.appendingPathComponent("gta6_rpc.py").path
        rpcInstalled = FileManager.default.fileExists(atPath: scriptPath)
        guard rpcInstalled else {
            rpcRunning = false
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = ["list", "com.winmac.gta6-discord-rpc"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            rpcRunning = (proc.terminationStatus == 0)
        } catch {
            rpcRunning = false
        }
    }

    private func restartRPCBridge() {
        guard FileManager.default.fileExists(atPath: rpcPlist.path) else {
            downloadMessage = "Discord RPC LaunchAgent plist not found at \(rpcPlist.path)"
            return
        }
        let unload = Process()
        unload.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        unload.arguments = ["unload", rpcPlist.path]
        try? unload.run()
        unload.waitUntilExit()

        let load = Process()
        load.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        load.arguments = ["load", "-w", rpcPlist.path]
        try? load.run()
        load.waitUntilExit()

        downloadMessage = "Restarted game Discord RPC bridge."
        refreshRPCStatus()
    }

    private func downloadLatestRelease(for entry: SupportedModEntry) {
        guard let repo = entry.githubRepo,
              let apiURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            return
        }
        downloadingID = entry.id
        downloadMessage = "Checking latest release for \(entry.name)…"

        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("LeonidaModLoader", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { data, _, err in
            if let err = err {
                DispatchQueue.main.async {
                    downloadingID = nil
                    downloadMessage = "Failed to fetch release info for \(entry.name): \(err.localizedDescription)"
                }
                return
            }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let assets = json["assets"] as? [[String: Any]] else {
                DispatchQueue.main.async {
                    downloadingID = nil
                    downloadMessage = "No downloadable release assets found for \(entry.name) — opening GitHub."
                    if let urlStr = entry.githubURL, let url = URL(string: urlStr) {
                        NSWorkspace.shared.open(url)
                    }
                }
                return
            }

            let preferred = pickBestAsset(from: assets, keywords: entry.assetKeywords)
            guard let asset = preferred,
                  let urlStr = asset["browser_download_url"] as? String,
                  let fileName = asset["name"] as? String,
                  let dlURL = URL(string: urlStr) else {
                DispatchQueue.main.async {
                    downloadingID = nil
                    downloadMessage = "Could not pick a release archive for \(entry.name) — opening GitHub."
                    if let urlStr = entry.githubURL, let url = URL(string: urlStr) {
                        NSWorkspace.shared.open(url)
                    }
                }
                return
            }

            DispatchQueue.main.async {
                downloadMessage = "Downloading \(fileName)…"
            }

            let dlTask = URLSession.shared.downloadTask(with: dlURL) { tmpURL, _, dlErr in
                // Hash now: the temporary file only lasts until this handler returns.
                let expected = (asset["digest"] as? String)?.replacingOccurrences(of: "sha256:", with: "")
                let actual = tmpURL.flatMap { FileHash.sha256($0) }
                DispatchQueue.main.async {
                    downloadingID = nil
                    if let dlErr = dlErr {
                        downloadMessage = "Download failed for \(fileName): \(dlErr.localizedDescription)"
                        return
                    }
                    guard let tmpURL = tmpURL else {
                        downloadMessage = "Download returned no file for \(fileName)."
                        return
                    }
                    if let expected, let actual, expected.lowercased() != actual {
                        downloadMessage = "Checksum mismatch for \(fileName). The file was not saved."
                        return
                    }
                    let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                        ?? FileManager.default.temporaryDirectory
                    let dest = downloadsDir.appendingPathComponent(fileName)
                    do {
                        if FileManager.default.fileExists(atPath: dest.path) {
                            try FileManager.default.removeItem(at: dest)
                        }
                        try FileManager.default.moveItem(at: tmpURL, to: dest)
                        downloadMessage = "Saved \(fileName) to Downloads."
                        if dest.pathExtension.lowercased() == "zip" || dest.pathExtension.lowercased() == "dll" || dest.pathExtension.lowercased() == "asi" {
                            store.inspect(url: dest)
                        } else {
                            NSWorkspace.shared.activateFileViewerSelecting([dest])
                        }
                    } catch {
                        downloadMessage = "Downloaded \(fileName), but could not move to Downloads: \(error.localizedDescription)"
                    }
                }
            }
            dlTask.resume()
        }.resume()
    }

    private func pickBestAsset(from assets: [[String: Any]], keywords: [String]) -> [String: Any]? {
        for kw in keywords {
            if let hit = assets.first(where: {
                guard let name = ($0["name"] as? String)?.lowercased() else { return false }
                return name.contains(kw) && !name.contains("sha256")
            }) {
                return hit
            }
        }
        return assets.first(where: {
            guard let name = ($0["name"] as? String)?.lowercased() else { return false }
            return name.hasSuffix(".zip") || name.hasSuffix(".tar.gz") || name.hasSuffix(".asi") || name.hasSuffix(".dll")
        })
    }
}
