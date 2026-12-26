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
    @AppStorage("supportedExpandedID") private var expandedID = "kerosene"
    @AppStorage("supportedInstalledOnly") private var installedOnly = false
    @State private var query = ""

    private var selectedEntry: SupportedModEntry? {
        visibleMods.first { $0.id == expandedID } ?? visibleMods.first
    }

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
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Supported Mods",
                subtitle: "Verified integrations and dependencies for WinMac v\(store.appVersion)."
            ) {
                Button { store.openModsFolder() } label: { Label("Mods Folder", systemImage: "folder") }
                    .controlSize(.small)
                    .disabled(store.modsDir == nil)
            }

            VStack(alignment: .leading, spacing: 12) {
                InlineNotice("Downloads aren’t malware-checked. Only install from GitHub pages you trust.", tone: .warning)

                if !downloadMessage.isEmpty {
                    InlineNotice(downloadMessage, tone: .info) {
                        Button("Dismiss") { downloadMessage = "" }
                            .controlSize(.mini)
                    }
                }

                // Master–Detail catalog
                HStack(alignment: .top, spacing: 14) {
                    // Left catalog list
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            TextField("Search catalog…", text: $query)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                            Toggle("", isOn: $installedOnly)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .controlSize(.small)
                                .help("Installed only")
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 12)

                        if visibleMods.isEmpty {
                            EmptyStatePanel(
                                icon: "magnifyingglass",
                                title: "No matches",
                                message: "Try clearing search or filter.",
                                minHeight: 160
                            )
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 2) {
                                    ForEach(visibleMods) { entry in
                                        let state = installState(for: entry)
                                        let active = selectedEntry?.id == entry.id
                                        Button {
                                            withAnimation(.easeOut(duration: 0.14)) {
                                                expandedID = entry.id
                                            }
                                        } label: {
                                            HStack(spacing: 10) {
                                                Circle().fill(state.color).frame(width: 7, height: 7)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(entry.name)
                                                        .font(.subheadline.weight(active ? .semibold : .medium))
                                                        .foregroundStyle(.primary)
                                                        .lineLimit(1)
                                                    Text(entry.badge)
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                                Spacer()
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 8)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(active ? Theme.accent.opacity(0.14) : Color.clear)
                                            )
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .modifier(SubtleHoverRow(cornerRadius: 8))
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.bottom, 10)
                            }
                        }
                    }
                    .frame(width: 248)
                    .background(Theme.cardFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))

                    // Right detail pane
                    if let entry = selectedEntry {
                        supportedDetailPane(entry)
                            .id(entry.id)
                            .transition(.opacity)
                    } else {
                        EmptyStatePanel(
                            icon: "checkmark.seal",
                            title: "Select an integration",
                            message: "Pick a supported mod from the list to view details, hotkeys, and downloads."
                        )
                        .background(Theme.cardFill)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .padding(24)
        }
        .onAppear { refreshRPCStatus() }
    }

    private func supportedDetailPane(_ entry: SupportedModEntry) -> some View {
        let state = installState(for: entry)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(entry.name)
                                .font(.title3.weight(.bold))
                            StatusBadge(text: entry.badge, color: entry.badgeColor)
                        }
                        HStack(spacing: 6) {
                            Circle().fill(state.color).frame(width: 7, height: 7)
                            Text(state.label)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !state.mods.isEmpty {
                        let allEnabled = state.mods.allSatisfy(\.enabled)
                        Button(allEnabled ? "Disable" : "Enable") {
                            for m in state.mods where m.enabled == allEnabled { store.toggleMod(m) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(allEnabled ? .secondary : Theme.accent)
                        .controlSize(.small)
                    } else if entry.id == "discord-rpc" && rpcInstalled {
                        Button(rpcRunning ? "Restart RPC" : "Start RPC") { restartRPCBridge() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    } else if entry.githubRepo != nil {
                        downloadButton(entry, "Download")
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }

                if !state.mods.isEmpty {
                    ForEach(Self.dependencies[entry.id] ?? [], id: \.self) { requirementWarning($0) }
                }

                if entry.id == "sixm" {
                    InlineNotice("Live in-app monitor is disabled until a future update.", tone: .warning)
                }

                Text(entry.summary)
                    .font(.callout)
                    .foregroundStyle(.primary.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)

                // Structured facts grid
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    factBox("MODE", entry.mode, icon: "gamecontroller")
                    factBox("HOTKEYS", entry.hotkeys, icon: "keyboard")
                }

                factBox("FILES", entry.files.joined(separator: "  ·  "), icon: "doc.on.doc")

                VStack(alignment: .leading, spacing: 4) {
                    Text("NOTES")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(entry.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider().opacity(0.6)

                HStack(spacing: 10) {
                    if let urlString = entry.githubURL, let url = URL(string: urlString) {
                        Button("View on GitHub") { NSWorkspace.shared.open(url) }
                            .controlSize(.small)
                    }
                    if entry.githubRepo != nil && (!state.mods.isEmpty || (rpcInstalled && entry.id == "discord-rpc")) {
                        downloadButton(entry, "Download Latest")
                            .controlSize(.small)
                    }
                    if entry.id == "discord-rpc" && rpcInstalled {
                        Button("Bridge Folder") { NSWorkspace.shared.open(rpcDir) }
                            .controlSize(.small)
                    }
                    Spacer()
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    private func factBox(_ label: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(label, systemImage: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.weight(.medium))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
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
        return SectionSurface(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { expandedID = open ? "" : entry.id }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .rotationEffect(.degrees(open ? 90 : 0))
                                .foregroundStyle(.secondary)
                                .frame(width: 12)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(entry.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    StatusBadge(text: entry.badge, color: entry.badgeColor)
                                }
                                HStack(spacing: 5) {
                                    Circle().fill(state.color).frame(width: 6, height: 6)
                                    Text(state.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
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
                        .controlSize(.small)
                    } else if entry.id == "discord-rpc" && rpcInstalled {
                        Button(rpcRunning ? "Restart RPC" : "Start RPC") { restartRPCBridge() }
                            .controlSize(.small)
                    } else if entry.githubRepo != nil {
                        downloadButton(entry, "Download")
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }

                if !state.mods.isEmpty {
                    ForEach(Self.dependencies[entry.id] ?? [], id: \.self) { requirementWarning($0) }
                }

                if open {
                    Divider().opacity(0.6)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.summary)
                            .font(.caption)
                            .foregroundStyle(.primary.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Mode: \(entry.mode)  ·  Keys: \(entry.hotkeys)\nFiles: \(entry.files.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Text(entry.notes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if entry.id == "sixm" {
                            StatusBadge(text: "Live monitor disabled until a future update", color: .orange)
                        }
                        HStack(spacing: 8) {
                            if let urlString = entry.githubURL, let url = URL(string: urlString) {
                                Button("View on GitHub") { NSWorkspace.shared.open(url) }
                                    .controlSize(.small)
                            }
                            if entry.githubRepo != nil && (!state.mods.isEmpty || rpcInstalled && entry.id == "discord-rpc") {
                                downloadButton(entry, "Download Latest")
                                    .controlSize(.small)
                            }
                            if entry.id == "discord-rpc" && rpcInstalled {
                                Button("Bridge Folder") { NSWorkspace.shared.open(rpcDir) }
                                    .controlSize(.small)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .transition(.opacity)
                }
            }
        }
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
