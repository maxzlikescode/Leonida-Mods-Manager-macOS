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
        VStack(alignment: .leading, spacing: 0) {
            PageHeader("Live Logs", subtitle: statusSubtitle) {
                HStack(spacing: 8) {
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

                    Button(paused ? "Resume" : "Pause") {
                        withAnimation(.easeOut(duration: 0.14)) { paused.toggle() }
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
                    Button("Clear") { entries.removeAll() }
                        .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                // Toolbar
                HStack(spacing: 10) {
                    Picker("", selection: $source) {
                        ForEach(LogSource.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: 280)

                    // Severity summary pills (click to filter)
                    let errCount = entries.filter { $0.kind == .error }.count
                    let warnCount = entries.filter { $0.kind == .warn }.count
                    Button {
                        withAnimation(.easeOut(duration: 0.12)) {
                            filter = (filter == .warnError) ? .all : .warnError
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(errCount > 0 ? Color.red : Color.secondary.opacity(0.35)).frame(width: 6, height: 6)
                            Text("\(errCount) err · \(warnCount) warn")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(filter == .warnError ? Color.orange.opacity(0.20) : Color.primary.opacity(0.06)))
                        .overlay(Capsule().strokeBorder(filter == .warnError ? Color.orange.opacity(0.5) : Theme.border, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)

                    Picker("", selection: $filter) {
                        ForEach(LogFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 112)
                    .controlSize(.small)

                    TextField("Search logs…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)

                    Toggle("Shaders", isOn: Binding(get: { !hideShaders }, set: { hideShaders = !$0 }))
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .help("Show shader translation log lines")

                    Toggle("Follow", isOn: $autoScroll)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                }

                // True console viewport with line numbers + severity gutter + bottom status bar
                let visible = filteredEntries
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if visible.isEmpty {
                                    EmptyStatePanel(
                                        icon: "terminal",
                                        title: activeURL == nil
                                            ? "No log source configured"
                                            : (entries.isEmpty ? "Waiting for log output" : "No matching lines"),
                                        message: activeURL == nil
                                            ? "Select your game folder in Settings to stream logs."
                                            : (entries.isEmpty
                                               ? "Start the game to stream \(source.rawValue) lines live."
                                               : "Clear your search or switch the filter back to All.")
                                    )
                                } else {
                                    ForEach(visible) { entry in
                                        HStack(alignment: .top, spacing: 8) {
                                            Rectangle()
                                                .fill(gutterColor(for: entry.kind))
                                                .frame(width: 2.5)
                                            Text("\(entry.id)")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(.tertiary)
                                                .frame(width: 42, alignment: .trailing)
                                            Text(entry.text)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(color(for: entry.kind))
                                                .textSelection(.enabled)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .padding(.trailing, 10)
                                        .padding(.vertical, 1.5)
                                        .background(entry.kind == .error ? Color.red.opacity(0.08) : (entry.kind == .warn ? Color.orange.opacity(0.05) : Color.clear))
                                        .id(entry.id)
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .onChange(of: visible.last?.id) { _, lastId in
                            if autoScroll, let lastId {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }

                    Divider().opacity(0.6)

                    // Thin console footer status bar
                    HStack(spacing: 12) {
                        Text(activeURL?.lastPathComponent ?? "No file")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(visible.count) shown · \(entries.count) buffered")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.tertiary)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(lastByteCount), countStyle: .file))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.035))
                }
                .background(Color(nsColor: .textBackgroundColor).opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            }
            .padding(24)
        }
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

    private func gutterColor(for kind: LogEntry.Kind) -> Color {
        switch kind {
        case .error: return .red
        case .warn: return .orange
        case .info, .dim: return .clear
        }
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
