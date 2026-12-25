import SwiftUI
import UniformTypeIdentifiers

/// Lua and Luau scripts. Enabled ones live in mods/scripts, disabled ones in mods/scripts-off.
/// The scripts themselves are run in game by the VISE Luau runtime.
@MainActor
enum ScriptFiles {
    nonisolated static func folder(_ mods: URL, enabled: Bool) -> URL {
        mods.appendingPathComponent(enabled ? "scripts" : "scripts-off")
    }

    nonisolated static func isScript(_ url: URL) -> Bool {
        ["lua", "luau"].contains(url.pathExtension.lowercased())
    }

    static func list(_ mods: URL, enabled: Bool) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder(mods, enabled: enabled), includingPropertiesForKeys: nil)) ?? []
        return items.filter(isScript).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Never overwrites: fails if the name is taken in either folder.
    static func place(_ url: URL, in mods: URL, enabled: Bool, move: Bool) throws {
        let fm = FileManager.default
        let name = url.lastPathComponent
        for state in [true, false] {
            let other = folder(mods, enabled: state).appendingPathComponent(name)
            if other.path != url.path && fm.fileExists(atPath: other.path) {
                throw CocoaError(.fileWriteFileExists)
            }
        }
        let dir = folder(mods, enabled: enabled)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(name)
        if move { try fm.moveItem(at: url, to: dest) } else { try fm.copyItem(at: url, to: dest) }
    }

    /// Copies the VISE script libraries shipped with the app. Existing files are left alone.
    static func installLibraries(_ mods: URL) {
        let fm = FileManager.default
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("vise-lib"),
              let names = try? fm.contentsOfDirectory(atPath: source.path) else { return }
        let dest = mods.appendingPathComponent("scripts/lib")
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        for name in names {
            BundledDependencies.upgrade("vise-lib/" + name, at: dest.appendingPathComponent(name))
            // copyItem fails if the file is already there, so nothing is overwritten.
            try? fm.copyItem(at: source.appendingPathComponent(name), to: dest.appendingPathComponent(name))
        }
    }

    /// Installs the VISE engine shipped with the app when scripts need it.
    static func installRuntime(_ mods: URL) {
        guard !list(mods, enabled: true).isEmpty else { return }
        BundledDependencies.install("vise", into: mods)
    }

    /// Turns every script off while the SixM multiplayer host is enabled.
    static func parkIfMultiplayer(_ store: ModStore, joining: Bool = true) {
        guard let mods = store.modsDir else { return }
        installLibraries(mods)
        RichPresence.installScript(mods)
        guard joining, store.hasSixMHostEnabled else {
            installRuntime(mods)
            return
        }
        for url in list(mods, enabled: true) {
            do { try place(url, in: mods, enabled: false, move: true) }
            catch { store.statusMessage = "Could not turn off \(url.lastPathComponent) for multiplayer." }
        }
    }
}

struct ScriptsView: View {
    @ObservedObject var store: ModStore
    @State private var scripts: [(url: URL, enabled: Bool)] = []
    @State private var message = ""
    @State private var dropping = false
    @State private var missing: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Scripts").font(.title2.bold())
                Spacer()
                if let mods = store.modsDir, BundledDependencies.viseRemoved(mods) {
                    Button("Reinstall VISE") {
                        BundledDependencies.allowVise(mods)
                        BundledDependencies.install("vise", into: mods)
                        reload()
                    }
                }
                Button("Add…", action: choose)
                    .keyboardShortcut("o")
                    .disabled(store.modsDir == nil)
            }
            Text("Scripts are code that runs inside your game. Only add ones you trust.")
                .font(.caption).foregroundStyle(.secondary)
            if store.hasSixMHostEnabled {
                Text("Joining a server turns scripts off. Switch them back on here for Story Mode.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !missing.isEmpty {
                Text("Missing script libraries: \(missing.joined(separator: ", ")). Update VISE to get them.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !message.isEmpty {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            VStack(spacing: 6) {
                Image(systemName: "arrow.down.doc").font(.title2)
                Text("Drop scripts or packages here, or click to choose")
                Text(".lua  .luau  .zip  .tar.gz").font(.caption)
            }
            .foregroundStyle(dropping ? Color.accentColor : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 100)
            .background(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(dropping ? Color.accentColor : Color.secondary.opacity(0.5)))
            .contentShape(Rectangle())
            .onTapGesture(perform: choose)
            if scripts.isEmpty {
                Text("No scripts yet.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(scripts, id: \.url) { script in
                    Toggle(script.url.lastPathComponent, isOn: Binding(
                        get: { script.enabled },
                        set: { set(script.url, enabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    
                    .contextMenu {
                        Button("Move to Trash") {
                            try? FileManager.default.trashItem(at: script.url, resultingItemURL: nil)
                            reload()
                        }
                    }
                }
            }
        }
        .padding(20)
        .onAppear(perform: reload)
        .dropDestination(for: URL.self) { urls, _ in
            add(urls)
            return true
        } isTargeted: { dropping = $0 }
    }

    private func reload() {
        ScriptFiles.parkIfMultiplayer(store, joining: false)
        guard let mods = store.modsDir else { scripts = []; return }
        store.refresh()
        missing = ScriptPackages.missingLibraries(mods)
        // Discord RPC script is managed directly in the RPC tab.
        scripts = (ScriptFiles.list(mods, enabled: true).map { ($0, true) }
            + ScriptFiles.list(mods, enabled: false).map { ($0, false) })
            .filter { !RichPresence.isScriptFile($0.0) }
            .sorted { $0.0.lastPathComponent < $1.0.lastPathComponent }
    }

    private func set(_ url: URL, enabled: Bool) {
        guard let mods = store.modsDir else { return }
        do { try ScriptFiles.place(url, in: mods, enabled: enabled, move: true); message = "" }
        catch { message = "Could not change \(url.lastPathComponent): a file with that name may already exist." }
        reload()
    }

    private func add(_ urls: [URL]) {
        guard let mods = store.modsDir else { message = "Select your game first."; return }
        message = "Adding…"
        Task { @MainActor in
            var notes: [String] = []
            for url in urls {
                do {
                    if ScriptFiles.isScript(url) {
                        try ScriptFiles.place(url, in: mods, enabled: true, move: false)
                    } else if ["zip", "gz", "tgz"].contains(url.pathExtension.lowercased()) {
                        // Unpacked off the main thread so the window stays usable.
                        notes.append(try await Task.detached {
                            try ScriptPackages.install(url, mods: mods, enabled: true)
                        }.value)
                    } else {
                        notes.append("\(url.lastPathComponent) is not a script or package.")
                    }
                } catch {
                    notes.append("\(url.lastPathComponent) was not added: it may already exist or be damaged.")
                }
            }
            message = notes.joined(separator: " ")
            reload()
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ["lua", "luau", "zip", "gz", "tgz"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { add(panel.urls) }
    }
}
