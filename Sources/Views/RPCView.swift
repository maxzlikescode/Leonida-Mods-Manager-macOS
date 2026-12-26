import AppKit
import SwiftUI

/// The RPC tab: what your Discord card looks like, and what goes on it.
struct RPCView: View {
    private enum RPCSection: String, CaseIterable, Identifiable {
        case setup = "Setup"
        case story = "Story"
        case world = "World"
        case radio = "Radio"
        case card = "Card"
        var id: String { rawValue }
    }

    @ObservedObject var store: ModStore
    @ObservedObject var rpc: RichPresence
    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var section: RPCSection = .setup
    @State private var scriptState: (url: URL, enabled: Bool)?
    @State private var scriptMessage = ""

    private let groups: [(String, [(String, String)])] = [
        ("Story", [("show_mission", "Mission"), ("show_chapter", "Chapter"), ("show_progress", "Completion %"),
                   ("show_character", "Character name"), ("show_character_icon", "Character badge")]),
        ("World", [("show_location", "Region"), ("show_precise_location", "Exact place"), ("show_activity", "Activity"),
                   ("show_vehicle", "Vehicle"), ("show_wanted", "Wanted stars"), ("show_speed", "Speed"), ("use_mph", "Use MPH"),
                   ("show_clock", "In-game clock"), ("use_12h_clock", "12-hour clock"), ("show_weather", "Weather"),
                   ("show_money", "Money"), ("show_menu_state", "Menus and loading")]),
        ("Radio", [("show_radio", "Station"), ("radio_listening_mode", "“Listening to” card"),
                   ("radio_station_icon", "Station picture"), ("show_song_cover_art", "Song cover art"),
                   ("show_song_button", "Song button")]),
        ("Card", [("show_elapsed", "Timer"), ("show_button_1", "Mod button"), ("show_button_2", "VISE button"),
                  ("use_official_app_id", "Use Discord’s official GTA VI entry")]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Discord RPC",
                subtitle: rpc.live ? "Live from your game · \(rpc.discordStatus)" : "Sample preview · \(rpc.discordStatus)"
            ) {
                Toggle("Show on Discord", isOn: $rpc.enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            HStack(alignment: .top, spacing: 16) {
                // Left column: sticky live Discord preview + quick presets + scene selector
                VStack(alignment: .leading, spacing: 12) {
                    Text("LIVE PREVIEW")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)

                    preview

                    if !rpc.live {
                        HStack(spacing: 8) {
                            Text("Scene")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("Sample Scene", selection: $rpc.scene) {
                                Text("Driving").tag("driving")
                                Text("On foot").tag("on_foot")
                                Text("Mission").tag("mission")
                                Text("Radio").tag("radio")
                                Text("Menu").tag("menu")
                            }
                            .labelsHidden()
                            .controlSize(.small)
                        }
                    }

                    // Compact quick presets right under preview so changes are visible instantly
                    VStack(alignment: .leading, spacing: 6) {
                        Text("QUICK PRESETS")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                        HStack(spacing: 6) {
                            ForEach(["default", "minimal", "max", "streamer"], id: \.self) { name in
                                Button(name.capitalized) {
                                    withAnimation(.easeOut(duration: 0.14)) { rpc.apply(preset: name) }
                                }
                                .controlSize(.small)
                                .frame(maxWidth: .infinity)
                            }
                        }
                        HStack {
                            Button("Reset Settings") {
                                withAnimation(.easeOut(duration: 0.14)) { rpc.settings = [:] }
                            }
                            .buttonStyle(.link)
                            .font(.caption2)
                            Spacer()
                            if rpc.live {
                                StatusBadge(text: "Live Telemetry", color: .green)
                            } else {
                                StatusBadge(text: "Sample Data", color: .secondary)
                            }
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))

                    ForEach(warnings, id: \.self) { msg in
                        InlineNotice(msg, tone: .warning)
                    }

                    Spacer(minLength: 0)

                    Text("Based on earlier GPL-3.0-or-later Rich Presence sources.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(width: 318)

                // Right column: tabbed configurator (eliminates giant vertical Form scroll)
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Section", selection: Binding(
                        get: { section },
                        set: { next in
                            withAnimation(.easeOut(duration: 0.14)) { section = next }
                        }
                    )) {
                        ForEach(RPCSection.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)

                    ScrollView {
                        Group {
                            switch section {
                            case .setup:
                                rpcSetupPane.transition(.opacity)
                            case .story:
                                rpcToggleGrid(groupTitle: "Story Fields", items: groups[0].1).transition(.opacity)
                            case .world:
                                rpcToggleGrid(groupTitle: "World & Telemetry", items: groups[1].1).transition(.opacity)
                            case .radio:
                                rpcToggleGrid(groupTitle: "Radio & Music", items: groups[2].1).transition(.opacity)
                            case .card:
                                rpcToggleGrid(groupTitle: "Discord Card Appearance", items: groups[3].1).transition(.opacity)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(24)
        }
        .onAppear(perform: refreshScriptState)
        .onChange(of: rpc.enabled) {
            if rpc.enabled { ScriptFiles.parkIfMultiplayer(store, joining: false); store.refresh() }
            refreshScriptState()
            redraw()
        }
        .onChange(of: rpc.scene) { redraw() }
        .onChange(of: rpc.preferInGame) { redraw() }
        .onChange(of: rpc.settings as NSDictionary) { redraw() }
    }

    private var rpcSetupPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionSurface(title: "Game Script", systemImage: "scroll") {
                if let mods = store.modsDir {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Enable Discord RPC script (discord_rpc.lua)", isOn: Binding(
                            get: { scriptState?.enabled == true },
                            set: { on in
                                do {
                                    try RichPresence.setScriptEnabled(mods, enabled: on)
                                    scriptMessage = ""
                                    ScriptFiles.installRuntime(mods)
                                } catch {
                                    scriptMessage = "Could not change script: \(error.localizedDescription)"
                                }
                                refreshScriptState()
                                store.refresh()
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)

                        HStack {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(scriptState?.enabled == true ? Color.green : (scriptState == nil ? Color.secondary : Color.orange))
                                    .frame(width: 7, height: 7)
                                Text(scriptStatusText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if scriptState == nil {
                                Button("Install Script") {
                                    RichPresence.installScript(mods, force: true)
                                    ScriptFiles.installRuntime(mods)
                                    refreshScriptState()
                                    store.refresh()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            } else if let url = scriptState?.url {
                                Button("Reveal in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                                .controlSize(.small)
                            }
                        }
                        if !scriptMessage.isEmpty {
                            InlineNotice(scriptMessage, tone: .warning)
                        }
                    }
                } else {
                    Text("Choose your game folder first to manage the Discord RPC script.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            SectionSurface(title: "Card Artwork & Links", systemImage: "photo") {
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Main picture").font(.subheadline.weight(.medium))
                            Text("Default artwork shown on your Discord profile.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: number("icon_option")) {
                            ForEach(Array(["Full Logo", "VI Logo", "Cover Art", "Mono VI", "Region Postcards"].enumerated()), id: \.offset) {
                                Text($0.element).tag($0.offset + 1)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                        .controlSize(.small)
                    }
                    Divider().opacity(0.6)
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Song button opens").font(.subheadline.weight(.medium))
                            Text("Target streaming service when listening to the radio.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: number("song_button_service")) {
                            ForEach(Array(["Spotify", "YouTube Music", "Apple Music", "YouTube", "SoundCloud"].enumerated()), id: \.offset) {
                                Text($0.element).tag($0.offset + 1)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                        .controlSize(.small)
                    }
                    Divider().opacity(0.6)
                    Toggle("Let the in-game menu override these settings", isOn: $rpc.preferInGame)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }

    private func rpcToggleGrid(groupTitle: String, items: [(String, String)]) -> some View {
        SectionSurface(title: groupTitle) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(items, id: \.0) { item in
                    let on = rpc.isOn(item.0)
                    HStack(spacing: 8) {
                        Text(item.1)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(on ? .primary : .secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Toggle(item.1, isOn: Binding(get: { rpc.isOn(item.0) }, set: { rpc.settings[item.0] = $0 }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(on ? Theme.accent.opacity(0.08) : Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(on ? Theme.accent.opacity(0.28) : Theme.border, lineWidth: 0.75)
                    )
                }
            }
        }
    }

    private func refreshScriptState() {
        scriptState = store.modsDir.flatMap { RichPresence.findScript(in: $0) }
    }

    private var scriptStatusText: String {
        guard let scriptState else { return "Not installed yet." }
        let name = scriptState.url.path.contains("/lml_rpc/") ? "lml_rpc/main.lua" : scriptState.url.lastPathComponent
        return scriptState.enabled
            ? "\(name) is active in mods/scripts/."
            : "\(name) is disabled in mods/scripts-off/."
    }

    private func redraw() { Task { await rpc.tick(store) } }

    private func number(_ key: String) -> Binding<Int> {
        Binding(get: { rpc.number(key) }, set: { rpc.settings[key] = $0 })
    }

    private var warnings: [String] {
        var out: [String] = rpc.problem.isEmpty ? [] : [rpc.problem]
        guard rpc.enabled, let mods = store.modsDir else {
            if store.modsDir == nil { out.append("Choose your game first.") }
            return out
        }
        if let scriptState, !scriptState.enabled {
            out.append("\(scriptState.url.lastPathComponent) is turned off. Enable it in Game Script above.")
        } else if scriptState == nil, rpc.enabled {
            out.append("Discord RPC script is not installed yet. Click Install Script above.")
        }
        if store.installedMods.contains(where: { $0.id == "vise_core.dll" && !$0.enabled }) {
            out.append("VISE is turned off in Mods, so the game sends no details.")
        }
        if BundledDependencies.viseRemoved(mods) { out.append("VISE was removed. Add it back so the game can send details.") }
        return out
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let card = rpc.card {
                Text(card.type == 2 ? "LISTENING TO \(card.details)" : "PLAYING GRAND THEFT AUTO VI")
                    .font(.caption.bold()).lineLimit(1)
                HStack(alignment: .top, spacing: 12) {
                    picture(card.largeImage, size: 84, help: card.largeText)
                        .overlay(alignment: .bottomTrailing) {
                            if !card.smallImage.isEmpty {
                                picture(card.smallImage, size: 30, help: card.smallText)
                                    .clipShape(Circle()).offset(x: 6, y: 6)
                            }
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.details).font(.callout.weight(.semibold))
                        if !card.state.isEmpty { Text(card.state).font(.callout) }
                        if card.type == 2, !card.largeText.isEmpty { Text(card.largeText).font(.callout) }
                        timer(card)
                    }
                    Spacer(minLength: 0)
                }
                ForEach(card.buttons, id: \.self) { label in
                    Text(label).font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.12)))
                }
            } else {
                Text("Nothing would be shown.")
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.14, green: 0.14, blue: 0.16)))
    }

    private func timer(_ card: RichPresence.Card) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let start = card.start {
                let now = context.date.timeIntervalSince1970
                let passed = clock(now - start)
                Text(card.end.map { "\(passed) / \(clock($0 - start))" } ?? "\(passed) elapsed")
                    .font(.caption.monospacedDigit()).foregroundStyle(.green)
            }
        }
    }

    private func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func picture(_ name: String, size: CGFloat, help: String) -> some View {
        let url = name.hasPrefix("https://") ? URL(string: name) : rpc.assetURLs[name]
        return AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Text(name).font(.system(size: 8)).multilineTextAlignment(.center)
                .frame(width: size, height: size).background(Color.gray.opacity(0.35))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .help(help)
    }
}
