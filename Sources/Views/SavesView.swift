import AppKit
import SwiftUI

private enum SavesTab: String, CaseIterable, Identifiable {
    case editor = "Save Editor"
    case presets = "Save Presets"
    case backups = "Backups"

    var id: String { rawValue }
}

/// Manages WinMac save files with three dedicated sections: Save Editor, Save Presets, and Backups.
struct SavesView: View {
    @State private var tab: SavesTab = .editor
    @State private var backups: [URL] = []
    @State private var message = ""
    @State private var working = false
    @State private var range = 0

    // Save Editor state
    @State private var activeSaveURL: URL?
    @State private var slotName: String = ""
    @State private var missionTitle: String = ""
    @State private var completionPct: Double = 0
    @State private var saveSizeBytes: Int = 0
    @State private var saveModified: Date?
    @State private var cashSearchText: String = ""
    @State private var cashReplaceText: String = ""
    @State private var cashMatches: [Int] = []
    @State private var editorStatus: String = ""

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

    private func gameIsRunning() -> Bool {
        var names = ["winmac.exe"]
        if let exe = UserDefaults.standard.string(forKey: "gameExePath"), !exe.isEmpty {
            names.append(URL(fileURLWithPath: exe).lastPathComponent.lowercased())
        }
        return names.contains { ModStore.processExists($0) }
    }

    @AppStorage("saveBackupFolder") private var chosenFolder = ""

    private var folder: URL {
        chosenFolder.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("WinMac Save Backups")
            : URL(fileURLWithPath: chosenFolder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Save Files",
                subtitle: "Edit your active save, switch presets, or back up progress."
            ) {
                Picker("Section", selection: Binding(
                    get: { tab },
                    set: { next in
                        guard next != tab else { return }
                        withAnimation(.easeOut(duration: 0.16)) { tab = next }
                    }
                )) {
                    ForEach(SavesTab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
            }

            Group {
                switch tab {
                case .editor:
                    editorView.transition(.opacity)
                case .presets:
                    presetsView.transition(.opacity)
                case .backups:
                    backupsView.transition(.opacity)
                }
            }
            .padding(24)
        }
        .onAppear(perform: reload)
    }

    // MARK: - Save Editor

    private var editorView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let url = activeSaveURL {
                    // Compact active save header bar with visual completion bar
                    SectionSurface(padding: 14) {
                        VStack(spacing: 10) {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.text.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 38, height: 38)
                                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accent.opacity(0.14)))
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        Text(slotName.isEmpty ? "Active Save" : slotName)
                                            .font(.subheadline.weight(.semibold))
                                        StatusBadge(text: String(format: "%.1f%%", completionPct), color: Theme.accent)
                                    }
                                    Text(url.lastPathComponent + " · " + ByteCountFormatter.string(fromByteCount: Int64(saveSizeBytes), countStyle: .file)
                                         + (saveModified.map { " · Updated \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Choose File…", action: pickSaveFile)
                                    .controlSize(.small)
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                } label: {
                                    Image(systemName: "folder")
                                }
                                .controlSize(.small)
                                .help("Show in Finder")
                                Button {
                                    loadActiveSave(from: url)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                }
                                .controlSize(.small)
                                .help("Reload save")
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule().fill(Theme.accent)
                                        .frame(width: geo.size.width * min(1.0, max(0.0, completionPct / 100.0)))
                                }
                            }
                            .frame(height: 5)
                        }
                    }

                    // Side-by-side two-column workspace: Metadata Editor + Value Scanner
                    HStack(alignment: .top, spacing: 14) {
                        SectionSurface(title: "Save Details", systemImage: "square.and.pencil") {
                            VStack(alignment: .leading, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Mission / Slot Title")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    TextField("Mission title…", text: $missionTitle)
                                        .textFieldStyle(.roundedBorder)
                                        .controlSize(.small)
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("Completion")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(String(format: "%.2f%%", completionPct))
                                            .font(.callout.weight(.bold).monospacedDigit())
                                            .foregroundStyle(Theme.accent)
                                    }
                                    Slider(value: $completionPct, in: 0...100, step: 0.01)
                                        .tint(Theme.accent)
                                        .controlSize(.small)
                                    HStack(spacing: 6) {
                                        ForEach([25.0, 50.0, 75.0, 100.0], id: \.self) { pct in
                                            Button("\(Int(pct))%") {
                                                withAnimation(.easeOut(duration: 0.14)) { completionPct = pct }
                                            }
                                            .controlSize(.small)
                                            .frame(maxWidth: .infinity)
                                        }
                                    }
                                }

                                Divider().opacity(0.6)

                                HStack {
                                    Button("Save Changes (Auto-Backup)") {
                                        writeHeaderChanges()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Theme.accent)
                                    .controlSize(.small)
                                    .disabled(gameIsRunning())
                                    Spacer()
                                }
                                if gameIsRunning() {
                                    InlineNotice("Close the game before editing your save.", tone: .warning)
                                }
                            }
                        }

                        SectionSurface(title: "Value Scanner", systemImage: "magnifyingglass") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Find exact 32-bit integer values (such as cash) and replace matches safely with an automatic backup.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 8) {
                                    TextField("Current value (e.g. 24500)", text: $cashSearchText)
                                        .textFieldStyle(.roundedBorder)
                                        .controlSize(.small)
                                    Button("Scan") { scanIntegerValue() }
                                        .controlSize(.small)
                                }
                                if !cashMatches.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("\(cashMatches.count) match(es): " + cashMatches.prefix(6).map { String(format: "0x%X", $0) }.joined(separator: ", "))
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.04)))
                                        HStack(spacing: 8) {
                                            TextField("New value (e.g. 500000)", text: $cashReplaceText)
                                                .textFieldStyle(.roundedBorder)
                                                .controlSize(.small)
                                            Button("Replace (\(cashMatches.count))") { replaceIntegerMatches() }
                                                .buttonStyle(.borderedProminent)
                                                .tint(.orange)
                                                .controlSize(.small)
                                                .disabled(gameIsRunning() || cashMatches.count > 25)
                                        }
                                    }
                                } else {
                                    Text("Tip: use a distinct value so fewer memory offsets match.")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .padding(.top, 4)
                                }
                            }
                        }
                    }

                    if !editorStatus.isEmpty {
                        InlineStatusText(
                            message: editorStatus,
                            isWarning: editorStatus.hasPrefix("Failed") || editorStatus.hasPrefix("Close")
                        )
                    }
                } else {
                    EmptyStatePanel(
                        icon: "doc.questionmark",
                        title: "No active save file found",
                        message: "Launch the game and create a save, or choose a save file manually.",
                        minHeight: 260
                    ) {
                        Button("Choose Save File…", action: pickSaveFile)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                }
            }
        }
    }

    // MARK: - Save Presets

    private var presetsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            InlineNotice("Your current save is backed up automatically before replacing. Only install matching game saves.", tone: .warning)

            HStack(spacing: 12) {
                Picker("Completion", selection: $range) {
                    ForEach(Self.ranges.indices, id: \.self) { Text(Self.ranges[$0].name).tag($0) }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)

                if !message.isEmpty {
                    InlineStatusText(message: message)
                }
            }

            if shown.isEmpty {
                EmptyStatePanel(
                    icon: "externaldrive",
                    title: "No save presets in this range",
                    message: "Pick a different completion percentage range above."
                )
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                        ForEach(shown, id: \.url) { save in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .firstTextBaseline) {
                                    StatusBadge(
                                        text: save.percent == 0 ? "Prologue" : "\(save.percent)%",
                                        color: save.percent == 100 ? .green : Theme.accent
                                    )
                                    Spacer()
                                }
                                Text(save.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                // Tiny milestone progress bar
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.08))
                                        Capsule().fill(save.percent == 100 ? Color.green : Theme.accent)
                                            .frame(width: geo.size.width * (Double(save.percent) / 100.0))
                                    }
                                }
                                .frame(height: 3.5)

                                HStack(spacing: 8) {
                                    Button("Install") { install(save.url, title: save.title) }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                        .disabled(working)
                                    Button("Download") { download(save.url) }
                                        .controlSize(.small)
                                    Spacer()
                                }
                            }
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Backups

    private var backupsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionSurface(padding: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Backup Archive").font(.subheadline.weight(.semibold))
                            StatusBadge(text: "\(backups.count) saved", color: backups.isEmpty ? .secondary : Theme.accent)
                        }
                        Text(folder.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button("Change Folder…", action: chooseFolder)
                        .controlSize(.small)
                        .disabled(working)
                    Button("Open Folder") {
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(folder)
                    }
                    .controlSize(.small)
                    Button("Back Up Now", action: backUp)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(working)
                }
            }

            if !message.isEmpty {
                InlineStatusText(message: message)
            }

            if backups.isEmpty {
                EmptyStatePanel(
                    icon: "externaldrive.badge.timemachine",
                    title: "No backups yet",
                    message: "Close the game before backing up so every save file is copied cleanly."
                )
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Text("BACKUP")
                        Spacer()
                        Text("MODIFIED")
                            .frame(width: 150, alignment: .trailing)
                        Text("")
                            .frame(width: 110)
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    Divider().opacity(0.6)

                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(backups.enumerated()), id: \.element) { idx, url in
                                if idx > 0 {
                                    Divider().opacity(0.55).padding(.leading, 14)
                                }
                                let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                                HStack(spacing: 10) {
                                    Image(systemName: "archivebox.fill")
                                        .font(.caption)
                                        .foregroundStyle(Theme.accent)
                                    Text(url.lastPathComponent)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(modDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 150, alignment: .trailing)
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                        .controlSize(.small)
                                        .frame(width: 110, alignment: .trailing)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .modifier(SubtleHoverRow())
                            }
                        }
                    }
                }
                .background(Theme.cardFill)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            }
        }
    }

    // MARK: - Save Editor Logic

    private func newestSaveFile() -> URL? {
        var best: (Date, URL)?
        let walker = FileManager.default.enumerator(at: savesRoot, includingPropertiesForKeys: [.contentModificationDateKey])
        while let file = walker?.nextObject() as? URL {
            guard file.lastPathComponent == "0", file.path.contains("/SARC"),
                  let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { continue }
            if best == nil || date > best!.0 { best = (date, file) }
        }
        return best?.1
    }

    private func pickSaveFile() {
        let panel = NSOpenPanel()
        panel.title = "Select a save file (usually named 0 inside SARC*)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = gameSaves
        if panel.runModal() == .OK, let url = panel.url {
            loadActiveSave(from: url)
        }
    }

    private func loadActiveSave(from url: URL) {
        guard let data = try? Data(contentsOf: url), data.count >= 0x160 else {
            editorStatus = "Failed to read save header from \(url.lastPathComponent)."
            return
        }
        activeSaveURL = url
        saveSizeBytes = data.count
        saveModified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate

        let bytes = [UInt8](data)
        var units: [UInt16] = []
        for i in stride(from: 0x28, to: 0x120, by: 2) {
            let unit = UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
            if unit == 0 { break }
            units.append(unit)
        }
        missionTitle = String(decoding: units, as: UTF16.self)

        var slotBytes: [UInt8] = []
        for i in 0x128..<0x148 {
            if bytes[i] == 0 { break }
            slotBytes.append(bytes[i])
        }
        slotName = String(decoding: slotBytes, as: UTF8.self)

        let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[0x158 + $1]) << (8 * $1) }
        let pct = Double(Float(bitPattern: bits))
        completionPct = (pct >= 0 && pct <= 100) ? (pct * 100).rounded() / 100 : 0
        cashMatches = []
        editorStatus = ""
    }

    private func backupSingleFile(_ url: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dst = folder.appendingPathComponent("Edited-\(Int(Date().timeIntervalSince1970))-\(url.lastPathComponent)")
        try fm.copyItem(at: url, to: dst)
        return dst
    }

    private func writeHeaderChanges() {
        guard let url = activeSaveURL else { return }
        guard !gameIsRunning() else { editorStatus = "Close the game before editing your save."; return }
        do {
            let backup = try backupSingleFile(url)
            var data = try Data(contentsOf: url)
            guard data.count >= 0x160 else { editorStatus = "Failed: save file too small."; return }

            // Write UTF-16LE mission title into 0x28..0x120 (zero-padded).
            let maxUnits = (0x120 - 0x28) / 2 - 1
            let units = Array(missionTitle.utf16.prefix(maxUnits))
            for i in 0x28..<0x120 { data[i] = 0 }
            for (idx, unit) in units.enumerated() {
                let off = 0x28 + idx * 2
                data[off] = UInt8(unit & 0xFF)
                data[off + 1] = UInt8((unit >> 8) & 0xFF)
            }

            // Write float32 completion percentage at 0x158.
            let clamped = Float(max(0, min(100, completionPct)))
            let bits = clamped.bitPattern
            for i in 0..<4 {
                data[0x158 + i] = UInt8((bits >> (8 * i)) & 0xFF)
            }

            try data.write(to: url, options: .atomic)
            loadActiveSave(from: url)
            editorStatus = "Saved! Backup created: \(backup.lastPathComponent)"
            reloadBackupsOnly()
        } catch {
            editorStatus = "Failed to save: \(error.localizedDescription)"
        }
    }

    private func scanIntegerValue() {
        guard let url = activeSaveURL,
              let target = Int32(cashSearchText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let data = try? Data(contentsOf: url) else {
            editorStatus = "Enter a valid integer value to scan."
            return
        }
        let needle = withUnsafeBytes(of: target.littleEndian) { Data($0) }
        var hits: [Int] = []
        var offset = 0x160
        while offset + 4 <= data.count {
            if let found = data.range(of: needle, in: offset..<data.count) {
                hits.append(found.lowerBound)
                offset = found.lowerBound + 4
                if hits.count >= 50 { break }
            } else {
                break
            }
        }
        cashMatches = hits
        editorStatus = hits.isEmpty ? "No exact 32-bit matches found for \(target)." : "Found \(hits.count) match(es) for \(target)."
    }

    private func replaceIntegerMatches() {
        guard let url = activeSaveURL, !cashMatches.isEmpty,
              let newVal = Int32(cashReplaceText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            editorStatus = "Enter a valid new integer value."
            return
        }
        guard !gameIsRunning() else { editorStatus = "Close the game before editing your save."; return }
        do {
            let backup = try backupSingleFile(url)
            var data = try Data(contentsOf: url)
            let bytes = withUnsafeBytes(of: newVal.littleEndian) { Array($0) }
            for off in cashMatches where off + 4 <= data.count {
                for i in 0..<4 { data[off + i] = bytes[i] }
            }
            try data.write(to: url, options: .atomic)
            let count = cashMatches.count
            loadActiveSave(from: url)
            editorStatus = "Replaced \(count) value(s) with \(newVal). Backup: \(backup.lastPathComponent)"
            reloadBackupsOnly()
        } catch {
            editorStatus = "Failed to replace values: \(error.localizedDescription)"
        }
    }

    // MARK: - Presets & Backups Logic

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
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        return second.runModal() == .alertSecondButtonReturn
    }

    private func install(_ archive: URL, title: String) {
        guard !working else { return }
        guard !gameIsRunning() else { message = "Close the game before installing a save."; return }
        guard confirmReplace(title) else { return }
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
                let staged = target.deletingLastPathComponent().appendingPathComponent("incoming-\(UUID().uuidString)")
                defer { try? fm.removeItem(at: staged) }
                try fm.createDirectory(at: staged, withIntermediateDirectories: true)
                for container in containers {
                    try fm.copyItem(at: container, to: staged.appendingPathComponent(container.lastPathComponent))
                }

                for item in (try? fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)) ?? []
                where !item.lastPathComponent.hasPrefix("SARC") {
                    let kind = item.lastPathComponent.components(separatedBy: "~")[0]
                    if !containers.contains(where: { $0.lastPathComponent.components(separatedBy: "~")[0] == kind }) {
                        try fm.copyItem(at: item, to: staged.appendingPathComponent(item.lastPathComponent))
                    }
                }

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

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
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

    private func reloadBackupsOnly() {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        backups = items.sorted { made($0) > made($1) }
    }

    private func reload() {
        reloadBackupsOnly()
        if let newest = newestSaveFile() {
            loadActiveSave(from: newest)
        }
    }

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
            reloadBackupsOnly()
        }
    }
}
