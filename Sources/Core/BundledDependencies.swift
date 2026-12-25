import CryptoKit
import SwiftUI

/// ViceHook 0.31.0 and VISE ship inside the app. A copy already in the mods folder always wins.
@MainActor
enum BundledDependencies {
    private static let names = [
        "vicehook.dll": "ViceHook",
        "vise_core.dll": "VISE", "vise-luau.asi": "VISE",
    ]
    private static var resources: URL? { Bundle.main.resourceURL }

    /// Which shipped dependencies these install targets would replace.
    static func conflicts(_ targets: [String]) -> [String] {
        Set(targets.compactMap { names[($0 as NSString).lastPathComponent.lowercased()] }).sorted()
    }

    /// True if VISE was in this mods folder before and you have since removed it.
    static func viseRemoved(_ mods: URL) -> Bool {
        UserDefaults.standard.bool(forKey: "viseSeen:" + mods.path) && !hasVise(mods)
    }

    static func allowVise(_ mods: URL) {
        UserDefaults.standard.removeObject(forKey: "viseSeen:" + mods.path)
    }

    private static func hasVise(_ mods: URL) -> Bool {
        ["vise_core.dll", "vise/vise_core.dll"].contains {
            FileManager.default.fileExists(atPath: mods.appendingPathComponent($0).path)
        }
    }

    /// Copies a dependency in if the mods folder has none. Returns false only on failure.
    @discardableResult
    static func install(_ id: String, into mods: URL) -> Bool {
        let fm = FileManager.default
        do {
            if id == "vicehook" {
                guard let source = resources?.appendingPathComponent("dependencies/vicehook/vicehook.dll") else { return false }
                let dest = mods.appendingPathComponent("vicehook.dll")
                let key = "shippedHash:" + dest.path
                if fm.fileExists(atPath: dest.path) {
                    // Update only a copy we put there and nobody has changed since.
                    let current = hash(dest)
                    guard current == UserDefaults.standard.string(forKey: key), current != hash(source) else { return true }
                    _ = try fm.replaceItemAt(dest, withItemAt: temporaryCopy(source))
                } else {
                    try fm.createDirectory(at: mods, withIntermediateDirectories: true)
                    try fm.copyItem(at: source, to: dest)
                }
                UserDefaults.standard.set(hash(dest), forKey: key)
            } else if id == "vise" {
                if hasVise(mods) {
                    upgradeVise(mods)
                    UserDefaults.standard.set(true, forKey: "viseSeen:" + mods.path)
                    return true
                }
                guard !viseRemoved(mods),
                      let source = resources?.appendingPathComponent("vise-runtime"),
                      let walker = fm.enumerator(atPath: source.path) else { return true }
                while let path = walker.nextObject() as? String {
                    guard walker.fileAttributes?[.type] as? FileAttributeType == .typeRegular else { continue }
                    let dest = mods.appendingPathComponent(path)
                    guard !fm.fileExists(atPath: dest.path) else { continue }
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(at: source.appendingPathComponent(path), to: dest)
                }
                UserDefaults.standard.set(true, forKey: "viseSeen:" + mods.path)
            }
            return true
        } catch {
            return false
        }
    }

    /// Replaces a file that an earlier version of this app shipped, if nobody has changed it.
    static func upgrade(_ path: String, at dest: URL) {
        guard let base = resources,
              let data = try? Data(contentsOf: base.appendingPathComponent("vise-previous.json")),
              let old = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let previous = old[path], hash(dest) == previous else { return }
        let source = base.appendingPathComponent(path)
        guard hash(source) != previous, let copy = try? temporaryCopy(source) else { return }
        _ = try? FileManager.default.replaceItemAt(dest, withItemAt: copy)
    }

    /// The engine's files move together, so upgrade only if the core is one we shipped.
    private static func upgradeVise(_ mods: URL) {
        guard let base = resources,
              let data = try? Data(contentsOf: base.appendingPathComponent("vise-previous.json")),
              let old = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              hash(mods.appendingPathComponent("vise_core.dll")) == old["vise-runtime/vise_core.dll"] else { return }
        for path in old.keys where path.hasPrefix("vise-runtime/") {
            upgrade(path, at: mods.appendingPathComponent(String(path.dropFirst("vise-runtime/".count))))
        }
    }

    private static func hash(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
    }

    private static func temporaryCopy(_ source: URL) throws -> URL {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    /// Run before launch, for whatever the enabled mods need.
    static func prepare(_ store: ModStore, multiplayer: Bool) {
        guard let mods = store.modsDir, !multiplayer else { return }
        let on = Set(store.installedMods.filter(\.enabled).map(\.id))
        if !on.isDisjoint(with: ["kerosene.asi", "vicemenu.asi"]), !install("vicehook", into: mods) {
            store.statusMessage = "Couldn’t add the included ViceHook."
        }
        let presence = [
            "scripts/discord_rpc.lua", "discord_rpc.lua", "vise/scripts/discord_rpc.lua",
            "scripts/discord_rpc.luau", "discord_rpc.luau", "vise/scripts/discord_rpc.luau",
        ]
        if presence.contains(where: { FileManager.default.fileExists(atPath: mods.appendingPathComponent($0).path) }) {
            install("vise", into: mods)
        }
        store.refresh()
    }
}

struct BundledDependencyDialog: View {
    let names: [String]
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            VStack(alignment: .leading, spacing: 16) {
                Text("This dependency already comes shipped with this loader, do you still want to add it? Adding this will remove the one shipped with:")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(names.joined(separator: ", ")).foregroundStyle(.secondary)
                Divider()
                HStack {
                    Spacer()
                    Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                    Button("Install Anyway", role: .destructive, action: confirm)
                }
            }
            .padding(22)
            .frame(width: 380)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
        }
    }
}
