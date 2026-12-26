import AppKit
import SwiftUI

struct ModKeybindConfig: Codable, Equatable {
    var modsHudKey: String = "f2"
    var sixmMenuKey: String = "f8"
    var sixmConsoleKey: String = "f9"
    var vincoMenuKey: String = "f4"
}

private struct ExternalKeybind: Identifiable, Sendable {
    enum Source: Sendable {
        case ini(url: URL, key: String)
        case script(url: URL, originalKey: String)
        case readOnly
    }

    let id: String
    let modName: String
    let action: String
    let sourceLabel: String
    let source: Source
    var value: String

    var isEditable: Bool {
        if case .readOnly = source { return false }
        return true
    }
}

private struct BinaryKeyHint: Identifiable, Sendable {
    let id: String
    let modName: String
    let hints: String
}

struct KeybindsView: View {
    @ObservedObject var store: ModStore
    @State private var external: [ExternalKeybind] = []
    @State private var binaryHints: [BinaryKeyHint] = []
    @State private var scanning = false
    @State private var statusMessage = ""
    @State private var searchText = ""

    private static let loaderKeys = [
        "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12"
    ]

    private static let modKeys = [
        "auto", "none",
        "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
        "Home", "End", "Page Up", "Page Down", "PageUp", "PageDown", "Delete", "Insert", "Pause", "Scroll Lock",
        "B", "C", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R",
        "T", "U", "V", "X", "Y", "Z",
    ]

    private var filteredExternalIndices: [Int] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Array(external.indices) }
        return external.indices.filter {
            let item = external[$0]
            return item.modName.localizedCaseInsensitiveContains(q)
                || item.action.localizedCaseInsensitiveContains(q)
                || item.value.localizedCaseInsensitiveContains(q)
                || item.sourceLabel.localizedCaseInsensitiveContains(q)
        }
    }

    private var conflicts: [String] {
        var map: [String: [String]] = [:]
        func add(_ raw: String, _ label: String) {
            let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if norm.isEmpty || norm == "auto" || norm == "none" || norm == "0" || norm == "false" || norm == "true" { return }
            map[norm, default: []].append(label)
        }
        add(store.keybinds.modsHudKey, "Mod Status HUD")
        add(store.keybinds.sixmMenuKey, "Online / SixM Menu")
        add(store.keybinds.sixmConsoleKey, "Online / SixM Console")
        for item in external {
            add(item.value, "\(item.modName): \(item.action)")
        }
        return map
            .filter { $0.value.count > 1 }
            .sorted { $0.key < $1.key }
            .map { "\($0.key.uppercased()) is used by \($0.value.joined(separator: ", "))" }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keybinds")
                            .font(.title2.weight(.bold))
                        Text("Deep-scans `.ini`, `.cfg`, `.json`, `.toml`, `.lua`/`.luau` scripts, and `.asi`/`.dll` plugins inside `mods/`.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("This feature is experimental and can corrupt mod config or script files.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if scanning {
                        ProgressView().controlSize(.small)
                    }
                    Button("Rescan") { loadAll() }
                        .controlSize(.small)
                        .disabled(scanning)
                    Button("Save All") { saveAll() }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .controlSize(.small)
                        .disabled(scanning)
                }

                TextField("Filter by mod, action, file, or key…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)

                if !conflicts.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("\(conflicts.count) keybind conflict\(conflicts.count == 1 ? "" : "s") detected")
                                .font(.subheadline.weight(.semibold))
                        }
                        ForEach(conflicts, id: \.self) { line in
                            Text("• \(line)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.32), lineWidth: 1))
                }

                // Built-in loader hotkeys
                VStack(alignment: .leading, spacing: 10) {
                    Text("Mod Loader & Online").font(.headline)
                    loaderKeyRow("Mod Status HUD (global overlay)", selection: $store.keybinds.modsHudKey)
                    Divider()
                    loaderKeyRow("Online / SixM Menu", selection: $store.keybinds.sixmMenuKey)
                    Divider()
                    loaderKeyRow("Online / SixM Console", selection: $store.keybinds.sixmConsoleKey)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))

                // Auto-discovered keybinds grouped by mod
                let indices = filteredExternalIndices
                if !indices.isEmpty {
                    let grouped = Dictionary(grouping: indices, by: { external[$0].modName })
                    ForEach(grouped.keys.sorted(), id: \.self) { modName in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(modName).font(.headline)
                                Spacer()
                                if let first = grouped[modName]?.first {
                                    Text(external[first].sourceLabel)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            let groupIdx = grouped[modName] ?? []
                            ForEach(Array(groupIdx.enumerated()), id: \.element) { pos, idx in
                                if pos > 0 { Divider() }
                                HStack {
                                    Text(external[idx].action)
                                        .font(.body)
                                    Spacer()
                                    if external[idx].isEditable {
                                        Picker("", selection: $external[idx].value) {
                                            ForEach(optionsIncluding(external[idx].value), id: \.self) { opt in
                                                Text(opt).tag(opt)
                                            }
                                        }
                                        .labelsHidden()
                                        .frame(width: 150)
                                        .controlSize(.small)
                                    } else {
                                        Text(external[idx].value)
                                            .font(.caption.weight(.semibold).monospaced())
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                    }
                } else if !scanning {
                    Text(external.isEmpty ? "No mod keybind configs found in your `mods/` folder." : "No keybinds match your filter.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                }

                // Read-only DLL/ASI binary hint inspector
                if !binaryHints.isEmpty && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("Binary Plugin Key Hints (scanned up to 16 MB — read-only)")
                                .font(.headline)
                        }
                        ForEach(binaryHints) { hint in
                            HStack {
                                Text(hint.modName).font(.callout.weight(.medium))
                                Spacer()
                                Text(hint.hints)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                }

                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(statusMessage.hasPrefix("Failed") ? Color.orange : Theme.accent)
                }

                HStack {
                    Button("Reset Loader Keys to Default") {
                        store.keybinds = ModKeybindConfig()
                        store.saveKeybinds()
                        ModHUD.shared.updateHudKey(store.keybinds.modsHudKey)
                        statusMessage = "Reset loader keybinds to defaults (F2, F8, F9)."
                    }
                    .controlSize(.small)
                    Spacer()
                    Text("Mac tip: press Fn + F-key unless standard function keys are enabled.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(24)
        }
        .onAppear(perform: loadAll)
        .onChange(of: store.modsDir) { loadAll() }
    }

    private func loaderKeyRow(_ title: String, selection: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker("", selection: selection) {
                ForEach(Self.loaderKeys, id: \.self) { key in
                    Text(key.uppercased()).tag(key)
                }
            }
            .labelsHidden()
            .frame(width: 110)
            .controlSize(.small)
        }
    }

    private func optionsIncluding(_ current: String) -> [String] {
        if Self.modKeys.contains(where: { $0.caseInsensitiveCompare(current) == .orderedSame }) {
            return Self.modKeys
        }
        return [current] + Self.modKeys
    }

    private func loadAll() {
        guard let mods = store.modsDir else {
            external = []
            binaryHints = []
            return
        }
        let installedSnapshot = store.installedMods.map { ($0.id, $0.fileName, $0.url, $0.enabled) }
        scanning = true
        Task.detached(priority: .userInitiated) {
            let result = KeybindScanner.performDeepScan(mods: mods, installed: installedSnapshot)
            await MainActor.run {
                self.external = result.external
                self.binaryHints = result.hints
                self.scanning = false
            }
        }
    }

    private func saveAll() {
        store.saveKeybinds()
        ModHUD.shared.updateHudKey(store.keybinds.modsHudKey)

        var iniBatches: [URL: [String: String]] = [:]
        var scriptChanges: [(URL, String)] = []
        var errors: [String] = []

        for item in external {
            switch item.source {
            case .ini(let url, let key):
                iniBatches[url, default: [:]][key.lowercased()] = item.value
            case .script(let url, _):
                scriptChanges.append((url, item.value))
            case .readOnly:
                break
            }
        }

        for (url, updates) in iniBatches {
            if let err = writeIniKeys(url, updates: updates) {
                errors.append("\(url.lastPathComponent): \(err)")
            }
        }

        for (url, newKey) in scriptChanges {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                var updated = text.replacingOccurrences(
                    of: #"\bkey\s*=\s*"[^"]+""#,
                    with: "key = \"\(newKey)\"",
                    options: .regularExpression
                )
                if url.lastPathComponent.lowercased() == "homestead.luau" {
                    updated = updated.replacingOccurrences(
                        of: #"Homestead \([^)]+\)"#,
                        with: "Homestead (\(newKey))",
                        options: .regularExpression
                    )
                }
                do {
                    try updated.write(to: url, atomically: true, encoding: .utf8)
                } catch {
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }

        if errors.isEmpty {
            statusMessage = "Saved all keybinds! Mod HUD hotkey updated live; restart the game for mod config changes."
        } else {
            statusMessage = "Failed: " + errors.joined(separator: " · ")
        }
    }

    private func writeIniKeys(_ url: URL, updates: [String: String]) -> String? {
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            var lines = text.components(separatedBy: .newlines)
            var seen = Set<String>()
            for i in lines.indices {
                let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") || trimmed.hasPrefix("[") { continue }
                guard let eq = lines[i].firstIndex(of: "=") else { continue }
                let k = lines[i][..<eq].trimmingCharacters(in: .whitespaces).lowercased()
                if let newVal = updates[k] {
                    let lhs = lines[i][..<eq].trimmingCharacters(in: .whitespaces)
                    lines[i] = "\(lhs)=\(newVal)"
                    seen.insert(k)
                }
            }
            for (k, v) in updates where !seen.contains(k) {
                lines.append("\(k)=\(v)")
            }
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

private enum KeybindScanner {
    static func isKeybindName(_ key: String) -> Bool {
        let lower = key.lowercased()
        if lower.hasSuffix("_pad") || lower.contains("pad_combo") || lower.contains("gamepad") || lower.contains("controller") { return false }
        return lower == "key"
            || lower.hasSuffix("_key")
            || lower.hasSuffix("hotkey")
            || lower.hasSuffix("_bind")
            || lower.hasSuffix("keybind")
            || lower.contains("toggle_key")
            || lower.contains("menu_key")
            || lower.contains("console_key")
            || lower.contains("reload_key")
            || lower.contains("open_key")
            || lower.contains("close_key")
            || lower.contains("shortcut")
    }

    static func prettyActionName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .capitalized
    }

    static func performDeepScan(
        mods: URL,
        installed: [(id: String, fileName: String, url: URL, enabled: Bool)]
    ) -> (external: [ExternalKeybind], hints: [BinaryKeyHint]) {
        let fm = FileManager.default
        let skipDirs: Set<String> = [
            "artwork", "locales", "override", "pricedown", "xmas", "thumbs",
            "examples", "lib", ".disabled", ".parked-for-online", ".sixm-ui", "vise-licenses"
        ]

        var found: [ExternalKeybind] = []
        var modsWithConfigs = Set<String>()

        func walk(_ dir: URL, depth: Int) -> [URL] {
            guard depth <= 3 else { return [] }
            let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            var files: [URL] = []
            for url in entries {
                let name = url.lastPathComponent.lowercased()
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDir {
                    if skipDirs.contains(name) || name.hasPrefix(".") { continue }
                    files += walk(url, depth: depth + 1)
                } else {
                    files.append(url)
                }
            }
            return files
        }

        let allFiles = walk(mods, depth: 0).sorted { $0.path < $1.path }

        // 1. Scan .ini / .cfg / .toml files
        for url in allFiles where ["ini", "cfg", "toml"].contains(url.pathExtension.lowercased()) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parent = url.deletingLastPathComponent().lastPathComponent
            let modName: String
            if url.deletingLastPathComponent().path == mods.path || parent.lowercased() == "plugins" {
                modName = url.deletingPathExtension().lastPathComponent
            } else {
                modName = parent
            }
            let relLabel = url.path.replacingOccurrences(of: mods.path + "/", with: "mods/")

            for line in text.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") || trimmed.hasPrefix("[") { continue }
                guard let eq = trimmed.firstIndex(of: "=") else { continue }
                let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
                var val = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
                let lowerKey = key.lowercased()
                if lowerKey.hasPrefix("keybind.") {
                    let parts = val.split(separator: "|").map(String.init)
                    if parts.count >= 6 {
                        modsWithConfigs.insert(modName.lowercased())
                        found.append(ExternalKeybind(
                            id: "\(url.path)::\(lowerKey)",
                            modName: modName,
                            action: "\(parts[4]) → \(parts[5])",
                            sourceLabel: relLabel,
                            source: .readOnly,
                            value: parts[0]
                        ))
                    }
                    continue
                }
                guard isKeybindName(key), !val.isEmpty, val.count <= 24 else { continue }
                if ["0", "1", "true", "false"].contains(val.lowercased()) { continue }
                modsWithConfigs.insert(modName.lowercased())
                found.append(ExternalKeybind(
                    id: "\(url.path)::\(lowerKey)",
                    modName: modName,
                    action: prettyActionName(key),
                    sourceLabel: relLabel,
                    source: .ini(url: url, key: key),
                    value: val
                ))
            }
        }

        // 2. Scan .json files for hotkey/keybind fields (read-only)
        for url in allFiles where url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url), data.count < 512 * 1024,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let modName = url.deletingPathExtension().lastPathComponent
            let relLabel = url.path.replacingOccurrences(of: mods.path + "/", with: "mods/")
            for (k, v) in obj where isKeybindName(k) {
                if let str = v as? String, !str.isEmpty, str.count <= 24 {
                    modsWithConfigs.insert(modName.lowercased())
                    found.append(ExternalKeybind(
                        id: "\(url.path)::\(k.lowercased())",
                        modName: modName,
                        action: prettyActionName(k),
                        sourceLabel: relLabel,
                        source: .readOnly,
                        value: str
                    ))
                }
            }
        }

        // 3. Scan .lua / .luau scripts inside mods/scripts/ for `key = "..."`
        for url in allFiles where ["lua", "luau"].contains(url.pathExtension.lowercased()) && url.path.contains("/scripts/") {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let range = text.range(of: #"\bkey\s*=\s*"([A-Za-z0-9_]+)"#, options: .regularExpression) else { continue }
            let match = String(text[range])
            guard let val = match.split(separator: "\"").dropFirst().first.map(String.init) else { continue }
            let modName = url.deletingPathExtension().lastPathComponent
            let relLabel = url.path.replacingOccurrences(of: mods.path + "/", with: "mods/")
            modsWithConfigs.insert(modName.lowercased())
            found.append(ExternalKeybind(
                id: "\(url.path)::script_key",
                modName: "\(modName) (Script)",
                action: "Open / Toggle Key",
                sourceLabel: relLabel,
                source: .script(url: url, originalKey: val),
                value: val
            ))
        }

        // 4. Fast raw-byte binary scan (up to 8 MB) for enabled plugins without config keybinds
        var hints: [BinaryKeyHint] = []
        let skipNames: Set<String> = [
            "vise_core.dll", "xinput1_4.dll", "sixm.dll", "sixm_host.dll",
            "vicelua.asi", "vise-luau.asi", "vise-vfs.asi", "vise-textures.asi",
            "vise-mnk.asi", "vise-menu.asi"
        ]
        for mod in installed where mod.enabled {
            let lower = mod.fileName.lowercased()
            let base = mod.url.deletingPathExtension().lastPathComponent.lowercased()
            if skipNames.contains(lower) || modsWithConfigs.contains(base) { continue }
            let detected = scanBinaryKeyHintsFast(mod.url)
            if !detected.isEmpty {
                hints.append(BinaryKeyHint(id: mod.id, modName: mod.fileName, hints: detected.joined(separator: " · ")))
            }
        }
        hints.sort { $0.modName.localizedCaseInsensitiveCompare($1.modName) == .orderedAscending }
        return (found, hints)
    }

    private static let keyTokens: Set<String> = [
        "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
        "VK_F1", "VK_F2", "VK_F3", "VK_F4", "VK_F5", "VK_F6", "VK_F7", "VK_F8", "VK_F9", "VK_F10", "VK_F11", "VK_F12",
        "ImGuiKey_F1", "ImGuiKey_F2", "ImGuiKey_F3", "ImGuiKey_F4", "ImGuiKey_F5", "ImGuiKey_F6",
        "ImGuiKey_F7", "ImGuiKey_F8", "ImGuiKey_F9", "ImGuiKey_F10", "ImGuiKey_F11", "ImGuiKey_F12",
        "Insert", "Delete", "PageUp", "PageDown", "Home", "End", "ScrollLock"
    ]

    @inline(__always)
    private static func isWordByte(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) // 0-9
            || (b >= 0x41 && b <= 0x5A) // A-Z
            || (b >= 0x61 && b <= 0x7A) // a-z
            || b == 0x5F // _
    }

    private static func scanBinaryKeyHintsFast(_ url: URL) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 8 * 1024 * 1024), !data.isEmpty else { return [] }

        var found: [String] = []
        var seen = Set<String>()

        data.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let count = raw.count
            var i = 0
            while i < count && found.count < 8 {
                if !isWordByte(ptr[i]) {
                    i += 1
                    continue
                }
                let start = i
                while i < count && isWordByte(ptr[i]) {
                    i += 1
                }
                let len = i - start
                guard len >= 2 && len <= 12 else { continue }
                let first = ptr[start]
                // Quick reject before building String: F, V, I, D, P, H, E, S
                guard first == 0x46 || first == 0x56 || first == 0x49 || first == 0x44
                    || first == 0x50 || first == 0x48 || first == 0x45 || first == 0x53 else {
                    continue
                }
                let slice = UnsafeBufferPointer(start: ptr + start, count: len)
                let token = String(decoding: slice, as: UTF8.self)
                if keyTokens.contains(token) {
                    let clean = token
                        .replacingOccurrences(of: "ImGuiKey_", with: "")
                        .replacingOccurrences(of: "VK_", with: "")
                    if seen.insert(clean).inserted {
                        found.append(clean)
                    }
                }
            }
        }
        return found
    }
}
