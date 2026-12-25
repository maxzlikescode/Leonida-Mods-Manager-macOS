import SwiftUI

/// Copies WinMac's saves folder into dated backups. It never changes or deletes saves.
struct SavesView: View {
    @State private var backups: [URL] = []
    @State private var message = ""
    @State private var working = false
    @State private var range = 0

    private static let ranges: [(name: String, values: ClosedRange<Int>)] = [
        ("All", 0...100), ("0–25%", 0...25), ("26–50%", 26...50),
        ("51–75%", 51...75), ("76–99%", 76...99), ("100%", 100...100)
    ]

    /// Saves shipped with the app, named "45 - Title.zip".
    private var library: [(percent: Int, title: String, url: URL)] {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("save-files"),
              let files = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { return [] }
        return files.compactMap { url -> (percent: Int, title: String, url: URL)? in
            let parts = url.deletingPathExtension().lastPathComponent.components(separatedBy: " - ")
            // "Prologue" has no exact percentage; it sorts first, in the 0–25% range.
            guard parts.count > 1,
                  let percent = parts[0] == "Prologue" ? 0 : Int(parts[0].replacingOccurrences(of: "%", with: "")),
                  (0...100).contains(percent) else { return nil }
            return (percent, parts.dropFirst().joined(separator: " - "), url)
        }
        .sorted { ($0.percent, $0.title) < ($1.percent, $1.title) }
    }

    private var shown: [(percent: Int, title: String, url: URL)] {
        library.filter { Self.ranges[range].values.contains($0.percent) }
    }

    /// WinMac's saves folder, following it if you moved it.
    private var savesRoot: URL { Self.savesRoot }

    static var savesRoot: URL {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/WinMac")
        if let chosen = (try? String(contentsOf: support.appendingPathComponent("saves-folder"), encoding: .utf8))?
            .split(whereSeparator: \.isNewline).first, chosen.hasPrefix("/") {
            return URL(fileURLWithPath: String(chosen)).resolvingSymlinksInPath()
        }
        return support.appendingPathComponent("Saves").resolvingSymlinksInPath()
    }

    /// The profile most recently written to, whatever its game and user IDs are.
    private var gameSaves: URL {
        let fm = FileManager.default
        func children(_ url: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey],
                                         options: .skipsHiddenFiles)) ?? []
        }
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        let found = children(savesRoot)
            .flatMap { children($0.appendingPathComponent("saves")) }
            .flatMap(children)
            .filter { $0.lastPathComponent.hasPrefix("00000000-0000-0000-0000-") }
        return found.max { date($0) < date($1) } ?? savesRoot.appendingPathComponent(
            "7952987A/saves/0009000000000001/00000000-0000-0000-0000-00007952987a")
    }

    // 13: also looks for the game program you selected.
    private func gameIsRunning() -> Bool {
        var names = ["winmac.exe"]
        if let exe = UserDefaults.standard.string(forKey: "gameExePath"), !exe.isEmpty {
            names.append(URL(fileURLWithPath: exe).lastPathComponent.lowercased())
        }
        return names.contains { ModStore.processExists($0) }
    }

    /// Two warnings. "Yes" on the second one unlocks after 5 seconds.
    @MainActor
    private func confirmReplace(_ title: String) -> Bool {
        let first = NSAlert()
        first.alertStyle = .warning
        first.messageText = "This will remove your original save file"
        first.informativeText = "DO NOT USE THIS WITH OTHER GAMES’ SAVES.\n\nIt will be replaced with \"\(title)\".\nSave folder: \(gameSaves.path)\nA copy is kept in: \(folder.path)"
        first.addButton(withTitle: "Cancel")
        first.addButton(withTitle: "Continue")
        guard first.runModal() == .alertSecondButtonReturn else { return false }

        let second = NSAlert()
        second.alertStyle = .critical
        second.messageText = "Are you sure?"
        second.informativeText = "Your current progress in the game will be replaced."
        second.addButton(withTitle: "Cancel")
        let yes = second.addButton(withTitle: "Yes (5)")
        yes.isEnabled = false
        var left = 5
        let timer = Timer(timeInterval: 1, repeats: true) { timer in
            MainActor.assumeIsolated {
                left -= 1
                yes.title = left > 0 ? "Yes (\(left))" : "Yes"
                if left <= 0 {
                    yes.isEnabled = true
                    timer.invalidate()
                }
            }
        }
        // Common modes, so the countdown keeps running while the warning is open.
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        return second.runModal() == .alertSecondButtonReturn
    }

    /// Replaces the current save with one from the library. The old one is moved to the backups folder.
    private func install(_ archive: URL, title: String) {
        guard !working else { return }
        guard !gameIsRunning() else { message = "Close the game before installing a save."; return }
        guard confirmReplace(title) else { return }
        // The game may have been started while the warnings were open.
        guard !gameIsRunning() else { message = "Close the game before installing a save."; return }

        working = true
        Task { @MainActor in
        defer { working = false }
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            let status: Int32 = try await Task.detached {
                let tar = Process()
                tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                tar.arguments = ["-xf", archive.path, "-C", temp.path]
                try tar.run()
                tar.waitUntilExit()
                return tar.terminationStatus
            }.value
            guard status == 0 else { throw CocoaError(.fileReadCorruptFile) }

            // The zips are laid out differently, so find the save containers ("Name~id") wherever they are.
            var containers: [URL] = []
            let walker = fm.enumerator(at: temp, includingPropertiesForKeys: [.isDirectoryKey])
            while let url = walker?.nextObject() as? URL {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                if isDir && url.lastPathComponent.contains("~") {
                    containers.append(url)
                    walker?.skipDescendants()
                }
            }
            guard !containers.isEmpty else {
                message = "No save data found in that file. Nothing was changed."
                return
            }

            guard !gameIsRunning() else { message = "Close the game before installing a save."; return }
            let target = gameSaves
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Build the new save beside the old one, so a failed copy changes nothing.
            let staged = target.deletingLastPathComponent().appendingPathComponent("incoming-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: staged) }
            try fm.createDirectory(at: staged, withIntermediateDirectories: true)
            for container in containers {
                try fm.copyItem(at: container, to: staged.appendingPathComponent(container.lastPathComponent))
            }

            // Some saves lack the player and settings entries. Keep yours then; save slots are all replaced.
            for item in (try? fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)) ?? []
            where !item.lastPathComponent.hasPrefix("SARC") {
                let kind = item.lastPathComponent.components(separatedBy: "~")[0]
                if !containers.contains(where: { $0.lastPathComponent.components(separatedBy: "~")[0] == kind }) {
                    try fm.copyItem(at: item, to: staged.appendingPathComponent(item.lastPathComponent))
                }
            }

            // 12: the backup may be on another drive, so finish copying it before touching the save.
            let aside = target.deletingLastPathComponent().appendingPathComponent("replaced-\(UUID().uuidString)")
            let hadSave = fm.fileExists(atPath: target.path)
            if hadSave {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let kept = folder.appendingPathComponent("Before install \(Int(Date().timeIntervalSince1970))")
                let partial = folder.appendingPathComponent(".partial-\(UUID().uuidString)")
                defer { try? fm.removeItem(at: partial) }
                try fm.copyItem(at: target, to: partial)
                try fm.moveItem(at: partial, to: kept)
                try fm.moveItem(at: target, to: aside)
            }
            do { try fm.moveItem(at: staged, to: target) }
            catch {
                if hadSave { try? fm.moveItem(at: aside, to: target) }
                throw error
            }
            if hadSave { try? fm.removeItem(at: aside) }
            message = "Installed \(title). Start the game to check it."
        } catch {
            message = "Install failed: \(error.localizedDescription)"
        }
        reload()
        }
    }

    /// Saves a copy to Downloads without replacing anything there.
    private func download(_ url: URL) {
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        var target = downloads.appendingPathComponent(url.lastPathComponent)
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = downloads.appendingPathComponent(
                "\(url.deletingPathExtension().lastPathComponent) \(number).\(url.pathExtension)")
            number += 1
        }
        do {
            try FileManager.default.copyItem(at: url, to: target)
            message = "Downloaded \(target.lastPathComponent)."
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch { message = "Download failed: \(error.localizedDescription)" }
    }

    @AppStorage("saveBackupFolder") private var chosenFolder = ""

    /// Your chosen folder, or one in your home folder. Not Documents, which iCloud may sync.
    private var folder: URL {
        chosenFolder.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("WinMac Save Backups")
            : URL(fileURLWithPath: chosenFolder)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // A backup inside the saves folder would end up copying itself.
        let saves = savesRoot.path
        let picked = url.resolvingSymlinksInPath().path
        if picked == saves || picked.hasPrefix(saves + "/") {
            message = "Choose a folder outside your saves folder."
            return
        }
        chosenFolder = url.path
        message = "Backups will be saved there from now on."
        reload()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Files").font(.title2.bold())
            Label("Don’t add other games’ saves here, or you could lose progress.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text("Close the game first so the copy is complete.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Back Up Saves Now", action: backUp)
                    .disabled(working)
                Button("Open Backups Folder") {
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(folder)
                }
                if working { ProgressView().controlSize(.small) }
            }
            HStack {
                Text("Backups go to: \(folder.path)")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Button("Change Folder…", action: chooseFolder)
                    .controlSize(.small)
                    .disabled(working)
            }
            if !message.isEmpty { Text(message).font(.callout) }
            Divider()
            Text("Shared Save Files").font(.headline)
            Picker("Completion", selection: $range) {
                ForEach(Self.ranges.indices, id: \.self) { Text(Self.ranges[$0].name).tag($0) }
            }
            .pickerStyle(.segmented)
            if shown.isEmpty {
                Text("No save files in this range.").foregroundStyle(.secondary)
            } else {
                List(shown, id: \.url) { save in
                    HStack {
                        Text(save.percent == 0 ? "Prologue" : "\(save.percent)%").monospacedDigit().frame(width: 70, alignment: .leading)
                        Text(save.title)
                        Spacer()
                        Button("Install") { install(save.url, title: save.title) }
                        Button("Download") { download(save.url) }
                    }
                }
            }
            Divider()
            Text("Your Backups").font(.headline)
            if backups.isEmpty {
                Text("No backups yet.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(backups, id: \.self) { url in
                    HStack {
                        Text(url.lastPathComponent)
                        Spacer()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                }
            }
        }
        .padding(20)
        .onAppear(perform: reload)
    }

    private func reload() {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        backups = items.sorted { made($0) > made($1) }
    }

    /// When a backup was made, read from its name.
    private func made(_ url: URL) -> Date {
        let name = url.lastPathComponent
        if name.hasPrefix("Before install "), let seconds = Double(name.dropFirst(15)) {
            return Date(timeIntervalSince1970: seconds)
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        if name.hasPrefix("Saves "), let date = format.date(from: String(name.dropFirst(6))) { return date }
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    private func backUp() {
        let source = savesRoot
        // A moved saves folder may now contain the backups folder.
        guard !(folder.resolvingSymlinksInPath().path + "/").hasPrefix(source.path + "/") else {
            message = "Choose a backups folder outside your saves folder."
            return
        }
        guard FileManager.default.fileExists(atPath: source.path) else {
            message = "No saves found at \(source.path)."
            return
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let target = folder.appendingPathComponent("Saves \(format.string(from: Date()))")
        let parent = folder
        working = true
        Task {
            let error: String? = await Task.detached {
                do {
                    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: source, to: target)
                    return nil
                } catch { return error.localizedDescription }
            }.value
            working = false
            message = error.map { "Backup failed: \($0)" } ?? "Backed up to \(target.lastPathComponent)."
            reload()
        }
    }
}
