import AppKit
import Foundation

struct SixMStatus: Decodable, Equatable {
    let running: Bool
    let visible: Bool
    let overlayHidden: Bool?
    let panelCount: Int
    let width: Int
    let height: Int
    let generation: UInt64
    let updatedMs: UInt64
    let menuKey: String
    let consoleKey: String
}

struct SixMInjectResult: Decodable, Equatable, Identifiable {
    var id: String { "\(updatedMs)-\(path)" }
    let ok: Bool
    let path: String
    let detail: String
    let updatedMs: UInt64
}

struct SixMKeybind: Identifiable, Equatable {
    let id: String
    let keyLabel: String
    let commandSpec: String
    let description: String
    let isServerDetected: Bool
}

@MainActor
final class SixMUIMonitor: ObservableObject {
    @Published var status: SixMStatus?
    @Published var panelImage: NSImage?
    @Published var isFresh: Bool = false
    @Published var heartbeatAgeSec: Double?
    @Published var serverState: String = "Offline"
    @Published var serverDetail: String = "Launch the game with SixM to mirror its live UI."
    @Published var serverHost: String?
    @Published var playerId: String?
    @Published var playerCount: Int?
    @Published var resources: [String] = []
    @Published var logLines: [String] = []
    @Published var keybinds: [SixMKeybind] = SixMUIMonitor.defaultKeybinds
    @Published var lastInjectResult: SixMInjectResult?
    @Published var injectHistory: [SixMInjectResult] = []
    @Published var lastActionMessage: String = ""

    private var modsDir: URL?
    private var timer: Timer?
    private var lastGeneration: UInt64 = .max
    private var lastPanelMTime: Date?
    private var lastLogSize: UInt64 = 0
    private var lastLogMTime: Date?
    private var tickCount: Int = 0

    static let defaultKeybinds: [SixMKeybind] = [
        SixMKeybind(id: "default-f8", keyLabel: "Fn+F8", commandSpec: "f8", description: "Toggle SixM Menu / Server Browser", isServerDetected: false),
        SixMKeybind(id: "default-f9", keyLabel: "Fn+F9", commandSpec: "f9", description: "Toggle SixM Console", isServerDetected: false),
        SixMKeybind(id: "default-release", keyLabel: "Ctrl+Shift+F8", commandSpec: "release", description: "Force-release input back to game", isServerDetected: false),
        SixMKeybind(id: "default-esc", keyLabel: "Esc", commandSpec: "esc", description: "Back / Close current panel", isServerDetected: false),
        SixMKeybind(id: "default-enter", keyLabel: "Enter", commandSpec: "enter", description: "Select / Confirm", isServerDetected: false),
    ]

    var isOverlayHiddenLive: Bool {
        isFresh && (status?.overlayHidden ?? false)
    }

    var hostLogURL: URL? {
        modsDir?.appendingPathComponent("sixm-host.log")
    }

    private var uiShareDir: URL? {
        modsDir?.appendingPathComponent(".sixm-ui", isDirectory: true)
    }

    func start(modsDir: URL?) {
        self.modsDir = modsDir
        refreshAll()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    func updateModsDir(_ modsDir: URL?) {
        guard self.modsDir != modsDir else { return }
        self.modsDir = modsDir
        lastGeneration = .max
        lastPanelMTime = nil
        lastLogSize = 0
        lastLogMTime = nil
        refreshAll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refreshAll() {
        readStatusAndPanel()
        readHostLog(force: true)
    }

    func sendKey(_ spec: String, label: String? = nil) {
        guard isFresh else {
            lastActionMessage = "Game is offline — launch the game first to send keys."
            return
        }
        let cleaned = spec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty else { return }
        appendCommand("key:\(cleaned)", message: "Sent \(label ?? cleaned.uppercased()) to game")
    }

    func toggleOverlayHidden() {
        guard isFresh else {
            lastActionMessage = "Game is offline — overlay toggle works while playing."
            return
        }
        let currentlyHidden = status?.overlayHidden ?? false
        appendCommand(
            currentlyHidden ? "overlay:show" : "overlay:hide",
            message: currentlyHidden ? "Showing in-game SixM overlay" : "Hid in-game SixM overlay (still visible here)"
        )
    }

    func injectDLL(path: String) {
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard isFresh else {
            lastActionMessage = "Game is offline — launch the game before live-injecting \(name)."
            return
        }
        appendCommand("inject:\(path)", message: "Queued live inject for \(name)…")
    }

    func focusGameWindow() {
        let apps = NSWorkspace.shared.runningApplications
        if let target = apps.first(where: { app in
            let name = (app.localizedName ?? "").lowercased()
            return name.contains("wine") || name.contains("winmac") || name.contains("gta") || name.contains("scarlett")
        }) {
            target.activate()
            lastActionMessage = "Brought \(target.localizedName ?? "game") to front"
        } else {
            lastActionMessage = "Could not find a running game window to focus."
        }
    }

    func openLogFile() {
        guard let url = hostLogURL, FileManager.default.fileExists(atPath: url.path) else {
            lastActionMessage = "No sixm-host.log found yet."
            return
        }
        NSWorkspace.shared.open(url)
    }

    func copyLogs() {
        let content = logLines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        lastActionMessage = "Copied \(logLines.count) log lines to clipboard."
    }

    private func appendCommand(_ raw: String, message: String) {
        guard let dir = uiShareDir else {
            lastActionMessage = "Select a game folder first."
            return
        }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let cmdURL = dir.appendingPathComponent("commands.txt")
            let line = "\(raw)\n"
            if let data = line.data(using: .utf8) {
                if fm.fileExists(atPath: cmdURL.path),
                   let handle = try? FileHandle(forWritingTo: cmdURL) {
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } else {
                    try data.write(to: cmdURL, options: .atomic)
                }
            }
            lastActionMessage = message
        } catch {
            lastActionMessage = "Failed to send command: \(error.localizedDescription)"
        }
    }

    private func tick() {
        tickCount &+= 1
        readStatusAndPanel()
        if tickCount % 4 == 0 {
            readHostLog(force: false)
        }
    }

    private func readStatusAndPanel() {
        guard let dir = uiShareDir else {
            status = nil
            panelImage = nil
            isFresh = false
            heartbeatAgeSec = nil
            return
        }
        let statusURL = dir.appendingPathComponent("status.json")
        if let data = try? Data(contentsOf: statusURL),
           let decoded = try? JSONDecoder().decode(SixMStatus.self, from: data) {
            status = decoded
            let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
            let ageMs = nowMs > decoded.updatedMs ? nowMs - decoded.updatedMs : 0
            let mtime = (try? statusURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            // Heartbeat writes every 1.5s from sixm_overlay.rs; stale after 6s.
            let mtimeAge = max(0, Date().timeIntervalSince(mtime))
            let tsAge = Double(ageMs) / 1000.0
            let bestAge = min(mtimeAge, tsAge)
            heartbeatAgeSec = bestAge
            let live = decoded.running && bestAge < 6.0
            if isFresh != live {
                isFresh = live
                readHostLog(force: true)
            }

            let panelURL = dir.appendingPathComponent("panel.bmp")
            if live && decoded.visible {
                let pMtime = try? panelURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if decoded.generation != lastGeneration || pMtime != lastPanelMTime {
                    if let imgData = try? Data(contentsOf: panelURL),
                       let img = NSImage(data: imgData) {
                        panelImage = img
                        lastGeneration = decoded.generation
                        lastPanelMTime = pMtime
                    }
                }
            } else {
                panelImage = nil
                lastGeneration = decoded.generation
            }
        } else {
            status = nil
            panelImage = nil
            isFresh = false
            heartbeatAgeSec = nil
        }

        let injectURL = dir.appendingPathComponent("last-inject.json")
        if let data = try? Data(contentsOf: injectURL),
           let decoded = try? JSONDecoder().decode(SixMInjectResult.self, from: data),
           decoded != lastInjectResult {
            lastInjectResult = decoded
            if !injectHistory.contains(where: { $0.id == decoded.id }) {
                injectHistory.insert(decoded, at: 0)
                if injectHistory.count > 20 {
                    injectHistory.removeLast(injectHistory.count - 20)
                }
            }
            let name = URL(fileURLWithPath: decoded.path).lastPathComponent
            lastActionMessage = decoded.ok
                ? "Injected \(name) (\(decoded.detail))"
                : "Inject failed for \(name): \(decoded.detail)"
        }
    }

    private func readHostLog(force: Bool) {
        guard let url = hostLogURL,
              let attrs = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else {
            logLines = []
            serverState = isFresh ? "Running" : "Offline"
            serverDetail = isFresh ? "Waiting for SixM host log…" : "No sixm-host.log found yet."
            serverHost = nil
            playerId = nil
            playerCount = nil
            resources = []
            keybinds = Self.defaultKeybinds
            return
        }

        let size = UInt64(attrs.fileSize ?? 0)
        let mtime = attrs.contentModificationDate
        if !force && size == lastLogSize && mtime == lastLogMTime {
            return
        }
        lastLogSize = size
        lastLogMTime = mtime

        // Read at most the last 96 KB so large logs never stutter the UI.
        guard let tailText = readTail(url: url, maxBytes: 98_304) else { return }
        let rawLines = tailText.components(separatedBy: .newlines).filter { !$0.isEmpty }
        logLines = Array(rawLines.suffix(180))

        var state = isFresh ? "Free Roam" : "Offline"
        var detail = isFresh
            ? "Loaded into free roam; press Fn+F8 to browse servers."
            : "Last session ended. Launch the game to reconnect."
        var host: String?
        var pid: String?
        var count: Int?
        var resList: [String] = []
        var detected: [SixMKeybind] = []
        var seenCommands = Set(Self.defaultKeybinds.map(\.commandSpec))

        for line in rawLines {
            let lower = line.lowercased()
            if let range = line.range(of: "connecting to ") {
                let rest = String(line[range.upperBound...])
                host = rest.components(separatedBy: " as ").first?.trimmingCharacters(in: .whitespaces)
                state = isFresh ? "Connecting…" : "Last Session"
                detail = cleanLogLine(line)
            } else if lower.contains("net: connected as ") {
                state = isFresh ? "Connected" : "Last Server"
                if let range = line.range(of: "connected as ") {
                    let rest = String(line[range.upperBound...])
                    let parts = rest.components(separatedBy: ";")
                    pid = parts.first?.trimmingCharacters(in: .whitespaces)
                    if parts.count > 1 {
                        let digits = parts[1].components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                        if let others = Int(digits) {
                            count = others + 1
                        }
                    }
                }
                detail = host ?? cleanLogLine(line)
            } else if let range = line.range(of: "net: resources: ") {
                let list = String(line[range.upperBound...])
                resList = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            } else if lower.contains("disconnected") {
                state = isFresh ? "Free Roam" : "Offline"
                detail = cleanLogLine(line)
                pid = nil
                count = nil
            } else if lower.contains("modal engine gate") && isFresh {
                detail = "SixM overlay holds input — press Fn+F8 to return to gameplay."
            }

            if lower.contains("keybind") || lower.contains("hotkey") || lower.contains(" bind ") {
                if let kb = parseKeybindLine(line), !seenCommands.contains(kb.commandSpec) {
                    seenCommands.insert(kb.commandSpec)
                    detected.append(kb)
                }
            }
        }

        serverState = state
        serverDetail = detail
        serverHost = host
        playerId = pid
        playerCount = count
        resources = resList
        keybinds = Self.defaultKeybinds + detected
    }

    private func readTail(url: URL, maxBytes: UInt64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let endOffset = try? handle.seekToEnd() else { return nil }
        let start = endOffset > maxBytes ? endOffset - maxBytes : 0
        try? handle.seek(toOffset: start)
        let data = handle.readDataToEndOfFile()
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let firstNL = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: firstNL)...])
        }
        return text
    }

    private func cleanLogLine(_ line: String) -> String {
        if let idx = line.range(of: "[sixm] ") {
            return String(line[idx.upperBound...])
        }
        if let idx = line.range(of: ": ") {
            return String(line[idx.upperBound...])
        }
        return line
    }

    private func parseKeybindLine(_ line: String) -> SixMKeybind? {
        let lower = line.lowercased()
        for n in 1...12 {
            let token = "f\(n)"
            if let range = lower.range(of: "\\b\(token)\\b", options: .regularExpression),
               !range.isEmpty {
                let vk = 0x6F + n
                let spec = String(format: "0x%02x", vk)
                return SixMKeybind(
                    id: "srv-\(token)",
                    keyLabel: token.uppercased(),
                    commandSpec: spec,
                    description: cleanLogLine(line),
                    isServerDetected: true
                )
            }
        }
        return nil
    }
}
