import AppKit
import SwiftUI

enum SupportedModCategory: String, CaseIterable, Identifiable {
    case all = "All"
    case modMenus = "Mod Menus"
    case homeCars = "Homes & Cars"
    case qol = "QOL"
    case graphics = "Graphics"
    case dependencies = "Dependencies"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .modMenus: return "slider.horizontal.3"
        case .homeCars: return "house.and.flag"
        case .qol: return "sparkles"
        case .graphics: return "paintbrush"
        case .dependencies: return "shippingbox"
        }
    }
}

struct SupportedModEntry: Identifiable {
    let id: String
    let name: String
    let category: SupportedModCategory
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
    @AppStorage("supportedCategory") private var selectedCategoryRaw = SupportedModCategory.all.rawValue
    @State private var query = ""

    private var selectedCategory: SupportedModCategory {
        get { SupportedModCategory(rawValue: selectedCategoryRaw) ?? .all }
        nonmutating set { selectedCategoryRaw = newValue.rawValue }
    }

    private func count(for category: SupportedModCategory) -> Int {
        let base = category == .all ? Self.catalog : Self.catalog.filter { $0.category == category }
        return installedOnly ? base.filter { installState(for: $0).label != "Not Installed" }.count : base.count
    }

    private var selectedEntry: SupportedModEntry? {
        visibleMods.first { $0.id == expandedID } ?? visibleMods.first
    }

    private var visibleMods: [SupportedModEntry] {
        Self.catalog.filter { entry in
            let matchesCat = selectedCategory == .all || entry.category == selectedCategory
            let matchesQuery = query.isEmpty || ([entry.name, entry.summary, entry.badge, entry.category.rawValue] + entry.files)
                .contains { $0.localizedCaseInsensitiveContains(query) }
            let matchesInstalled = !installedOnly || installState(for: entry).label != "Not Installed"
            return matchesCat && matchesQuery && matchesInstalled
        }
    }

    private let rpcDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/WinMac/gta6-discord-rpc")
    private let rpcPlist = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/com.winmac.gta6-discord-rpc.plist")

    static let catalog: [SupportedModEntry] = [
        // MARK: Mod Menus
        SupportedModEntry(
            id: "kerosene",
            name: "Kerosene Trainer",
            category: .modMenus,
            files: ["kerosene.asi"],
            badge: "ViceHook Host",
            badgeColor: .green,
            mode: "Single-Player Trainer",
            hotkeys: "In-Game Menu (via ViceHook overlay)",
            summary: "Full trainer with weapon spawning, wardrobe, themes, restricted area toggles, and persistent options running through ViceHook’s VISE ABI host.",
            notes: "Pairs with ViceHook.dll and SDL3.dll for controller input. Lightest standalone trainer setup.",
            githubRepo: "ACDevkit/Kerosene",
            githubURL: "https://github.com/ACDevkit/Kerosene",
            assetKeywords: ["victory", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "vicelua",
            name: "ViceLua",
            category: .modMenus,
            files: ["vicelua.asi"],
            badge: "Lua Scripting",
            badgeColor: .blue,
            mode: "Single-Player / Scripts",
            hotkeys: "In-Game Menu",
            summary: "Lua scripting runtime and menu host for quick-action scripts, position probes, native invocation, and trainer options.",
            notes: "Disable if running heavy co-op stacks on 16 GB Macs to keep RAM usage low.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["vicelua", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "vise-menu",
            name: "VISE Menu",
            category: .modMenus,
            files: ["vise-menu.asi"],
            badge: "VISE Plugin",
            badgeColor: .purple,
            mode: "In-Game Mod Menu",
            hotkeys: "In-Game Menu",
            summary: "Official VISE menu overlay plugin for managing VISE-hosted plugins and Luau scripts.",
            notes: "Requires vise_core.dll and vise_game_image_bridge.dll under CrossArch.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["vise-menu", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "4playerscoop",
            name: "4PlayersCoop (Same Screen)",
            category: .modMenus,
            files: ["story_probe.asi"],
            badge: "Built-In · Metal UI",
            badgeColor: .green,
            mode: "Local Co-op",
            hotkeys: "F9 (Native Metal Overlay) · Ctrl+1..9/0/Q/E/R",
            summary: "Local same-screen co-op supporting Jason + Lucia with independent controller routing and Leonida’s native Metal overlay.",
            notes: "Bundled and isolated automatically when launching from the Same Screen tab so solo Story Mode stays clean.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: []
        ),

        // MARK: Homes & Cars
        SupportedModEntry(
            id: "homestead",
            name: "Homestead",
            category: .homeCars,
            files: ["homestead.dll"],
            badge: "Properties & Interiors",
            badgeColor: .teal,
            mode: "Single-Player",
            hotkeys: "In-Game Property Menu",
            summary: "Buy, customize, furnish, and park vehicles at homes and lots with persistent listings, doors, designs, coats, and presets.",
            notes: "Uses furnishings.tsv, lots.tsv, doors.tsv, parking.tsv, and listings.tsv inside mods/. Enable Non-D3DMetal Mod Overlay Bridge in Performance if its D3D12 menu is blank.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["homestead", "zip", "dll"]
        ),
        SupportedModEntry(
            id: "better-speedometer",
            name: "Better Speedometer",
            category: .homeCars,
            files: ["betterspeedometer.asi"],
            badge: "Vehicles HUD",
            badgeColor: .mint,
            mode: "Single-Player",
            hotkeys: "Automatic while driving",
            summary: "Clean upgraded on-screen vehicle speedometer and driving telemetry overlay.",
            notes: "Use either Better Speedometer or standard Speedometer (not both at once).",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["betterspeedometer", "speedometer", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "speedometer",
            name: "Speedometer",
            category: .homeCars,
            files: ["speedometer.asi"],
            badge: "Vehicles HUD",
            badgeColor: .mint,
            mode: "Single-Player",
            hotkeys: "Automatic while driving",
            summary: "Lightweight configurable vehicle speedometer driven by Speedometer.ini.",
            notes: "Great low-overhead HUD option for driving.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["speedometer", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "car-labels",
            name: "Car Labels",
            category: .homeCars,
            files: ["carlabels.asi"],
            badge: "VISE Plugin · Cars",
            badgeColor: .cyan,
            mode: "Single-Player",
            hotkeys: "Automatic near vehicles",
            summary: "Displays clean model names and labels above nearby vehicles.",
            notes: "Install inside mods/plugins/. Requires vise_core.dll + vise_game_image_bridge.dll.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["carlabels", "zip", "asi"]
        ),

        // MARK: QOL
        SupportedModEntry(
            id: "wavestar-radio",
            name: "Wavestar Radio (vi_radio)",
            category: .qol,
            files: ["vi_radio.asi"],
            badge: "ViceHook · Rosetta",
            badgeColor: .orange,
            mode: "Custom In-Game Radio",
            hotkeys: "Radio Wheel (In-Game)",
            summary: "Adds custom streaming stations (Spotify, Apple Music, Deezer, Spotifast) to the in-game radio wheel via ViceHook.",
            notes: "Leonida writes a macOS-safe vi_radio.toml (auto_update = false) to avoid winhttp.dll/secur32.dll crashes. Use Rosetta 2 and Leonida’s built-in macOS Radio controls for live playback.",
            githubRepo: "c4k3ss/GTA-VI-Spotify-Radio",
            githubURL: "https://github.com/c4k3ss/GTA-VI-Spotify-Radio",
            assetKeywords: ["vi_radio", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "vi-radio-mac-sync",
            name: "VI Radio Mac Sync",
            category: .qol,
            files: ["vi_radio_mac_sync.asi"],
            badge: "macOS Companion",
            badgeColor: .orange,
            mode: "Radio Sync Bridge",
            hotkeys: "Automatic with Wavestar Radio",
            summary: "Bridges macOS Now Playing metadata and playback state to Wavestar Radio via vi_radio_mac_nowplaying.json and vi_radio_mac_state.json.",
            notes: "Replaces Windows-only GSMTC media APIs that do not exist in Wine.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["vi_radio_mac_sync", "asi"]
        ),
        SupportedModEntry(
            id: "discord-rpc",
            name: "Discord Rich Presence (vi_rpc)",
            category: .qol,
            files: ["vi_rpc.asi"],
            badge: "Discord RPC",
            badgeColor: .indigo,
            mode: "Presence Bridge",
            hotkeys: "Automatic",
            summary: "Shows live game location, character (Jason/Lucia), and current radio station inside Discord.",
            notes: "Can run through Leonida’s local macOS RPC bridge even without enabling the full VISE plugin stack.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["vi_rpc", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "brutal-fistfights",
            name: "Brutal Fistfights VI",
            category: .qol,
            files: ["brutalfistfightsvi.asi"],
            badge: "Combat QOL",
            badgeColor: .red,
            mode: "Single-Player",
            hotkeys: "Automatic in melee",
            summary: "Rebalances melee combat pacing and impact feel, configurable via BrutalFistfightsVI.ini.",
            notes: "Drop-in ASI plugin with low CPU/memory overhead.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["brutalfistfights", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "gore-vi",
            name: "Gore VI",
            category: .qol,
            files: ["gorevi.asi"],
            badge: "Combat QOL",
            badgeColor: .red,
            mode: "Single-Player",
            hotkeys: "Automatic",
            summary: "Lightweight combat effects plugin configured via GoreVI.ini.",
            notes: "Drop-in ASI plugin with a small memory footprint.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["gorevi", "zip", "asi"]
        ),

        // MARK: Graphics
        SupportedModEntry(
            id: "color-changer",
            name: "Color Changer / Color Grading Mod",
            category: .graphics,
            files: ["colorchanger.asi"],
            badge: "Visuals · Color",
            badgeColor: .pink,
            mode: "Graphics Mod",
            hotkeys: "In-Game Hotkey / INI",
            summary: "Adjusts scene color grading, tint, saturation, and contrast directly in-game.",
            notes: "Drop the ASI/INI into mods/. Avoid D3D12-hooked ReShade builds on native Metal.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["color", "lut", "zip", "asi"]
        ),

        // MARK: Dependencies
        SupportedModEntry(
            id: "vicehook",
            name: "ViceHook",
            category: .dependencies,
            files: ["vicehook.dll"],
            badge: "Core Host",
            badgeColor: .green,
            mode: "Dependency / Loader",
            hotkeys: "N/A",
            summary: "Core ABI host required by Kerosene Trainer, Wavestar Radio, and ViceHook-compatible ASI mods.",
            notes: "Recommended as part of the minimal Story Mode stack alongside Kerosene.asi.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["vicehook", "zip", "dll"]
        ),
        SupportedModEntry(
            id: "vise-core",
            name: "VISE Core + CrossArch Bridge",
            category: .dependencies,
            files: ["vise_core.dll", "vise_game_image_bridge.dll"],
            badge: "Core Host · CrossArch",
            badgeColor: .purple,
            mode: "Dependency / Loader",
            hotkeys: "N/A",
            summary: "Core runtime for VISE plugins (`mods/plugins/vise-*.asi`, Car Labels, Vice Dealerships). Bundled bridge fixes CrossArch image discovery on WinMac v0.1.22+.",
            notes: "Leonida automatically installs vise_game_image_bridge.dll beside vise_core.dll to prevent `0xc0000005` crashes under CrossArch.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["vise", "zip", "dll"]
        ),
        SupportedModEntry(
            id: "vise-luau",
            name: "VISE Luau",
            category: .dependencies,
            files: ["vise-luau.asi"],
            badge: "VISE Dependency",
            badgeColor: .purple,
            mode: "Script Runtime",
            hotkeys: "N/A",
            summary: "Luau script engine plugin for VISE-based scripts such as Homestead and Discord RPC helpers.",
            notes: "Install inside mods/plugins/. Requires vise_core.dll.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["vise-luau", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "vise-companions",
            name: "VISE MNK / Textures / VFS",
            category: .dependencies,
            files: ["vise-mnk.asi", "vise-textures.asi", "vise-vfs.asi"],
            badge: "VISE Plugins",
            badgeColor: .purple,
            mode: "Dependency Suite",
            hotkeys: "N/A",
            summary: "Supporting VISE plugins for mouse/keyboard input helpers, custom texture hooks, and virtual file overrides.",
            notes: "Only enable the ones your active mods require on 16 GB Macs.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["vise", "zip", "asi"]
        ),
        SupportedModEntry(
            id: "sixm",
            name: "SixM Multiplayer Runtime",
            category: .dependencies,
            files: ["sixm.dll", "sixm_host.dll"],
            badge: "Online Only",
            badgeColor: .orange,
            mode: "Multiplayer Runtime",
            hotkeys: "Managed by Online tab",
            summary: "Multiplayer client and host DLLs for online sessions. Automatically parked during solo Story Mode launches.",
            notes: "Keep disabled in Story Mode to prevent CPU/RAM spikes and collisions with ViceHook/VISE.",
            githubRepo: nil,
            githubURL: nil,
            assetKeywords: ["sixm", "zip", "dll"]
        ),
        SupportedModEntry(
            id: "padbridge-xinput",
            name: "Padbridge XInput Bridge",
            category: .dependencies,
            files: ["xinput1_4.dll", "xinput1_3.dll", "xinput9_1_0.dll"],
            badge: "Controller Bridge",
            badgeColor: .green,
            mode: "USB Controller Dependency",
            hotkeys: "Auto-starts in Same Screen",
            summary: "Ultra-low-latency UDP XInput bridge for wired Xbox GIP & Xbox 360/XInput controllers (PowerA, PDP, Razer, GameSir, 8BitDo, Logitech).",
            notes: "Bundled inside Leonida (Padbridge v2.1) with dynamic endpoint discovery, hot-plug reconnect, and rumble control.",
            githubRepo: "maxzlikescode/padbridge",
            githubURL: "https://github.com/maxzlikescode/padbridge",
            assetKeywords: ["xinput", "dll", "zip"]
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Supported Mods",
                subtitle: "Almost every mod is supported except for D3D12 mods. Featured integrations for WinMac v\(store.appVersion)."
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

                // Category filter chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SupportedModCategory.allCases) { category in
                            let active = selectedCategory == category
                            let c = count(for: category)
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    selectedCategory = category
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: category.icon)
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(category.rawValue)
                                        .font(.caption.weight(active ? .semibold : .medium))
                                    Text("\(c)")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(active ? Color.primary.opacity(0.85) : Color.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            Capsule().fill(active ? Color.white.opacity(0.18) : Color.primary.opacity(0.06))
                                        )
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(active ? Theme.accent.opacity(0.22) : Theme.cardFill)
                                )
                                .overlay(
                                    Capsule().strokeBorder(active ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: 0.75)
                                )
                                .foregroundStyle(active ? .primary : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 1)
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
                                                    Text("\(entry.category.rawValue) · \(entry.badge)")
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
                            StatusBadge(text: entry.category.rawValue, color: .secondary)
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

                factBox("FILES", entry.files.isEmpty ? "Built into WinMac / Leonida" : entry.files.joined(separator: "  ·  "), icon: "doc.on.doc")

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
        if entry.files.isEmpty {
            return ("Built-In / Setup Option", .blue, [])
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
