import AppKit
import SwiftUI

struct LiveLogsView: View {
    @ObservedObject var store: ModStore

    private enum LogSource: String, CaseIterable, Identifiable {
        case game = "Game Log"
        case sixm = "SixM / Online"
        case viceHook = "ViceHook"
        var id: String { rawValue }
    }

    private enum LogFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case warnError = "Warn / Error"
        case modsNui = "Mods & NUI"
        case online = "Online"
        var id: String { rawValue }
    }

    private struct LogEntry: Identifiable {
        let id: Int
        let text: String
        let kind: Kind

        enum Kind {
            case error, warn, info, dim
        }
    }

    @State private var source: LogSource = .game
    @State private var filter: LogFilter = .all
    @State private var searchText: String = ""
    @State private var autoScroll: Bool = true
    @State private var paused: Bool = false
    @State private var hideShaders: Bool = true
    @State private var entries: [LogEntry] = []
    @State private var nextId: Int = 1
    @State private var fileOffset: UInt64 = 0
    @State private var trackedPath: String = ""
    @State private var lastByteCount: UInt64 = 0
    @State private var isLive: Bool = false
    @State private var pollTask: Task<Void, Never>?

    private let maxLines = 1200
    private let initialTailBytes: UInt64 = 256 * 1024

    private var activeURL: URL? {
        switch source {
        case .game:
            return store.launchRoot?.appendingPathComponent("bench-logs/mod-loader-last.log")
        case .sixm:
            return store.modsDir?.appendingPathComponent("sixm-host.log")
        case .viceHook:
            return store.modsDir?.appendingPathComponent("ViceHook.log")
        }
    }

    private var filteredEntries: [LogEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            if hideShaders && entry.text.contains("shader translated") {
                return false
            }
            switch filter {
            case .all:
                break
            case .warnError:
                if entry.kind != .error && entry.kind != .warn { return false }
            case .modsNui:
                let lower = entry.text.lowercased()
                if !(lower.contains("mods:") || lower.contains("nui_") || lower.contains("winmac::nui") || lower.contains("vice") || lower.contains("vise") || lower.contains("script")) {
                    return false
                }
            case .online:
                let lower = entry.text.lowercased()
                if !(lower.contains("[sixm]") || lower.contains("fastermp") || lower.contains("sixm") || lower.contains("nui_") || lower.contains("net:")) {
                    return false
                }
            }
            if !q.isEmpty && !entry.text.localizedCaseInsensitiveContains(q) {
                return false
            }
            return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Live Logs")
                            .font(.title2.weight(.bold))
                        HStack(spacing: 5) {
                            Circle()
                                .fill(paused ? Color.orange : (isLive ? Color.green : Color.secondary.opacity(0.5)))
                                .frame(width: 7, height: 7)
                            Text(paused ? "Paused" : (isLive ? "Following" : "Waiting"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    Text(statusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button(paused ? "Resume" : "Pause") {
                    paused.toggle()
                    if !paused { pollOnce() }
                }
                .controlSize(.small)
                Button("Copy") { copyVisible() }
                    .controlSize(.small)
                    .disabled(filteredEntries.isEmpty)
                Button("Open") {
                    if let url = activeURL, FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                .disabled(activeURL == nil)
                Button("Reveal") {
                    if let url = activeURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .controlSize(.small)
                .disabled(activeURL == nil)
                Button("Clear") {
                    entries.removeAll()
                }
                .controlSize(.small)
            }

            // Source, filter, and search controls
            HStack(spacing: 10) {
                Picker("", selection: $source) {
                    ForEach(LogSource.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)

                Picker("", selection: $filter) {
                    ForEach(LogFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
                .controlSize(.small)

                TextField("Filter log lines…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)

                Toggle("Hide Shaders", isOn: $hideShaders)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                Toggle("Auto-scroll", isOn: $autoScroll)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
            }

            // Log viewport
            let visible = filteredEntries
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if visible.isEmpty {
                            Text(activeURL == nil
                                 ? "Select your game folder in Mods / Settings to stream logs."
                                 : (entries.isEmpty
                                    ? "Waiting for log output from \(source.rawValue)… Start the game to stream lines live."
                                    : "No lines match the current filter."))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ForEach(visible) { entry in
                                Text(entry.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(color(for: entry.kind))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 1)
                                    .id(entry.id)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                .onChange(of: visible.last?.id) { _, lastId in
                    if autoScroll, let lastId {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            resetAndStart()
        }
        .onDisappear {
            pollTask?.cancel()
            pollTask = nil
        }
        .onChange(of: source) { _, _ in
            resetAndStart()
        }
        .onChange(of: store.launchRoot) { _, _ in
            resetAndStart()
        }
    }

    private var statusSubtitle: String {
        guard let url = activeURL else { return "No log path configured." }
        let sizeText = lastByteCount > 0
            ? ByteCountFormatter.string(fromByteCount: Int64(lastByteCount), countStyle: .file)
            : "0 B"
        return "\(url.lastPathComponent) · \(entries.count) buffered · \(sizeText)"
    }

    private func color(for kind: LogEntry.Kind) -> Color {
        switch kind {
        case .error: return .red
        case .warn: return .orange
        case .info: return .primary.opacity(0.9)
        case .dim: return .secondary
        }
    }

    private static func classify(_ line: String) -> LogEntry.Kind {
        let lower = line.lowercased()
        if lower.contains(" error") || lower.contains(":error:") || lower.contains("fatal") || lower.contains("panic") || lower.contains("crash") || lower.contains("failed") {
            return .error
        }
        if lower.contains(" warn") || lower.contains(":warn:") || lower.contains("fixme:") || lower.contains("dropped") {
            return .warn
        }
        if lower.contains("shader translated") || lower.contains("metal frame summary") {
            return .dim
        }
        return .info
    }

    private func resetAndStart() {
        pollTask?.cancel()
        entries.removeAll()
        fileOffset = 0
        lastByteCount = 0
        trackedPath = activeURL?.path ?? ""
        isLive = false
        pollOnce()
        pollTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { break }
                if !paused {
                    pollOnce()
                }
            }
        }
    }

    private func pollOnce() {
        guard let url = activeURL else {
            isLive = false
            return
        }
        let fm = FileManager.default
        if url.path != trackedPath {
            trackedPath = url.path
            fileOffset = 0
            entries.removeAll()
        }
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value else {
            isLive = false
            lastByteCount = 0
            return
        }
        isLive = true
        lastByteCount = size

        // Log rotated or truncated (e.g. fresh game launch)
        if size < fileOffset {
            fileOffset = 0
            entries.removeAll()
        }
        if size == fileOffset {
            return
        }
        // On initial open of a huge log, jump to the last 256 KB
        var startOffset = fileOffset
        var skipFirstPartial = false
        if fileOffset == 0 && size > initialTailBytes {
            startOffset = size - initialTailBytes
            skipFirstPartial = true
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: startOffset)
            let data = try handle.readToEnd() ?? Data()
            fileOffset = startOffset + UInt64(data.count)
            guard !data.isEmpty else { return }
            let chunk = String(decoding: data, as: UTF8.self)
            var lines = chunk.components(separatedBy: .newlines)
            if skipFirstPartial && !lines.isEmpty {
                lines.removeFirst()
            }
            if lines.last?.isEmpty == true {
                lines.removeLast()
            }
            var batch: [LogEntry] = []
            batch.reserveCapacity(lines.count)
            for line in lines where !line.isEmpty {
                batch.append(LogEntry(id: nextId, text: line, kind: Self.classify(line)))
                nextId += 1
            }
            if !batch.isEmpty {
                entries.append(contentsOf: batch)
                if entries.count > maxLines {
                    entries.removeFirst(entries.count - maxLines)
                }
            }
        } catch {
            // File may be mid-rotation; retry next tick.
        }
    }

    private func copyVisible() {
        let text = filteredEntries.map(\.text).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
