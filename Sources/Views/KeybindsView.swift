import AppKit
import SwiftUI

struct ModKeybindConfig: Codable, Equatable {
    var modsHudKey: String = "f2"
    var sixmMenuKey: String = "f8"
    var sixmConsoleKey: String = "f9"
    var vincoMenuKey: String = "f4"
}

struct KeybindsView: View {
    private enum Scope: String, CaseIterable, Identifiable {
        case grouped = "By Mod"
        case diagnostics = "DLL & Scan Diagnostics"
        var id: String { rawValue }
    }

    @ObservedObject var store: ModStore
    @State private var scope: Scope = .grouped
    @State private var bindings: [DiscoveredKeybind] = []
    @State private var binaryReports: [BinaryScanReport] = []
    @State private var filesScanned = 0
    @State private var lastScanMs = 0
    @State private var scanning = false
    @State private var statusMessage = ""
    @State private var searchText = ""
    @State private var selectedKeyId: String? = "f8"
    @State private var expandedGroups: Set<String> = ["leonida-loader"]

    private static let loaderKeys = [
        "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12"
    ]

    private static let modKeys = [
        "auto", "none",
        "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
        "Home", "End", "Page Up", "Page Down", "Delete", "Insert", "Space", "Return", "Escape",
        "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R",
        "S", "T", "U", "V", "W", "X", "Y", "Z",
    ]

    private var usageMap: [String: KeyUsageState] {
        KeybindAnalyzer.usageMap(for: bindings)
    }

    private var conflictKeyCount: Int {
        usageMap.values.filter {
            if case .conflict = $0 { return true }
            return false
        }.count
    }

    private var activeKeyCount: Int {
        usageMap.count
    }

    private var matchingIndices: [Int] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Array(bindings.indices) }
        return bindings.indices.filter { KeybindAnalyzer.matches(query: q, binding: bindings[$0]) }
    }

    private var groups: [KeybindModGroup] {
        KeybindAnalyzer.groups(for: bindings, matchingIndices: matchingIndices, usage: usageMap)
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var selectedKeyBindings: [DiscoveredKeybind] {
        guard let kid = selectedKeyId else { return [] }
        return KeybindAnalyzer.bindingsUsing(keyId: kid, in: bindings)
    }

    private func isGroupExpanded(_ groupId: String) -> Bool {
        // Automatically reveal matching groups while searching!
        isSearching || expandedGroups.contains(groupId)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Keybinds",
                subtitle: "Interactive 100% Mac mechanical keyboard with multi-stage config, script, .NET, and native PE DLL inspection."
            ) {
                HStack(spacing: 8) {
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
            }

            VStack(alignment: .leading, spacing: 16) {
                // Hero: MASSIVE floating Blender 3D Full-Size Mac Keyboard (no dark box behind it)
                VStack(alignment: .leading, spacing: 12) {
                    Keyboard3DView(
                        usageMap: usageMap,
                        selectedKeyId: selectedKeyId,
                        onSelectKey: { kid in
                            withAnimation(.easeOut(duration: 0.16)) {
                                selectedKeyId = kid
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, minHeight: 300, idealHeight: 340, maxHeight: 400)
                    .padding(.vertical, 6)
                    .shadow(color: Color.black.opacity(0.36), radius: 22, x: 0, y: 12)

                    // Clean compact legend bar
                    HStack(spacing: 14) {
                        legendDot(color: Color.secondary.opacity(0.45), label: "Unused")
                        legendDot(color: Color(red: 0.20, green: 0.80, blue: 0.40), label: "1 Mod (No Conflict)")
                        legendDot(color: Color(red: 0.92, green: 0.26, blue: 0.26), label: "2+ Mods (Conflict)")
                        Spacer()
                        Text("\(activeKeyCount) keys used · \(conflictKeyCount) conflict\(conflictKeyCount == 1 ? "" : "s")")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(conflictKeyCount > 0 ? Color.orange : .secondary)
                    }
                    .padding(.horizontal, 4)

                    // Selected Key Details strip cleanly underneath the massive keyboard
                    selectedKeyPanel
                }

                InlineNotice("Experimental feature — editing detected mod configs or scripts may corrupt those files.", tone: .warning)

                // Scope tabs + Search bar
                HStack(spacing: 10) {
                    Picker("View", selection: Binding(
                        get: { scope },
                        set: { next in
                            withAnimation(.easeOut(duration: 0.14)) { scope = next }
                        }
                    )) {
                        ForEach(Scope.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)

                    TextField("Search mod, action, key, modifier (e.g. Command, K, F8), or file…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)

                    if !searchText.isEmpty {
                        Button("Clear") { searchText = "" }
                            .controlSize(.small)
                    }
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if scope == .grouped {
                            groupedBindingsContent
                        } else {
                            diagnosticsContent
                        }
                    }
                    .padding(.bottom, 6)
                }

                HStack {
                    Button("Reset Loader Keys") {
                        store.keybinds = ModKeybindConfig()
                        store.saveKeybinds()
                        ModHUD.shared.updateHudKey(store.keybinds.modsHudKey)
                        loadAll()
                        statusMessage = "Reset loader keybinds to defaults (F2, F8, F9)."
                    }
                    .controlSize(.small)
                    Spacer()
                    if !statusMessage.isEmpty {
                        InlineStatusText(message: statusMessage, isWarning: statusMessage.hasPrefix("Failed"))
                    } else {
                        Text("\(filesScanned) files inspected in \(lastScanMs) ms · Click any 3D keycap to inspect")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
        }
        .onAppear(perform: loadAll)
        .onChange(of: store.modsDir) { loadAll() }
    }

    // MARK: - Selected Key Details Panel

    private var selectedKeyPanel: some View {
        let spec = selectedKeyId.flatMap { KeyNormalizer.spec(for: $0) }
        let items = selectedKeyBindings
        let usage = selectedKeyId.flatMap { usageMap[$0] } ?? .unused

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(spec?.label ?? "Select a Key")
                        .font(.headline.weight(.semibold))
                    if let spec {
                        Text("ID: \(spec.id)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                usageBadge(for: usage)
            }

            Divider().opacity(0.6)

            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "keyboard")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                    Text("No mods use this key.")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Click any highlighted green or red keycap to inspect its bindings.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 68)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if case .conflict(let names) = usage {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                Text("Conflict across \(names.count) mods: \(names.joined(separator: ", "))")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.09)))
                        }

                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.modName)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    if let sc = item.shortcut {
                                        Text(sc.displayString)
                                            .font(.caption2.weight(.semibold).monospaced())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                                    }
                                }
                                Text(item.action)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(item.method.rawValue)
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(.tertiary)
                                    Text("· \(item.confidence.rawValue)")
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(item.confidence == .confirmed ? Theme.accent : .orange)
                                }
                                if let idx = bindings.firstIndex(where: { $0.id == item.id }), bindings[idx].isEditable {
                                    rebindPicker(for: idx)
                                        .padding(.top, 2)
                                }
                            }
                            .padding(9)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.6))
                        }
                    }
                }
                .frame(maxHeight: 120)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    // MARK: - Grouped Keybinds List

    private var groupedBindingsContent: some View {
        Group {
            if groups.isEmpty && !scanning {
                EmptyStatePanel(
                    icon: "keyboard",
                    title: bindings.isEmpty ? "No keybinds detected" : "No keybinds match your search",
                    message: bindings.isEmpty
                        ? "Install mods and click Rescan to inspect configs, scripts, and plugin binaries."
                        : "Try clearing the search query or checking DLL & Scan Diagnostics.",
                    minHeight: 150
                )
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            } else {
                ForEach(groups) { group in
                    let expanded = isGroupExpanded(group.id)
                    VStack(spacing: 0) {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                if expandedGroups.contains(group.id) {
                                    expandedGroups.remove(group.id)
                                } else {
                                    expandedGroups.insert(group.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 12)
                                Text(group.modName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if group.hasConflict {
                                    Text("Conflict")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.red.opacity(0.14)))
                                        .foregroundStyle(.red)
                                }
                                if isSearching {
                                    Text("Match")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Theme.accent)
                                }
                                Spacer()
                                Text("\(group.count) \(group.count == 1 ? "binding" : "bindings")")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .modifier(SubtleHoverRow())

                        if expanded {
                            Divider().opacity(0.6)
                            ForEach(Array(group.bindingIndices.enumerated()), id: \.element) { pos, idx in
                                if pos > 0 { Divider().opacity(0.45).padding(.leading, 34) }
                                bindingRow(idx)
                            }
                        }
                    }
                    .background(Theme.cardFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                }
            }
        }
    }

    private func bindingRow(_ idx: Int) -> some View {
        let item = bindings[idx]
        let isKeyConflict: Bool = {
            guard let kid = item.shortcut?.keyId else { return false }
            if case .conflict = usageMap[kid] { return true }
            return false
        }()

        return HStack(spacing: 12) {
            Circle()
                .fill(isKeyConflict ? Color.red : Color(red: 0.20, green: 0.80, blue: 0.40))
                .frame(width: 7, height: 7)
                .padding(.leading, 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.action)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(item.sourceLabel)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("· \(item.method.rawValue)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if item.confidence != .confirmed {
                        Text("· \(item.confidence.rawValue)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
            }

            Spacer(minLength: 8)

            if item.isEditable {
                rebindPicker(for: idx)
                    .frame(width: 128)
            } else {
                Button {
                    if let kid = item.shortcut?.keyId {
                        KeyboardAudioPlayer.shared.playClick()
                        withAnimation(.easeOut(duration: 0.14)) { selectedKeyId = kid }
                    }
                } label: {
                    StatusBadge(text: item.shortcut?.displayString ?? item.rawValue)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            if let kid = item.shortcut?.keyId {
                KeyboardAudioPlayer.shared.playClick()
                withAnimation(.easeOut(duration: 0.14)) { selectedKeyId = kid }
            }
        }
        .modifier(SubtleHoverRow())
    }

    private func rebindPicker(for idx: Int) -> some View {
        let item = bindings[idx]
        let isLoader: Bool = {
            if case .loader = item.editSource { return true }
            return false
        }()
        let opts = isLoader ? Self.loaderKeys : optionsIncluding(item.rawValue)
        return Picker("", selection: Binding(
            get: { isLoader ? item.rawValue.lowercased() : item.rawValue },
            set: { next in
                bindings[idx].rawValue = isLoader ? next.uppercased() : next
                bindings[idx].shortcut = KeyNormalizer.parseShortcut(next)
                if case .loader(let field) = item.editSource {
                    switch field {
                    case "modsHudKey": store.keybinds.modsHudKey = next
                    case "sixmMenuKey": store.keybinds.sixmMenuKey = next
                    case "sixmConsoleKey": store.keybinds.sixmConsoleKey = next
                    default: break
                    }
                }
                if let kid = bindings[idx].shortcut?.keyId {
                    selectedKeyId = kid
                }
            }
        )) {
            ForEach(opts, id: \.self) { opt in
                Text(isLoader ? opt.uppercased() : opt).tag(opt)
            }
        }
        .labelsHidden()
        .controlSize(.small)
    }

    // MARK: - DLL & Scan Diagnostics

    private var diagnosticsContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("BINARY / FORMAT").frame(width: 230, alignment: .leading)
                Text("METHODS ATTEMPTED").frame(maxWidth: .infinity, alignment: .leading)
                Text("RESULT").frame(width: 210, alignment: .leading)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider().opacity(0.6)

            if binaryReports.isEmpty {
                EmptyStatePanel(
                    icon: "doc.text.magnifyingglass",
                    title: "No enabled plugin binaries to inspect",
                    message: "Enable a .dll or .asi mod and click Rescan.",
                    minHeight: 130
                )
            } else {
                ForEach(Array(binaryReports.enumerated()), id: \.element.id) { idx, report in
                    if idx > 0 { Divider().opacity(0.45).padding(.leading, 14) }
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.fileName).font(.subheadline.weight(.medium))
                            Text(report.format).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        .frame(width: 230, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.methodsAttempted.joined(separator: " → "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if !report.inputAPIsFound.isEmpty {
                                Text("APIs: \(report.inputAPIsFound.joined(separator: ", "))")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.bindingsFound > 0 ? "\(report.bindingsFound) found" : "None static")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(report.bindingsFound > 0 ? Theme.accent : .secondary)
                            Text(report.note)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(width: 210, alignment: .leading)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .modifier(SubtleHoverRow())
                }
            }
        }
        .background(Theme.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    // MARK: - Helpers

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func usageBadge(for usage: KeyUsageState) -> some View {
        switch usage {
        case .unused:
            Text("Unused")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
                .foregroundStyle(.secondary)
        case .single:
            Text("1 Mod")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(Color(red: 0.16, green: 0.72, blue: 0.34).opacity(0.18)))
                .foregroundStyle(Color(red: 0.22, green: 0.85, blue: 0.44))
        case .conflict(let names):
            Text("\(names.count) Mods")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(Color.red.opacity(0.18)))
                .foregroundStyle(.red)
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
            let loaderOnly = KeybindEngine.scan(mods: URL(fileURLWithPath: "/nonexistent"), installed: [], loaderKeybinds: store.keybinds)
            bindings = loaderOnly.bindings
            binaryReports = []
            filesScanned = 0
            lastScanMs = 0
            return
        }
        let installedSnapshot = store.installedMods.map { ($0.id, $0.fileName, $0.url, $0.enabled) }
        let loaderSnapshot = store.keybinds
        scanning = true
        Task.detached(priority: .userInitiated) {
            let result = KeybindEngine.scan(mods: mods, installed: installedSnapshot, loaderKeybinds: loaderSnapshot)
            await MainActor.run {
                self.bindings = result.bindings
                self.binaryReports = result.binaryReports
                self.filesScanned = result.filesScanned
                self.lastScanMs = result.durationMs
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

        for item in bindings {
            switch item.editSource {
            case .ini(let url, let key):
                iniBatches[url, default: [:]][key.lowercased()] = item.rawValue
            case .script(let url, _):
                scriptChanges.append((url, item.rawValue))
            case .loader, .readOnly:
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
