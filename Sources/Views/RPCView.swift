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
    @AppStorage("noAnimations") private var noAnimations = false
    @State private var section: RPCSection = .setup
    @State private var scriptState: (url: URL, enabled: Bool)?
    @State private var scriptMessage = ""
    @State private var autoCycleScene = false
    @State private var previewHovered = false
    @State private var pulse = false
    @State private var copiedToast = false
    @State private var activePreset: String?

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
                            Button {
                                autoCycleScene.toggle()
                            } label: {
                                Image(systemName: autoCycleScene ? "pause.circle.fill" : "play.circle")
                                    .foregroundStyle(autoCycleScene ? Theme.accent : .secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(autoCycleScene ? "Stop scene tour" : "Auto-cycle sample scenes")
                        }
                    }

                    // Compact quick presets right under preview so changes are visible instantly
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("QUICK PRESETS")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Button {
                                copyPreviewText()
                            } label: {
                                Label(copiedToast ? "Copied" : "Copy Card", systemImage: copiedToast ? "checkmark" : "doc.on.doc")
                                    .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(copiedToast ? .green : .secondary)
                        }
                        HStack(spacing: 6) {
                            ForEach(["default", "minimal", "max", "streamer"], id: \.self) { name in
                                let isActive = activePreset == name
                                Button(name.capitalized) {
                                    activePreset = name
                                    withAnimation(noAnimations ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                                        rpc.apply(preset: name)
                                    }
                                }
                                .controlSize(.small)
                                .buttonStyle(.borderedProminent)
                                .tint(isActive ? Theme.accent : Color.primary.opacity(0.10))
                                .foregroundStyle(isActive ? .white : .primary)
                                .frame(maxWidth: .infinity)
                            }
                        }
                        HStack {
                            Button("Reset Settings") {
                                activePreset = nil
                                withAnimation(noAnimations ? nil : .easeOut(duration: 0.16)) { rpc.settings = [:] }
                            }
                            .buttonStyle(.link)
                            .font(.caption2)
                            Spacer()
                            if rpc.live {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 6, height: 6)
                                        .scaleEffect(pulse && !noAnimations ? 1.35 : 0.9)
                                        .opacity(pulse && !noAnimations ? 0.65 : 1.0)
                                    Text("Live Telemetry")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.green)
                                }
                            } else {
                                StatusBadge(text: autoCycleScene ? "Touring Scenes" : "Sample Data", color: autoCycleScene ? Theme.accent : .secondary)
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
        .onAppear {
            refreshScriptState()
            if !noAnimations {
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
        }
        .task(id: autoCycleScene && !rpc.live) {
            guard autoCycleScene && !rpc.live else { return }
            let scenes = ["driving", "on_foot", "mission", "radio", "menu"]
            while !Task.isCancelled && autoCycleScene && !rpc.live {
                try? await Task.sleep(for: .seconds(3.5))
                guard !Task.isCancelled, autoCycleScene, !rpc.live else { break }
                let idx = scenes.firstIndex(of: rpc.scene) ?? 0
                withAnimation(noAnimations ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                    rpc.scene = scenes[(idx + 1) % scenes.count]
                }
            }
        }
        .onChange(of: rpc.enabled) {
            if rpc.enabled { ScriptFiles.parkIfMultiplayer(store, joining: false); store.refresh() }
            refreshScriptState()
            redraw()
        }
        .onChange(of: rpc.scene) { redraw() }
        .onChange(of: rpc.preferInGame) { redraw() }
        .onChange(of: rpc.showMacFlex) { redraw() }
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
                    Toggle("Show “Mac · \(RichPresence.macFlexTag.replacingOccurrences(of: "Mac · ", with: ""))” on Discord", isOn: $rpc.showMacFlex)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Divider().opacity(0.6)
                    Toggle("Let the in-game menu override these settings", isOn: $rpc.preferInGame)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }

    private func rpcToggleGrid(groupTitle: String, items: [(String, String)]) -> some View {
        let enabledCount = items.filter { rpc.isOn($0.0) }.count
        return SectionSurface(title: groupTitle) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("\(enabledCount) of \(items.count) enabled")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("All On") {
                        withAnimation(noAnimations ? nil : .easeOut(duration: 0.14)) {
                            for item in items { rpc.settings[item.0] = true }
                        }
                    }
                    .controlSize(.mini)
                    Button("All Off") {
                        withAnimation(noAnimations ? nil : .easeOut(duration: 0.14)) {
                            for item in items { rpc.settings[item.0] = false }
                        }
                    }
                    .controlSize(.mini)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(items, id: \.0) { item in
                        let on = rpc.isOn(item.0)
                        HStack(spacing: 8) {
                            Text(item.1)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(on ? .primary : .secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Toggle(item.1, isOn: Binding(get: { rpc.isOn(item.0) }, set: { newVal in
                                withAnimation(noAnimations ? nil : .spring(response: 0.25, dampingFraction: 0.85)) {
                                    rpc.settings[item.0] = newVal
                                }
                            }))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(on ? Theme.accent.opacity(0.09) : Color.primary.opacity(0.03))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(on ? Theme.accent.opacity(0.32) : Theme.border, lineWidth: 0.75)
                        )
                    }
                }
            }
        }
    }

    private func copyPreviewText() {
        guard let card = rpc.card else { return }
        var lines: [String] = [card.type == 2 ? "Listening to \(card.details)" : "Playing Grand Theft Auto VI"]
        if !card.details.isEmpty { lines.append(card.details) }
        if !card.state.isEmpty { lines.append(card.state) }
        if !card.buttons.isEmpty { lines.append("Buttons: " + card.buttons.joined(separator: " | ")) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        withAnimation(noAnimations ? nil : .easeOut(duration: 0.15)) { copiedToast = true }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            await MainActor.run {
                withAnimation(noAnimations ? nil : .easeOut(duration: 0.2)) { copiedToast = false }
            }
        }
    }

    private var previewGlowColor: Color {
        if !rpc.enabled { return Color.gray.opacity(0.25) }
        if rpc.card?.type == 2 { return Color.green.opacity(0.55) }
        switch rpc.scene {
        case "mission": return Color.orange.opacity(0.5)
        case "radio": return Color.green.opacity(0.55)
        case "menu": return Color.purple.opacity(0.45)
        default: return Theme.accent.opacity(0.55)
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
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(previewGlowColor)
                .blur(radius: previewHovered ? 16 : 12)
                .opacity(previewHovered ? 0.55 : (pulse && !noAnimations ? 0.36 : 0.22))
                .padding(2)
                .animation(noAnimations ? nil : .easeInOut(duration: 0.35), value: previewGlowColor)

            VStack(alignment: .leading, spacing: 8) {
                if let card = rpc.card {
                    HStack(spacing: 6) {
                        if card.type == 2 {
                            EqualizerBars(active: !noAnimations)
                        }
                        Text(card.type == 2 ? "LISTENING TO \(card.details)" : "PLAYING GRAND THEFT AUTO VI")
                            .font(.caption.bold()).lineLimit(1)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        picture(card.largeImage, size: 84, help: card.largeText)
                            .overlay(alignment: .bottomTrailing) {
                                if !card.smallImage.isEmpty {
                                    picture(card.smallImage, size: 30, help: card.smallText)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(Color(red: 0.14, green: 0.14, blue: 0.16), lineWidth: 2))
                                        .offset(x: 6, y: 6)
                                }
                            }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.details).font(.callout.weight(.semibold))
                            if !card.state.isEmpty { Text(card.state).font(.callout).foregroundStyle(.white.opacity(0.88)) }
                            if card.type == 2, !card.largeText.isEmpty { Text(card.largeText).font(.callout).foregroundStyle(.white.opacity(0.75)) }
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
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.15, green: 0.15, blue: 0.18), Color(red: 0.11, green: 0.11, blue: 0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(previewGlowColor.opacity(previewHovered ? 0.75 : 0.35), lineWidth: 1)
            )
            .scaleEffect(previewHovered && !noAnimations ? 1.012 : 1.0)
            .animation(noAnimations ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: previewHovered)
            .onHover { previewHovered = $0 }
        }
    }

    private func timer(_ card: RichPresence.Card) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let start = card.start {
                let now = context.date.timeIntervalSince1970
                let elapsed = max(0, now - start)
                let passed = clock(elapsed)
                VStack(alignment: .leading, spacing: 4) {
                    if let end = card.end, end > start {
                        let total = end - start
                        let frac = min(1, max(0, elapsed / total))
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.18))
                                Capsule().fill(Color.green).frame(width: geo.size.width * frac)
                            }
                        }
                        .frame(height: 3)
                        .padding(.top, 2)
                        HStack {
                            Text(passed)
                            Spacer()
                            Text(clock(total))
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                    } else {
                        Text("\(passed) elapsed")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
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

private struct EqualizerBars: View {
    let active: Bool
    @State private var phase = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Capsule()
                    .fill(Color.green)
                    .frame(width: 2.5, height: active ? (phase ? [10, 5, 11][i] : [5, 11, 4][i]) : 7)
                    .animation(
                        active ? .easeInOut(duration: 0.45 + Double(i) * 0.12).repeatForever(autoreverses: true) : nil,
                        value: phase
                    )
            }
        }
        .frame(height: 11)
        .onAppear {
            if active { phase = true }
        }
    }
}
