import AppKit
import CoreGraphics
import Network
import SwiftUI
import WebKit

/// Transparent click-through macOS overlay powered by native WKWebView.
/// Replaces Windows WebView2 so FasterMP / SixM HUD cards render crisply on macOS.
@MainActor
final class FasterMPOverlay: ObservableObject {
    static let shared = FasterMPOverlay()

    @Published var enabled: Bool = UserDefaults.standard.object(forKey: "fastermpOverlayEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "fastermpOverlayEnabled")
            if !enabled { hide() }
        }
    }
    @Published var isVisible: Bool = false
    @Published var previewMode: Bool = false
    @Published var isOnlineSession: Bool = false

    struct HUDState: Codable {
        var visible: Bool = false
        var serverName: String = ""
        var onlineCount: Int = 0
        var maxPlayers: Int = 0
        var playerName: String = ""
        var cash: Int? = nil
        var bank: Int? = nil
        var rank: String = ""
        var questTitle: String = ""
        var questReward: String = ""
        var questHeading: String = ""
        var questBody: String = ""
        var hideHint: String = "Press Fn+F8 for FasterMP menu"
        var nametagName: String = ""
        var nametagID: String = ""
        var serverIP: String = ""
        var serverFingerprint: String = ""
        var fpsText: String = ""
    }

    private var window: NSWindow?
    private var webView: WKWebView?
    private var loadedHTML = false
    private var timer: Timer?
    private var lastServerPoll: Double = 0
    private var pollingServers = false
    private var state = HUDState()
    private var activeModsDir: URL?
    private var keyMonitor: Any?
    private var nuiListener: NWListener?
    private var nuiPort: UInt16 = {
        if let raw = ProcessInfo.processInfo.environment["LEONIDA_NUI_PORT"],
           let parsed = UInt16(raw), parsed >= 1024 {
            return parsed
        }
        let saved = UserDefaults.standard.integer(forKey: "nuiLoopbackPort")
        if saved >= 1024 && saved <= 65535 {
            return UInt16(saved)
        }
        return 47821
    }()

    /// Active loopback port once the listener successfully binds.
    var activeLoopbackPort: UInt16 { nuiPort }

    private init() {
        startLoopbackServer()
    }

    /// Lightweight 127.0.0.1 HTTP server so a NUI relay or server bridge can drive
    /// this native WKWebView directly without Windows WebView2:
    ///   POST /url   {"url":"http://127.0.0.1:..."}  -> loads a real per-server NUI page
    ///   POST /hud   {...HUDState fields...}          -> updates the native HUD card
    ///   POST /msg   <json>                           -> dispatches MessageEvent('message')
    ///   POST /reset                                  -> clears current server state
    private func startLoopbackServer(offset: UInt16 = 0) {
        guard nuiListener == nil, offset <= 10 else { return }
        let candidatePort = nuiPort &+ offset
        guard let port = NWEndpoint.Port(rawValue: candidatePort) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)
        guard let listener = try? NWListener(using: params) else {
            startLoopbackServer(offset: offset + 1)
            return
        }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in
                    guard let self else { return }
                    self.nuiListener?.cancel()
                    self.nuiListener = nil
                    self.startLoopbackServer(offset: offset + 1)
                }
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            let weakOwner = self
            conn.start(queue: .main)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                guard let data, let raw = String(data: data, encoding: .utf8) else { conn.cancel(); return }
                Task { @MainActor in
                    let status = weakOwner?.handleHTTP(raw) ?? "404 Not Found"
                    let resp = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK"
                    conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
                }
            }
        }
        listener.start(queue: .main)
        nuiPort = candidatePort
        nuiListener = listener
    }

    private func handleHTTP(_ raw: String) -> String {
        let parts = raw.components(separatedBy: "\r\n\r\n")
        let head = parts.first ?? ""
        let body = parts.dropFirst().joined(separator: "\r\n\r\n")
        let firstLine = head.components(separatedBy: "\r\n").first ?? ""
        let tokens = firstLine.split(separator: " ")
        guard tokens.count >= 2 else { return "400 Bad Request" }
        let path = String(tokens[1])
        let bodyData = Data(body.utf8)

        switch path {
        case "/url":
            guard let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
                  let urlStr = json["url"] as? String,
                  let url = URL(string: urlStr),
                  url.scheme == "http" || url.scheme == "https",
                  url.host == "127.0.0.1" || url.host == "localhost" else { return "400 Bad Request" }
            ensureWindow()
            webView?.load(URLRequest(url: url))
            return "200 OK"
        case "/hud":
            guard let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else { return "400 Bad Request" }
            applyHUDJSON(json)
            return "200 OK"
        case "/msg":
            guard !body.isEmpty else { return "400 Bad Request" }
            ensureWindow()
            webView?.evaluateJavaScript("window.dispatchEvent(new MessageEvent('message',{data:\(body)}));", completionHandler: nil)
            return "200 OK"
        case "/reset":
            state = HUDState()
            webView?.loadHTMLString(Self.overlayHTML, baseURL: nil)
            return "200 OK"
        case "/health":
            return "200 OK"
        default:
            return "404 Not Found"
        }
    }

    private func applyHUDJSON(_ json: [String: Any]) {
        if let v = json["server_name"] as? String { state.serverName = v }
        if let v = json["player_name"] as? String { state.playerName = v }
        if let v = json["cash"] as? Int { state.cash = v }
        if let v = json["bank"] as? Int { state.bank = v }
        if let v = json["rank"] as? String { state.rank = v }
        if let v = json["online"] as? Int { state.onlineCount = v }
        if let v = json["quest_title"] as? String { state.questTitle = v }
        if let v = json["quest_reward"] as? String { state.questReward = v }
        if let v = json["quest_heading"] as? String { state.questHeading = v }
        if let v = json["quest_body"] as? String { state.questBody = v }
        if let v = json["nametag_name"] as? String { state.nametagName = v }
        if let v = json["nametag_id"] as? String { state.nametagID = v }
        ensureWindow()
        pushState()
    }

    func setServerContext(server: OnlineServer?, modsDir: URL?, playerName: String? = nil) {
        activeModsDir = modsDir
        // Reset per-server fields so one server's HUD never leaks into another.
        state = HUDState()
        let savedName = UserDefaults.standard.string(forKey: "onlineUsername") ?? ""
        state.playerName = (playerName?.isEmpty == false ? playerName! : savedName)
        if let server {
            state.serverName = server.title
            state.onlineCount = server.count
            state.maxPlayers = server.max_players ?? 0
            state.serverIP = server.join
            state.serverFingerprint = server.fingerprint
            state.visible = true
            isOnlineSession = true
        }
        pushState()
    }

    func showPreview(server: OnlineServer? = nil, playerName: String? = nil) {
        previewMode = true
        let savedName = UserDefaults.standard.string(forKey: "onlineUsername") ?? ""
        let resolvedName = (playerName?.isEmpty == false ? playerName! : (savedName.isEmpty ? "Player" : savedName))
        state = HUDState(
            visible: true,
            serverName: server?.title ?? (state.serverName.isEmpty ? "No server selected" : state.serverName),
            onlineCount: server?.count ?? state.onlineCount,
            maxPlayers: server?.max_players ?? state.maxPlayers,
            playerName: resolvedName,
            cash: nil,
            bank: nil,
            rank: "",
            questTitle: "",
            questReward: "",
            questHeading: "",
            questBody: "",
            hideHint: "Preview mode · click Hide Preview to close",
            nametagName: "",
            nametagID: "",
            serverIP: server?.join ?? state.serverIP,
            serverFingerprint: server?.fingerprint ?? state.serverFingerprint
        )
        ensureWindow()
        positionOnActiveScreen()
        window?.orderFrontRegardless()
        isVisible = true
        pushState()
    }

    func hidePreview() {
        previewMode = false
        hide()
    }

    func startTracking(modsDir: URL?) {
        guard enabled else { return }
        activeModsDir = modsDir
        isOnlineSession = true
        previewMode = false
        lastServerPoll = 0
        ensureWindow()
        startTimer()
    }

    func stopTracking() {
        isOnlineSession = false
        timer?.invalidate()
        timer = nil
        if !previewMode { hide() }
    }

    func hide() {
        window?.orderOut(nil)
        isVisible = false
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    private func tick() {
        if previewMode {
            positionOnActiveScreen()
            return
        }
        guard enabled, isOnlineSession else {
            hide()
            return
        }
        guard let game = findActiveGameWindow() else {
            // Hide immediately whenever the game is closed, minimized, or not frontmost.
            hide()
            return
        }
        window?.setFrame(game.rect, display: true)
        if !isVisible {
            window?.order(.above, relativeTo: game.windowNumber)
            isVisible = true
        } else {
            window?.order(.above, relativeTo: game.windowNumber)
        }
        pollLiveState()
        pollLiveServerCountIfDue()
    }

    /// Refreshes the real player count from the FasterMP server directory every 20 seconds.
    private func pollLiveServerCountIfDue() {
        let now = Date().timeIntervalSince1970
        guard !pollingServers, !state.serverIP.isEmpty, now - lastServerPoll >= 20 else { return }
        lastServerPoll = now
        pollingServers = true
        let targetJoin = state.serverIP
        let targetFP = state.serverFingerprint
        Task { @MainActor in
            defer { self.pollingServers = false }
            guard let data = try? await FasterMP.fetch(FasterMP.directory),
                  let decoded = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let servers = decoded["servers"] as? [[String: Any]] else { return }
            if let match = servers.first(where: {
                ($0["join"] as? String) == targetJoin && (targetFP.isEmpty || ($0["fingerprint"] as? String) == targetFP)
            }) {
                let players = (match["players"] as? [String])?.count ?? 0
                let count = max(players, (match["player_count"] as? Int) ?? 0)
                let maxP = (match["max_players"] as? Int) ?? self.state.maxPlayers
                let name = (match["name"] as? String) ?? self.state.serverName
                if self.state.onlineCount != count || self.state.maxPlayers != maxP || self.state.serverName != name {
                    self.state.onlineCount = count
                    self.state.maxPlayers = maxP
                    self.state.serverName = name
                        .replacingOccurrences(of: " (free roam)", with: "", options: .caseInsensitive)
                        .replacingOccurrences(of: " (story mode)", with: "", options: .caseInsensitive)
                    self.pushState()
                }
            }
        }
    }

    /// Reads live per-server HUD data from FasterMP's overlay.json when the server writes it.
    private func pollLiveState() {
        var changed = false
        let fm = FileManager.default
        var candidates: [URL] = [
            FasterMP.dataRoot.appendingPathComponent("mods-data/sixm/overlay.json"),
        ]
        if let mods = activeModsDir {
            candidates.append(mods.appendingPathComponent("sixm-overlay.json"))
            candidates.append(mods.deletingLastPathComponent().appendingPathComponent("mods-data/sixm/overlay.json"))
        }
        for url in candidates {
            guard fm.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let v = json["server_name"] as? String { state.serverName = v; changed = true }
            if let v = json["player_name"] as? String { state.playerName = v; changed = true }
            if let v = json["cash"] as? Int { state.cash = v; changed = true }
            if let v = json["bank"] as? Int { state.bank = v; changed = true }
            if let v = json["rank"] as? String { state.rank = v; changed = true }
            if let v = json["online"] as? Int { state.onlineCount = v; changed = true }
            if let v = json["quest_title"] as? String { state.questTitle = v; changed = true }
            if let v = json["quest_reward"] as? String { state.questReward = v; changed = true }
            if let v = json["quest_heading"] as? String { state.questHeading = v; changed = true }
            if let v = json["quest_body"] as? String { state.questBody = v; changed = true }
            if let v = json["nametag_name"] as? String { state.nametagName = v; changed = true }
            if let v = json["nametag_id"] as? String { state.nametagID = v; changed = true }
            break
        }
        if changed { pushState() }
    }

    private func positionOnActiveScreen() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 720)
        window?.setFrame(screen, display: true)
    }

    /// Locates the WinMac / Wine game window ONLY when it is the active frontmost app.
    private func findActiveGameWindow() -> (windowNumber: Int, rect: NSRect)? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let frontPID = front.processIdentifier
        let frontName = (front.localizedName ?? "").lowercased()
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primaryHeight = NSScreen.screens.first?.frame.height else { return nil }
        let myPID = ProcessInfo.processInfo.processIdentifier
        if frontPID == myPID { return nil }
        var best: (area: CGFloat, windowNumber: Int, rect: NSRect)?
        for info in list {
            let ownerPID = (info[kCGWindowOwnerPID as String] as? Int32) ?? -1
            if ownerPID != frontPID { continue }
            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            if layer != 0 { continue }
            let owner = ((info[kCGWindowOwnerName as String] as? String) ?? "").lowercased()
            let title = ((info[kCGWindowName as String] as? String) ?? "").lowercased()
            let isGame = owner.contains("winmac") || owner.contains("wine") || frontName.contains("winmac") || frontName.contains("wine")
                || title.contains("grand theft auto") || title.contains("winmac")
            guard isGame, let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
                  let winNum = info[kCGWindowNumber as String] as? Int,
                  w >= 320, h >= 200 else { continue }
            let rect = NSRect(x: x, y: primaryHeight - y - h, width: w, height: h)
            let area = w * h
            if best == nil || area > best!.area { best = (area, winNum, rect) }
        }
        return best.map { ($0.windowNumber, $0.rect) }
    }

    private func ensureWindow() {
        if window != nil { return }
        let rect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 720)
        let win = NSWindow(
            contentRect: rect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .normal
        win.collectionBehavior = [.moveToActiveSpace, .ignoresCycle]
        win.isReleasedWhenClosed = false

        let config = WKWebViewConfiguration()
        config.suppressesIncrementalRendering = false
        let wv = WKWebView(frame: rect, configuration: config)
        wv.setValue(false, forKey: "drawsBackground")
        wv.autoresizingMask = [.width, .height]
        wv.loadHTMLString(Self.overlayHTML, baseURL: nil)

        win.contentView = wv
        window = win
        webView = wv
        loadedHTML = true

        // Allow JS to hydrate right after initial load.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.pushState()
        }
    }

    private func pushState() {
        guard loadedHTML, let wv = webView,
              let data = try? JSONEncoder().encode(state),
              let json = String(data: data, encoding: .utf8) else { return }
        wv.evaluateJavaScript("window.__updateHUD && window.__updateHUD(\(json));", completionHandler: nil)
    }

    private static let overlayHTML = """
    <!doctype html>
    <html>
    <head>
    <meta charset="utf-8">
    <style>
      * { box-sizing: border-box; margin: 0; padding: 0; }
      html, body {
        width: 100%; height: 100%;
        background: transparent;
        overflow: hidden;
        font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Segoe UI", sans-serif;
        color: #f5f7fa;
        -webkit-font-smoothing: antialiased;
        user-select: none;
        pointer-events: none;
      }

      /* Top-left quest / mission card */
      .left-stack {
        position: absolute;
        top: 22px;
        left: 18px;
        display: flex;
        flex-direction: column;
        gap: 8px;
        max-width: 300px;
      }
      .server-chip {
        display: inline-flex;
        align-items: center;
        gap: 6px;
        font-size: 11px;
        font-weight: 600;
        letter-spacing: 0.02em;
        color: rgba(255,255,255,0.88);
        text-shadow: 0 1px 4px rgba(0,0,0,0.85);
      }
      .hint-chip {
        font-size: 11px;
        color: rgba(255,255,255,0.72);
        text-shadow: 0 1px 4px rgba(0,0,0,0.85);
      }
      .quest-card {
        background: rgba(12, 16, 18, 0.72);
        backdrop-filter: blur(14px);
        -webkit-backdrop-filter: blur(14px);
        border: 1px solid rgba(110, 231, 183, 0.25);
        border-left: 3px solid #4ade80;
        border-radius: 10px;
        padding: 10px 13px;
        box-shadow: 0 8px 24px rgba(0,0,0,0.38);
      }
      .quest-header {
        display: flex;
        align-items: center;
        justify-content: space-between;
        gap: 12px;
        padding-bottom: 6px;
        margin-bottom: 7px;
        border-bottom: 1px solid rgba(255,255,255,0.09);
      }
      .quest-title {
        display: flex;
        align-items: center;
        gap: 6px;
        font-size: 12px;
        font-weight: 700;
        color: #f3f4f6;
      }
      .quest-dot {
        width: 8px; height: 8px; border-radius: 50%;
        background: #4ade80;
        box-shadow: 0 0 8px rgba(74, 222, 128, 0.8);
      }
      .quest-reward {
        font-size: 12px;
        font-weight: 700;
        color: #4ade80;
        font-variant-numeric: tabular-nums;
      }
      .quest-heading {
        font-size: 13px;
        font-weight: 700;
        margin-bottom: 3px;
        color: #ffffff;
      }
      .quest-body {
        font-size: 11px;
        line-height: 1.38;
        color: rgba(229, 231, 235, 0.85);
      }

      /* Top-right online counter + money/rank card */
      .right-stack {
        position: absolute;
        top: 18px;
        right: 18px;
        display: flex;
        flex-direction: column;
        align-items: flex-end;
        gap: 8px;
      }
      .online-pill {
        display: inline-flex;
        align-items: center;
        gap: 6px;
        background: rgba(12, 16, 18, 0.58);
        backdrop-filter: blur(10px);
        -webkit-backdrop-filter: blur(10px);
        border: 1px solid rgba(255,255,255,0.12);
        border-radius: 999px;
        padding: 4px 10px;
        font-size: 11.5px;
        font-weight: 600;
        font-variant-numeric: tabular-nums;
      }
      .online-dot {
        width: 7px; height: 7px; border-radius: 50%;
        background: #22c55e;
        box-shadow: 0 0 6px #22c55e;
      }
      .money-card {
        min-width: 245px;
        background: rgba(12, 16, 18, 0.72);
        backdrop-filter: blur(14px);
        -webkit-backdrop-filter: blur(14px);
        border: 1px solid rgba(110, 231, 183, 0.22);
        border-right: 3px solid #4ade80;
        border-radius: 10px;
        padding: 10px 14px;
        text-align: right;
        box-shadow: 0 8px 24px rgba(0,0,0,0.38);
      }
      .player-name {
        font-size: 11.5px;
        font-weight: 700;
        color: #f9fafb;
        margin-bottom: 1px;
      }
      .money-total {
        font-size: 26px;
        font-weight: 800;
        line-height: 1.08;
        letter-spacing: -0.02em;
        color: #ffffff;
        font-variant-numeric: tabular-nums;
        text-shadow: 0 2px 10px rgba(74, 222, 128, 0.22);
      }
      .money-split {
        font-size: 10px;
        color: rgba(209, 213, 219, 0.85);
        margin-top: 2px;
        font-variant-numeric: tabular-nums;
      }
      .rank-line {
        display: inline-flex;
        align-items: center;
        gap: 5px;
        margin-top: 5px;
        font-size: 10.5px;
        font-weight: 600;
        color: #86efac;
      }

      /* Optional floating nametag pill */
      .nametag {
        position: absolute;
        left: 50%;
        top: 54%;
        transform: translate(-50%, -50%);
        display: none;
        align-items: center;
        gap: 6px;
        background: rgba(12, 16, 18, 0.78);
        border: 1px solid rgba(255,255,255,0.16);
        border-radius: 6px;
        padding: 3px 8px;
        font-size: 11px;
        font-weight: 700;
        box-shadow: 0 4px 12px rgba(0,0,0,0.45);
      }
      .nametag.show { display: inline-flex; }
      .nametag-id {
        color: #9ca3af;
        font-weight: 600;
        font-variant-numeric: tabular-nums;
      }
    </style>
    </head>
    <body>
      <div class="left-stack">
        <div class="server-chip" id="serverName">Florida Driving Sim</div>
        <div class="hint-chip" id="hideHint">Press F8 for menu</div>
        <div class="quest-card" id="questCard">
          <div class="quest-header">
            <div class="quest-title"><span class="quest-dot"></span><span id="questTitle">First steps</span></div>
            <div class="quest-reward" id="questReward">+$2,000</div>
          </div>
          <div class="quest-heading" id="questHeading">Open your phone</div>
          <div class="quest-body" id="questBody">Everything goes through it: jobs, garage, bank, emergencies.</div>
        </div>
      </div>

      <div class="right-stack">
        <div class="online-pill">
          <span class="online-dot"></span>
          <span id="onlineText">67 online</span>
        </div>
        <div class="money-card">
          <div class="player-name" id="playerName">Player</div>
          <div class="money-total" id="moneyTotal">$1,000,000</div>
          <div class="money-split" id="moneySplit">$50,000 on you, $950,000 in the bank</div>
          <div class="rank-line" id="rankLine">★ Captain level 1</div>
        </div>
      </div>

      <div class="nametag" id="nametag">
        <span id="nametagName"></span>
        <span class="nametag-id" id="nametagID"></span>
      </div>

      <script>
        function fmtMoney(n) {
          return '$' + Math.max(0, Math.round(Number(n) || 0)).toLocaleString('en-US');
        }
        window.__updateHUD = function(s) {
          var serverEl = document.getElementById('serverName');
          serverEl.textContent = s.serverName || '';
          serverEl.style.display = s.serverName ? 'inline-flex' : 'none';

          document.getElementById('hideHint').textContent = s.hideHint || '';

          document.getElementById('questTitle').textContent = s.questTitle || '';
          document.getElementById('questReward').textContent = s.questReward || '';
          document.getElementById('questHeading').textContent = s.questHeading || '';
          document.getElementById('questBody').textContent = s.questBody || '';
          document.getElementById('questCard').style.display = (s.questTitle || s.questHeading) ? 'block' : 'none';

        var onlineCount = Number(s.onlineCount || 0);
        var maxPlayers = Number(s.maxPlayers || 0);
        var onlinePill = document.querySelector('.online-pill');
          if (s.serverIP || onlineCount > 0) {
            document.getElementById('onlineText').textContent = maxPlayers > 0 ? (onlineCount + ' / ' + maxPlayers + ' online') : (onlineCount + ' online');
            onlinePill.style.display = 'inline-flex';
          } else {
            onlinePill.style.display = 'none';
          }

          var moneyCard = document.querySelector('.money-card');
          var hasMoney = (s.cash !== null && s.cash !== undefined) || (s.bank !== null && s.bank !== undefined);
          if (hasMoney || s.playerName || s.rank) {
            document.getElementById('playerName').textContent = s.playerName || '';
            var cash = Number(s.cash || 0);
            var bank = Number(s.bank || 0);
            document.getElementById('moneyTotal').style.display = hasMoney ? 'block' : 'none';
            document.getElementById('moneySplit').style.display = hasMoney ? 'block' : 'none';
            if (hasMoney) {
              document.getElementById('moneyTotal').textContent = fmtMoney(cash + bank);
              document.getElementById('moneySplit').textContent = fmtMoney(cash) + ' on you, ' + fmtMoney(bank) + ' in the bank';
            }
            var rankEl = document.getElementById('rankLine');
            rankEl.textContent = s.rank ? ('★ ' + s.rank) : '';
            rankEl.style.display = s.rank ? 'inline-flex' : 'none';
            moneyCard.style.display = 'block';
          } else {
            moneyCard.style.display = 'none';
          }

          var nt = document.getElementById('nametag');
          if (s.nametagName) {
            document.getElementById('nametagName').textContent = s.nametagName;
            document.getElementById('nametagID').textContent = s.nametagID || '';
            nt.classList.add('show');
          } else {
            nt.classList.remove('show');
          }
        };
      </script>
    </body>
    </html>
    """
}
