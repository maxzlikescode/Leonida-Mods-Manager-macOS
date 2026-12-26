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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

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
                    Text(statusText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }

                Text("Changes save automatically and apply live inside Story Mode via ViceHook's ViceLua script (`mods/scripts/lml_duo/`). Locking keeps a trait pinned if the game tries to change it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
        }
        .onAppear(perform: checkScript)
        .onChange(of: store.modsDir) { checkScript() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            portrait("together", fallback: "person.2.fill", size: 44, tint: Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Jason & Lucia")
                    .font(.title2.weight(.bold))
                Text("Edit relationship level, lock progression, and configure criminal profiles.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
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
    }

    private var relationshipCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                portrait("together", fallback: "heart.fill", size: 46, tint: .pink)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Relationship Level")
                            .font(.headline)
                        Text("\(state.relationship.tier) / 4")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.pink.opacity(0.18)))
                            .foregroundStyle(.pink)
                        if state.relationship.locked {
                            Label("Locked", systemImage: "lock.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    Text("Fine-tune score (\(Int(state.relationship.value))/100) or jump straight to a tier.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            // 1/4 .. 4/4 quick buttons
            HStack(spacing: 8) {
                ForEach(1...4, id: \.self) { level in
                    let active = state.relationship.tier == level
                    Button {
                        state.relationship.tier = level
                        state.relationship.value = Double(level * 25)
                        commit("Relationship set to \(level)/4.")
                    } label: {
                        Text("\(level)/4")
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(active ? Color.pink.opacity(0.85) : Color.primary.opacity(0.06))
                            )
                            .foregroundStyle(active ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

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

            HStack(spacing: 18) {
                Toggle("Lock relationship level", isOn: Binding(
                    get: { state.relationship.locked },
                    set: {
                        state.relationship.locked = $0
                        commit($0 ? "Relationship locked at \(state.relationship.tier)/4." : "Relationship unlocked.")
                    }
                ))
                Toggle("Override story bounds", isOn: Binding(
                    get: { state.relationship.clear_bounds },
                    set: {
                        state.relationship.clear_bounds = $0
                        commit($0 ? "Story relationship bounds cleared." : "Story relationship bounds restored.")
                    }
                ))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    private func characterCard(
        name: String,
        subtitle: String,
        assetName: String,
        accent: Color,
        profile: Binding<DuoState.CharacterProfile>
    ) -> some View {
        let tier = CriminalTier.from(score: profile.wrappedValue.score, irredeemable: profile.wrappedValue.irredeemable)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                portrait(assetName, fallback: "person.fill", size: 52, tint: accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline)
                    HStack(spacing: 6) {
                        Text(profile.wrappedValue.disable_profile ? "Disabled" : tier.rawValue)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill((profile.wrappedValue.disable_profile ? Color.secondary : tier.color).opacity(0.18)))
                            .foregroundStyle(profile.wrappedValue.disable_profile ? .secondary : tier.color)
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
                set: {
                    profile.wrappedValue.disable_profile = $0
                    commit("\(name)'s criminal profile \($0 ? "disabled" : "enabled").")
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text(subtitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 6)], spacing: 6) {
                    ForEach(CriminalTier.allCases) { option in
                        let selected = !profile.wrappedValue.disable_profile && tier == option
                        Button {
                            profile.wrappedValue.disable_profile = false
                            profile.wrappedValue.score = option.defaultScore
                            profile.wrappedValue.irredeemable = (option == .irredeemable)
                            commit("\(name) set to \(option.rawValue).")
                        } label: {
                            Text(option.rawValue)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? option.color.opacity(0.85) : Color.primary.opacity(0.06))
                                )
                                .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    Text("Score")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%+.0f", profile.wrappedValue.score))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(tier.color)
                }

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
                .disabled(profile.wrappedValue.disable_profile)

                Text("-100 Psycho  ·  -71 to -41 Violent  ·  -41 to -11 Hardened  ·  >-11 Professional")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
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
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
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
