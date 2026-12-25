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
    /// When set, only a file whose name matches is downloaded.
    var assetPattern: String? = nil
}

struct SupportedModsView: View {
    @ObservedObject var store: ModStore
    @State private var downloadingID: String?
    @State private var downloadMessage: String = ""
    @State private var rpcInstalled: Bool = false
    @State private var rpcRunning: Bool = false
    @AppStorage("supportedExpandedID") private var expandedID = ""
    @AppStorage("supportedInstalledOnly") private var installedOnly = false
    @State private var query = ""

    private var visibleMods: [SupportedModEntry] {
        Self.catalog.filter { entry in
            let matches = query.isEmpty || ([entry.name, entry.summary] + entry.files)
                .contains { $0.localizedCaseInsensitiveContains(query) }
            return matches && (!installedOnly || installState(for: entry).label != "Not Installed")
        }
    }

    private let rpcDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/WinMac/gta6-discord-rpc")
    private let rpcPlist = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/com.winmac.gta6-discord-rpc.plist")

    static let catalog: [SupportedModEntry] = [
        SupportedModEntry(
            id: "discord-rpc",
            name: "Game Discord Rich Presence",
            files: ["vise-luau.asi", "discord_rpc.lua", "gta6_rpc.py"],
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
            assetKeywords: ["victory", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "vinco",
            name: "VINCO / ViceHook Mod Menu",
            files: ["vicehook.dll", "vicemenu.asi"],
            badge: "Menu may not draw",
            badgeColor: .orange,
            mode: "Single-Player (Partial Online)",
            hotkeys: "Fn+F4 Menu · ` Console · Insert Reload",
            summary: "ViceHook.dll hosts VISE ABI 1.8 plugins and Lua mods. Its menu is drawn with Direct2D, which may not work under WinMac: the menu may not appear, and black screens have been reported.",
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
            assetKeywords: [],
            assetPattern: #"^ViceHook-[0-9.]+-windows-x64\.zip$"#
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
            assetKeywords: [],
            assetPattern: #"^VISE-Runner-Bundle-.*windows-x64\.zip$"#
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
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Supported Mods").font(.title2.weight(.bold))
                    Text("v\(store.appVersion)").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button { store.openModsFolder() } label: { Label("Mods Folder", systemImage: "folder") }
                        .disabled(store.modsDir == nil)
                }

                Label("Downloads aren’t malware-checked. Only install from GitHub pages you trust.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)

                if !downloadMessage.isEmpty {
                    HStack {
                        Text(downloadMessage).font(.callout)
                        Spacer()
                        Button("Dismiss") { downloadMessage = "" }.buttonStyle(.borderless)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.10)))
                }

                HStack(spacing: 16) {
                    TextField("Search mods", text: $query)
                        .textFieldStyle(.roundedBorder)
                    Toggle("Installed only", isOn: $installedOnly)
                }

                LazyVStack(spacing: 12) {
                    ForEach(visibleMods) { supportedCard($0) }
                }
                if visibleMods.isEmpty {
                    Text("No mods match.").foregroundStyle(.secondary)
                }

                Text("Other mods: drop a .zip, .dll or .asi into the Mods page.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .onAppear { refreshRPCStatus() }
    }

    private func installState(for entry: SupportedModEntry) -> (label: String, color: Color, mods: [InstalledMod]) {
        if entry.id == "discord-rpc" {
            let hasScript = store.modsDir.map {
                RichPresence.findScript(in: $0)?.enabled == true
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
        let open = expandedID == entry.id
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expandedID = open ? "" : entry.id }
                } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.name).font(.title3.weight(.semibold))
                            HStack(spacing: 6) {
                                Circle().fill(state.color).frame(width: 7, height: 7)
                                Text(state.label).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !state.mods.isEmpty {
                    let allEnabled = state.mods.allSatisfy(\.enabled)
                    Button(allEnabled ? "Disable" : "Enable") {
                        for m in state.mods where m.enabled == allEnabled { store.toggleMod(m) }
                    }
                } else if entry.id == "discord-rpc" && rpcInstalled {
                    Button(rpcRunning ? "Restart RPC" : "Start RPC") { restartRPCBridge() }
                } else if entry.githubRepo != nil {
                    downloadButton(entry, "Download").buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)

            if !state.mods.isEmpty {
                ForEach(Self.dependencies[entry.id] ?? [], id: \.self) { requirementWarning($0) }
            }

            if open {
                Divider()
                Text(entry.summary).font(.body).lineSpacing(3)
                Text("\(entry.badge)  ·  \(entry.mode)\nKeys: \(entry.hotkeys)\nFiles: \(entry.files.joined(separator: ", "))")
                    .font(.callout)
                    .lineSpacing(5)
                    .textSelection(.enabled)
                Text(entry.notes).font(.callout).foregroundStyle(.secondary)
                if entry.id == "sixm" {
                    pill("Live monitor disabled until a future update", .orange)
                }
                HStack(spacing: 10) {
                    if let urlString = entry.githubURL, let url = URL(string: urlString) {
                        Button("View on GitHub") { NSWorkspace.shared.open(url) }
                    }
                    if entry.githubRepo != nil && (!state.mods.isEmpty || rpcInstalled && entry.id == "discord-rpc") {
                        downloadButton(entry, "Download Latest")
                    }
                    if entry.id == "discord-rpc" && rpcInstalled {
                        Button("Bridge Folder") { NSWorkspace.shared.open(rpcDir) }
                    }
                }
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.cardFill))
    }

    /// Warns when an installed mod's requirement is missing or switched off.
    @ViewBuilder
    private func requirementWarning(_ id: String) -> some View {
        if let needed = Self.catalog.first(where: { $0.id == id }) {
            let found = store.installedMods.filter { needed.files.contains($0.id) }
            let missing = !store.hasModFiles(needed.files)
            let off = !found.isEmpty && !found.contains(where: \.enabled)
            if missing || off {
                HStack {
                    Label("Won’t load: \(needed.name) is \(missing ? "not installed" : "disabled").", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    if missing {
                        Button("Install") {
                            if let mods = store.modsDir, BundledDependencies.install(needed.id, into: mods) {
                                store.refresh()
                                return
                            }
                            downloadingID = needed.id
                            Task { @MainActor in
                                defer { downloadingID = nil }
                                _ = await fetch(needed, provides: needed.files)
                            }
                        }
                        .disabled(downloadingID != nil)
                    } else {
                        Button("Enable") { for m in found { store.toggleMod(m) } }
                    }
                }
            }
        }
    }

    private func downloadButton(_ entry: SupportedModEntry, _ title: String) -> some View {
        Button(downloadingID == entry.id ? "Downloading…" : title) { downloadLatestRelease(for: entry) }
            .disabled(downloadingID != nil)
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

    /// Catalog entries that each mod needs.
    private static let dependencies: [String: [String]] = [
        "kerosene": ["vicehook"],
        "discord-rpc": ["vise"],
    ]

    private func downloadLatestRelease(for entry: SupportedModEntry) {
        downloadingID = entry.id
        Task { @MainActor in
            defer { downloadingID = nil }
            guard await fetch(entry, provides: []) else { return }
            for id in Self.dependencies[entry.id] ?? [] {
            if let mods = store.modsDir, BundledDependencies.install(id, into: mods) { store.refresh(); continue }
                guard let needed = Self.catalog.first(where: { $0.id == id }),
                      !store.hasModFiles(needed.files) else { continue }
                guard await fetch(needed, provides: needed.files) else { return }
            }
        }
    }

    /// Downloads the newest release of one mod. Returns false if nothing was saved.
    @MainActor
    private func fetch(_ entry: SupportedModEntry, provides: [String]) async -> Bool {
        guard let repo = entry.githubRepo,
              let api = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=10") else { return false }
        downloadMessage = "Checking latest release for \(entry.name)…"
        var request = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LeonidaModLoader", forHTTPHeaderField: "User-Agent")
        do {
            let (data, apiResponse) = try await URLSession.shared.data(for: request)
            let status = (apiResponse as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                downloadMessage = status == 403 || status == 429
                    ? "GitHub is limiting requests. Try \(entry.name) again later."
                    : "GitHub returned HTTP \(status) for \(entry.name)."
                return false
            }
            // Newest first. Pre-releases count, since several mods only publish those.
            let releases = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? [])
                .filter { $0["draft"] as? Bool != true }
            // The newest release that has a file we can use.
            let found = releases.lazy.compactMap { release -> [String: Any]? in
                let assets = release["assets"] as? [[String: Any]] ?? []
                guard let pattern = entry.assetPattern else {
                    return pickBestAsset(from: assets, keywords: entry.assetKeywords)
                }
                return assets.first {
                    ($0["name"] as? String)?.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
                }
            }.first
            guard let asset = found,
                  let link = asset["browser_download_url"] as? String,
                  let name = asset["name"] as? String,
                  let url = URL(string: link) else {
                downloadMessage = "No download found for \(entry.name). Opening GitHub."
                if let page = entry.githubURL, let pageURL = URL(string: page) {
                    NSWorkspace.shared.open(pageURL)
                }
                return false
            }
            downloadMessage = "Downloading \(name)…"
            let (temp, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                downloadMessage = "Download failed for \(name)."
                return false
            }
            if let digest = asset["digest"] as? String,
               FileHash.sha256(temp) != digest.replacingOccurrences(of: "sha256:", with: "").lowercased() {
                downloadMessage = "Checksum mismatch for \(name). The file was not saved."
                return false
            }
            let fm = FileManager.default
            let folder = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            // Prefixed so two mods with the same asset name cannot overwrite each other.
            var dest = folder.appendingPathComponent("\(entry.id)-\(name)")
            var number = 2
            while fm.fileExists(atPath: dest.path) {
                dest = folder.appendingPathComponent("\(entry.id)-\(number)-\(name)")
                number += 1
            }
            try fm.moveItem(at: temp, to: dest)
            downloadMessage = "Saved \(dest.lastPathComponent) to Downloads."
            if ["zip", "dll", "asi"].contains(dest.pathExtension.lowercased()) {
                store.queueInspect(url: dest, provides: provides)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            }
            return true
        } catch {
            downloadMessage = "Download failed for \(entry.name): \(error.localizedDescription)"
            return false
        }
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
