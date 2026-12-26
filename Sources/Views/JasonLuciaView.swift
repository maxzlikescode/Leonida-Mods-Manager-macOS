import AppKit
import SwiftUI

enum CriminalTier: String, CaseIterable, Identifiable {
    case professional = "Professional"
    case hardened = "Hardened"
    case violent = "Violent"
    case psycho = "Psycho"
    case irredeemable = "Irredeemable"

    var id: String { rawValue }

    var defaultScore: Double {
        switch self {
        case .professional: return 10
        case .hardened: return -25
        case .violent: return -55
        case .psycho: return -95
        case .irredeemable: return -100
        }
    }

    var color: Color {
        switch self {
        case .professional: return .green
        case .hardened: return .yellow
        case .violent: return .orange
        case .psycho: return .red
        case .irredeemable: return .purple
        }
    }

    static func from(score: Double, irredeemable: Bool) -> CriminalTier {
        if irredeemable { return .irredeemable }
        if score > -11 { return .professional }
        if score >= -41 { return .hardened }
        if score >= -71 { return .violent }
        return .psycho
    }
}

private struct DuoState: Codable {
    struct Relationship: Codable {
        var value: Double = 75
        var tier: Int = 3
        var locked: Bool = false
        var clear_bounds: Bool = true
    }

    struct CharacterProfile: Codable {
        var disable_profile: Bool = false
        var score: Double = 10
        var irredeemable: Bool = false
        var locked: Bool = false
    }

    var rev: Int = 1
    var relationship: Relationship = Relationship()
    var jason: CharacterProfile = CharacterProfile()
    var lucia: CharacterProfile = CharacterProfile()
}

struct JasonLuciaView: View {
    @ObservedObject var store: ModStore
    @State private var state: DuoState = Self.loadSaved()
    @State private var scriptInstalled = false
    @State private var statusText = ""

    private static let defaultsKey = "duoTraitsState"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Jason & Lucia",
                subtitle: "Edit relationship level, lock progression, and configure criminal profiles."
            ) {
                Button {
                    installScriptAndSync()
                } label: {
                    Label(
                        scriptInstalled ? "Sync to Game" : "Install In-Game Script",
                        systemImage: scriptInstalled ? "checkmark.circle.fill" : "arrow.down.circle"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(scriptInstalled ? .green : Theme.accent)
                .controlSize(.small)
                .disabled(store.modsDir == nil)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    relationshipCard

                    HStack(alignment: .top, spacing: 14) {
                        characterCard(
                            name: "Jason",
                            subtitle: "Criminal Profile",
                            assetName: "jason",
                            accent: Color(red: 0.28, green: 0.72, blue: 1.0),
                            profile: $state.jason
                        )
                        characterCard(
                            name: "Lucia",
                            subtitle: "Criminal Profile",
                            assetName: "lucia",
                            accent: Color(red: 0.96, green: 0.36, blue: 0.62),
                            profile: $state.lucia
                        )
                    }

                    if !statusText.isEmpty {
                        InlineStatusText(message: statusText)
                    }

                    Text("Changes save automatically and apply live in Story Mode via `mods/scripts/lml_duo/`. Locking keeps a trait pinned if the game tries to change it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
        }
        .onAppear(perform: checkScript)
        .onChange(of: store.modsDir) { checkScript() }
    }

    private var relationshipCard: some View {
        SectionSurface(padding: 18) {
            VStack(spacing: 14) {
                // Hero Duo Lockup
                HStack(spacing: 16) {
                    portrait("jason", fallback: "person.fill", size: 46, tint: Color(red: 0.28, green: 0.72, blue: 1.0))

                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            Text("Relationship")
                                .font(.headline)
                            StatusBadge(text: "Tier \(state.relationship.tier) / 4", color: .pink)
                            StatusBadge(text: "\(Int(state.relationship.value)) pts", color: .secondary)
                            if state.relationship.locked {
                                Label("Locked", systemImage: "lock.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }
                        }

                        // Segmented progress track
                        HStack(spacing: 6) {
                            ForEach(1...4, id: \.self) { level in
                                let active = state.relationship.tier == level
                                let filled = level <= state.relationship.tier
                                Button {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        state.relationship.tier = level
                                        state.relationship.value = Double(level * 25)
                                    }
                                    commit("Relationship set to \(level)/4.")
                                } label: {
                                    VStack(spacing: 4) {
                                        Capsule()
                                            .fill(filled ? Color.pink.opacity(active ? 0.9 : 0.45) : Color.primary.opacity(0.08))
                                            .frame(height: 6)
                                        Text("\(level)/4")
                                            .font(.caption2.weight(active ? .bold : .medium).monospacedDigit())
                                            .foregroundStyle(active ? .pink : .secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    portrait("lucia", fallback: "person.fill", size: 46, tint: Color(red: 0.96, green: 0.36, blue: 0.62))
                }

                Divider().opacity(0.55)

                // Fine-tune slider + compact lock toggles
                HStack(spacing: 18) {
                    Slider(
                        value: Binding(
                            get: { state.relationship.value },
                            set: { v in
                                state.relationship.value = v.rounded()
                                state.relationship.tier = max(1, min(4, Int(ceil(v / 25.0))))
                                commit("Relationship value updated to \(Int(v.rounded())).")
                            }
                        ),
                        in: 0...100,
                        step: 1
                    )
                    .tint(.pink)
                    .controlSize(.small)

                    Toggle("Lock", isOn: Binding(
                        get: { state.relationship.locked },
                        set: {
                            state.relationship.locked = $0
                            commit($0 ? "Relationship locked at \(state.relationship.tier)/4." : "Relationship unlocked.")
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()

                    Toggle("Ignore story bounds", isOn: Binding(
                        get: { state.relationship.clear_bounds },
                        set: {
                            state.relationship.clear_bounds = $0
                            commit($0 ? "Story relationship bounds cleared." : "Story relationship bounds restored.")
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()
                }
            }
        }
    }

    private func characterCard(
        name: String,
        subtitle: String,
        assetName: String,
        accent: Color,
        profile: Binding<DuoState.CharacterProfile>
    ) -> some View {
        let tier = CriminalTier.from(score: profile.wrappedValue.score, irredeemable: profile.wrappedValue.irredeemable)
        return SectionSurface {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    portrait(assetName, fallback: "person.fill", size: 48, tint: accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.subheadline.weight(.semibold))
                        HStack(spacing: 6) {
                            StatusBadge(
                                text: profile.wrappedValue.disable_profile ? "Disabled" : tier.rawValue,
                                color: profile.wrappedValue.disable_profile ? .secondary : tier.color
                            )
                            if profile.wrappedValue.locked {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    Spacer()
                }

                Toggle("Disable Criminal Profile", isOn: Binding(
                    get: { profile.wrappedValue.disable_profile },
                    set: { newValue in
                        withAnimation(.easeOut(duration: 0.14)) {
                            profile.wrappedValue.disable_profile = newValue
                        }
                        commit("\(name)'s criminal profile \(newValue ? "disabled" : "enabled").")
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)

                Divider().opacity(0.6)

                VStack(alignment: .leading, spacing: 10) {
                    // Single horizontal segmented tier track (cleaner than wrapping grid)
                    HStack(spacing: 0) {
                        ForEach(Array(CriminalTier.allCases.enumerated()), id: \.element.id) { idx, option in
                            let selected = !profile.wrappedValue.disable_profile && tier == option
                            if idx > 0 {
                                Divider().frame(height: 16).opacity(0.4)
                            }
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    profile.wrappedValue.disable_profile = false
                                    profile.wrappedValue.score = option.defaultScore
                                    profile.wrappedValue.irredeemable = (option == .irredeemable)
                                }
                                commit("\(name) set to \(option.rawValue).")
                            } label: {
                                Text(option.rawValue)
                                    .font(.system(size: 10, weight: selected ? .bold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(selected ? option.color.opacity(0.18) : Color.clear)
                                    .foregroundStyle(selected ? option.color : .secondary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Color.primary.opacity(0.045))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))

                    HStack {
                        Text("Morality Score")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%+.0f", profile.wrappedValue.score))
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(tier.color)
                    }

                    VStack(spacing: 3) {
                        Slider(
                            value: Binding(
                                get: { profile.wrappedValue.score },
                                set: { v in
                                    profile.wrappedValue.score = v.rounded()
                                    profile.wrappedValue.irredeemable = false
                                    commit("\(name) score set to \(Int(v.rounded())).")
                                }
                            ),
                            in: -100...10,
                            step: 1
                        )
                        .tint(tier.color)
                        .controlSize(.small)
                        .disabled(profile.wrappedValue.disable_profile)

                        HStack {
                            Text("-100 Psycho")
                            Spacer()
                            Text("-55 Violent")
                            Spacer()
                            Text("-25 Hardened")
                            Spacer()
                            Text("+10 Pro")
                        }
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    }
                }
                .opacity(profile.wrappedValue.disable_profile ? 0.45 : 1)

                Toggle("Lock \(name)'s profile", isOn: Binding(
                    get: { profile.wrappedValue.locked },
                    set: {
                        profile.wrappedValue.locked = $0
                        commit("\(name)'s profile \($0 ? "locked" : "unlocked").")
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func portrait(_ name: String, fallback: String, size: CGFloat, tint: Color) -> some View {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("rpc/assets/\(name).png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(tint.opacity(0.45), lineWidth: 1.5)
                )
        } else {
            Image(systemName: fallback)
                .font(.system(size: size * 0.44))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(tint.opacity(0.16)))
        }
    }

    private func duoDir(in mods: URL) -> URL {
        mods.appendingPathComponent("scripts/lml_duo", isDirectory: true)
    }

    private func checkScript() {
        guard let mods = store.modsDir else {
            scriptInstalled = false
            return
        }
        let main = duoDir(in: mods).appendingPathComponent("main.lua")
        scriptInstalled = FileManager.default.fileExists(atPath: main.path)
    }

    private func installScriptAndSync() {
        guard let mods = store.modsDir,
              let bundled = Bundle.main.resourceURL?.appendingPathComponent("duo", isDirectory: true) else {
            statusText = "Bundled Jason & Lucia script not found."
            return
        }
        let dst = duoDir(in: mods)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dst, withIntermediateDirectories: true)
            for file in ["manifest.ini", "main.lua"] {
                let target = dst.appendingPathComponent(file)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: bundled.appendingPathComponent(file), to: target)
            }
            scriptInstalled = true
            commit("Synced traits & installed scripts/lml_duo/.")
        } catch {
            statusText = "Failed to install script: \(error.localizedDescription)"
        }
    }

    private func commit(_ note: String) {
        state.rev += 1
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
            if let mods = store.modsDir {
                let dst = duoDir(in: mods)
                try? FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
                try? data.write(to: dst.appendingPathComponent("duo_state.json"), options: .atomic)
                if !scriptInstalled {
                    installScriptAndSync()
                    return
                }
            }
        }
        statusText = note
    }

    private static func loadSaved() -> DuoState {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let saved = try? JSONDecoder().decode(DuoState.self, from: data) else {
            return DuoState()
        }
        return saved
    }
}
