import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The last reversible action, offered as "Undo" in the status bar.
struct UndoAction {
    let label: String
    let run: @MainActor () -> Void
}

@MainActor
extension ModStore {
    /// Runs a bulk on/off change and remembers what it flipped.
    func undoable(_ label: String, _ change: () -> Void) {
        let dir = modsDir
        let before = Dictionary(installedMods.map { ($0.id, $0.enabled) }, uniquingKeysWith: { a, _ in a })
        change()
        let changed = installedMods.filter { before[$0.id] != nil && before[$0.id] != $0.enabled }.map(\.id)
        guard !changed.isEmpty else { return }
        undoAction = UndoAction(label: label) { [weak self] in
            guard let self, self.modsDir == dir else { return }
            for mod in self.installedMods where changed.contains(mod.id) && mod.enabled != before[mod.id] {
                self.toggleMod(mod)
            }
            self.statusMessage = "Undid \(label)."
        }
    }

    func undoLast() {
        let action = undoAction
        undoAction = nil
        action?.run()
    }

    /// Puts a removed mod back from the Trash, with its old on/off state.
    func restoreRemoved(_ mod: InstalledMod, from trashed: URL) {
        guard !FileManager.default.fileExists(atPath: mod.url.path) else {
            statusMessage = "\(mod.fileName) is already back in the mods folder, so nothing was replaced."
            return
        }
        do {
            try FileManager.default.moveItem(at: trashed, to: mod.url)
            refresh()
            if let back = installedMods.first(where: { $0.id == mod.id }), back.enabled != mod.enabled {
                toggleMod(back)
            }
            statusMessage = "Restored \(mod.fileName)."
        } catch {
            statusMessage = "Could not restore \(mod.fileName): \(error.localizedDescription)"
        }
    }

    /// True when exactly the profile's mods are on.
    func isActiveProfile(_ name: String) -> Bool {
        Set(profiles[name] ?? []) == Set(installedMods.filter(\.enabled).map(\.id))
    }

    /// Shared by the drop zone and the rest of the window.
    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    guard url.hasDirectoryPath || ["zip", "dll", "asi"].contains(url.pathExtension.lowercased()) else {
                        self?.statusMessage = "\(url.lastPathComponent) isn’t a mod folder, .zip, .dll or .asi file."
                        return
                    }
                    // Queued, so each mod gets its own report in turn.
                    self?.queueInspect(url: url, provides: [])
                }
            }
        }
        return true
    }
}
