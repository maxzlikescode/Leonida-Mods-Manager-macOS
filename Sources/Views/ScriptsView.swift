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
    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var scripts: [(url: URL, enabled: Bool)] = []
    @State private var message = ""
    @State private var dropping = false
    @State private var missing: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Scripts",
                subtitle: "Scripts run inside your game via VISE Luau. Only add ones you trust."
            ) {
                HStack(spacing: 8) {
                    if let mods = store.modsDir, BundledDependencies.viseRemoved(mods) {
                        Button("Reinstall VISE") {
                            BundledDependencies.allowVise(mods)
                            BundledDependencies.install("vise", into: mods)
                            reload()
                        }
                        .controlSize(.small)
                    }
                    Button("Add…", action: choose)
                        .keyboardShortcut("o")
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(store.modsDir == nil)
                }
            }

            HStack(alignment: .top, spacing: 14) {
                // Left: Active & Disabled script sections
                VStack(alignment: .leading, spacing: 12) {
                    if store.hasSixMHostEnabled {
                        InlineNotice("Joining an online server isolates active scripts automatically.", tone: .warning)
                    }
                    if !missing.isEmpty {
                        InlineNotice("Missing script libraries: \(missing.joined(separator: ", ")).", tone: .warning)
                    }
                    if !message.isEmpty {
                        InlineStatusText(message: message)
                    }

                    if scripts.isEmpty {
                        EmptyStatePanel(
                            icon: "scroll",
                            title: "No scripts installed",
                            message: "Drop a .lua, .luau, or script package archive into the panel on the right."
                        )
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                let active = scripts.filter(\.enabled)
                                let disabled = scripts.filter { !$0.enabled }

                                if !active.isEmpty {
                                    scriptGroup("ACTIVE SCRIPTS", items: active, badgeColor: Theme.accent)
                                }
                                if !disabled.isEmpty {
                                    scriptGroup("DISABLED SCRIPTS", items: disabled, badgeColor: .secondary)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Right: Compact install drop zone + Runtime health
                VStack(spacing: 12) {
                    VStack(spacing: 7) {
                        Image(systemName: "arrow.down.doc")
                            .font(.system(size: 22))
                            .foregroundStyle(dropping ? Theme.accent : .secondary)
                        Text("Drop scripts or packages")
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                        Text(".lua · .luau · .zip · .tar.gz")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 22)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(dropping ? Theme.accent.opacity(0.10) : Theme.cardFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                dropping ? Theme.accent : Color.secondary.opacity(0.28),
                                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                            )
                    )
                    .contentShape(Rectangle())
                    .animation(.easeOut(duration: 0.14), value: dropping)
                    .onTapGesture(perform: choose)

                    SectionSurface(title: "Runtime Status", systemImage: "cpu", padding: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Total").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(scripts.count)").font(.caption.weight(.bold).monospacedDigit())
                            }
                            HStack {
                                Text("Active").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(scripts.filter(\.enabled).count)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(Theme.accent)
                            }
                            Divider().opacity(0.6)
                            HStack {
                                Text("Libraries").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                StatusBadge(text: missing.isEmpty ? "OK" : "\(missing.count) missing", color: missing.isEmpty ? .green : .orange)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: 224)
            }
            .padding(24)
        }
        .onAppear(perform: reload)
        .dropDestination(for: URL.self) { urls, _ in
            add(urls)
            return true
        } isTargeted: { dropping = $0 }
    }

    private func scriptGroup(_ title: String, items: [(url: URL, enabled: Bool)], badgeColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                StatusBadge(text: "\(items.count)", color: badgeColor)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider().opacity(0.6)

            ForEach(Array(items.enumerated()), id: \.element.url) { idx, script in
                if idx > 0 {
                    Divider().opacity(0.45).padding(.leading, 14)
                }
                HStack(spacing: 10) {
                    Text(script.url.pathExtension.uppercased())
                        .font(.system(size: 9, weight: .bold).monospaced())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(script.enabled ? Theme.accent.opacity(0.14) : Color.primary.opacity(0.06)))
                        .foregroundStyle(script.enabled ? Theme.accent : .secondary)
                    Text(script.url.deletingPathExtension().lastPathComponent)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(script.enabled ? .primary : .secondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([script.url])
                    } label: {
                        Image(systemName: "folder")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Show in Finder")
                    Toggle(script.url.lastPathComponent, isOn: Binding(
                        get: { script.enabled },
                        set: { set(script.url, enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .modifier(SubtleHoverRow())
                .contextMenu {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([script.url])
                    }
                    Button("Move to Trash", role: .destructive) {
                        try? FileManager.default.trashItem(at: script.url, resultingItemURL: nil)
                        reload()
                    }
                }
            }
        }
        .background(Theme.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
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
