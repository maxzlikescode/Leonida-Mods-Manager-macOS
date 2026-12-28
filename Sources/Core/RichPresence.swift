import AppKit
import CryptoKit

/// Discord Rich Presence. The rules are in Resources/rpc/presence.lua; this file feeds it the
/// game's state and carries the result to Discord, which VISE scripts cannot reach.
@MainActor
final class RichPresence: ObservableObject {
    struct Card: Equatable {
        var type = 0, details = "", state = "", largeImage = "", largeText = "", smallImage = "", smallText = ""
        var buttons: [String] = []
        var start: Double?, end: Double?
    }

    @Published var enabled = UserDefaults.standard.bool(forKey: "rpcEnabled") {
        didSet { UserDefaults.standard.set(enabled, forKey: "rpcEnabled") }
    }
    @Published var preferInGame = UserDefaults.standard.bool(forKey: "rpcPreferInGame") {
        didSet { UserDefaults.standard.set(preferInGame, forKey: "rpcPreferInGame") }
    }
    @Published var showMacFlex = (UserDefaults.standard.object(forKey: "rpcShowMacFlex") == nil) ? true : UserDefaults.standard.bool(forKey: "rpcShowMacFlex") {
        didSet { UserDefaults.standard.set(showMacFlex, forKey: "rpcShowMacFlex") }
    }
    static let macFlexTag: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var chip = "Apple Silicon"
        if size > 0 {
            var buf = [CChar](repeating: 0, count: size)
            sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
            let raw = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty { chip = raw }
        }
        return "Mac · \(chip)"
    }()
    /// Only what differs from config.json.
    @Published var settings = UserDefaults.standard.dictionary(forKey: "rpcSettings") ?? [:] {
        didSet { UserDefaults.standard.set(settings, forKey: "rpcSettings") }
    }
    @Published var scene = "driving"
    @Published var card: Card?
    @Published var live = false
    @Published var appID = ""
    @Published var discordStatus = "Off"
    @Published var problem = ""
    @Published var assetURLs: [String: URL] = [:]
    private(set) var defaults: [String: Any] = [:]
    private(set) var presets: [String: [String: Any]] = [:]

    private let lua = LuaBridge()
    private let discord = DiscordLink()
    private var sessionStart: Double?
    private var minMtime: Double?
    private var sawIdle = false
    private var missed = 0
    private var sent = ""
    private var sentType: Int?
    private var sentAt = 0.0
    private var covers: [String: String] = [:]
    private var save: [String: Any] = [:]
    private var saveScannedAt = 0.0
    private var assetsFor = ""
    private var started = false

    func value(_ key: String) -> Any? { settings[key] ?? defaults[key] }
    func isOn(_ key: String) -> Bool { value(key) as? Bool ?? false }
    func number(_ key: String) -> Int { (value(key) as? NSNumber)?.intValue ?? 1 }

    func apply(preset: String) {
        for (key, value) in presets[preset] ?? [:] { settings[key] = value }
    }

    static func isScriptFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name == "discord_rpc.lua" || name == "discord_rpc.luau"
    }

    /// Finds the Discord RPC game script inside mods/, returning its URL and whether it is enabled.
    static func findScript(in mods: URL) -> (url: URL, enabled: Bool)? {
        let fm = FileManager.default
        let candidates: [(String, Bool)] = [
            ("scripts/lml_rpc/main.lua", true),
            ("scripts-off/lml_rpc/main.lua", false),
            ("scripts/discord_rpc.lua", true),
            ("scripts-off/discord_rpc.lua", false),
            ("scripts/discord_rpc.luau", true),
            ("scripts-off/discord_rpc.luau", false),
            ("discord_rpc.lua", true),
            ("discord_rpc.luau", true),
            ("vise/scripts/discord_rpc.lua", true),
            ("vise/scripts/discord_rpc.luau", true),
        ]
        for (rel, on) in candidates {
            let url = mods.appendingPathComponent(rel)
            if fm.fileExists(atPath: url.path) { return (url, on) }
        }
        return nil
    }

    /// Installs the ViceLua Discord RPC script into mods/scripts/lml_rpc/.
    static func installScript(_ mods: URL, force: Bool = false) {
        guard force || UserDefaults.standard.bool(forKey: "rpcEnabled") else { return }
        let fm = FileManager.default
        guard findScript(in: mods) == nil,
              let source = Bundle.main.resourceURL?.appendingPathComponent("rpc/discord_rpc.lua"),
              fm.fileExists(atPath: source.path) else { return }
        let dir = mods.appendingPathComponent("scripts/lml_rpc", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.copyItem(at: source, to: dir.appendingPathComponent("main.lua"))
        let manifest = "name=LML Rich Presence\nversion=1.1\n"
        try? manifest.write(to: dir.appendingPathComponent("manifest.ini"), atomically: true, encoding: .utf8)
    }

    /// Enables or disables the Discord RPC game script from inside the RPC menu.
    static func setScriptEnabled(_ mods: URL, enabled: Bool) throws {
        let fm = FileManager.default
        let onDir = mods.appendingPathComponent("scripts/lml_rpc", isDirectory: true)
        let offDir = mods.appendingPathComponent("scripts-off/lml_rpc", isDirectory: true)
        if fm.fileExists(atPath: onDir.path) || fm.fileExists(atPath: offDir.path) {
            let from = enabled ? offDir : onDir
            let to = enabled ? onDir : offDir
            if fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: from, to: to)
            }
            return
        }
        if let existing = findScript(in: mods) {
            guard existing.enabled != enabled else { return }
            try ScriptFiles.place(existing.url, in: mods, enabled: enabled, move: true)
        } else if enabled {
            installScript(mods, force: true)
        }
    }

    func run(_ store: ModStore) async {
        guard !started else { return }
        started = true
        signal(SIGPIPE, SIG_IGN)
        if let reply = await lua.ask(["op": "defaults"]) {
            defaults = reply["display"] as? [String: Any] ?? [:]
            presets = reply["presets"] as? [String: [String: Any]] ?? [:]
        } else {
            problem = "The bundled Lua did not start. Rebuild the app with Build Mod Loader.command."
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [discord] _ in
            discord.clearAndClose()
        }
        while !Task.isCancelled {
            await tick(store)
            try? await Task.sleep(for: .seconds(2.5))
        }
    }

    /// Redraws the preview. While the game is closed it shows the chosen sample scene.
    func tick(_ store: ModStore) async {
        let now = Date().timeIntervalSince1970
        if store.gameRunning {
            missed = 0
            if sessionStart == nil {
                sessionStart = now.rounded(.down)
                minMtime = sawIdle ? now - 3 : nil
            }
        } else {
            sawIdle = true
            missed += 1
            // A short grace, so one missed process scan does not reset the timer.
            if missed >= 3 { sessionStart = nil }
        }
        live = sessionStart != nil

        var request: [String: Any] = ["op": "build", "settings": settings, "prefer_ingame": preferInGame,
                                      "now": now, "covers": covers, "session_start": sessionStart ?? (now - 754).rounded()]
        if let sessionStart, let mods = store.modsDir {
            if let state = Self.readLiveState(mods: mods) {
                request["state"] = state.text
                request["mtime"] = state.mtime
            }
            if let minMtime { request["min_mtime"] = minMtime }
            request["vise_installed"] = FileManager.default.fileExists(atPath: mods.appendingPathComponent("vise_core.dll").path)
            if now - saveScannedAt > 3 {
                saveScannedAt = now
                save = Self.newestSave(SavesView.savesRoot)
            }
            request["save"] = save
            request["session_start"] = sessionStart
        } else {
            request["sample"] = scene
            request["save"] = ["mission": "Sample Mission", "completion_pct": 42.5]
        }
        guard let reply = await lua.ask(request) else { return }
        if let error = reply["error"] as? String {
            problem = "Presence script error: \(error)"
            return
        }
        problem = ""
        var activity = reply["activity"] as? [String: Any]
        if showMacFlex, var act = activity {
            let tag = Self.macFlexTag
            let currentState = (act["state"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if currentState.isEmpty {
                act["state"] = "on \(tag)"
            } else if !currentState.contains("Mac ·") {
                let joined = "\(currentState) · \(tag)"
                act["state"] = joined.count <= 128 ? joined : currentState
            }
            if var assets = act["assets"] as? [String: String] {
                let lt = (assets["large_text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if lt.isEmpty {
                    assets["large_text"] = "Playing on \(tag)"
                } else if !lt.contains("Mac ·") {
                    assets["large_text"] = String("\(lt) · \(tag)".prefix(128))
                }
                act["assets"] = assets
            }
            activity = act
        }
        let newCard = activity.map(Self.makeCard)
        if card != newCard { card = newCard }
        appID = reply["app_id"] as? String ?? ""
        if let cover = reply["cover"] as? [String: Any] { fetchCover(cover) }
        loadAssetList()
        await publish(activity, running: sessionStart != nil, now: now)
    }

    private func publish(_ activity: [String: Any]?, running: Bool, now: Double) async {
        guard enabled, running, let activity, !appID.isEmpty else {
            await discord.clearAndCloseAsync()
            sent = ""; sentType = nil; sentAt = 0
            discordStatus = !enabled ? "Off" : running ? "Hidden by your settings" : "Waiting for the game"
            return
        }
        switch await discord.connect(appID) {
        case .failed:
            sent = ""; sentAt = 0
            discordStatus = "Discord not found. Open the Discord desktop app."
            return
        case .fresh: sent = ""; sentType = nil; sentAt = 0
        case .same: break
        }
        let payload = (try? JSONSerialization.data(withJSONObject: activity, options: .sortedKeys)) ?? Data()
        let text = String(decoding: payload, as: UTF8.self)
        let type = activity["type"] as? Int ?? 0
        // Discord accepts about one update every 15 seconds.
        let due = text != sent ? now - sentAt >= 15 : now - sentAt >= 60
        guard due else { return }
        if let sentType, sentType != type { _ = await discord.send(nil) }
        if let failure = await discord.send(payload) {
            sent = ""; sentAt = 0
            discordStatus = failure
        } else {
            sent = text; sentType = type; sentAt = now
            discordStatus = "Showing on Discord"
        }
    }

    private static func makeCard(_ a: [String: Any]) -> Card {
        let assets = a["assets"] as? [String: String] ?? [:]
        let times = a["timestamps"] as? [String: Any]
        return Card(type: a["type"] as? Int ?? 0,
                    details: a["details"] as? String ?? "", state: a["state"] as? String ?? "",
                    largeImage: assets["large_image"] ?? "", largeText: assets["large_text"] ?? "",
                    smallImage: assets["small_image"] ?? "", smallText: assets["small_text"] ?? "",
                    buttons: (a["buttons"] as? [[String: String]] ?? []).compactMap { $0["label"] },
                    start: (times?["start"] as? NSNumber)?.doubleValue, end: (times?["end"] as? NSNumber)?.doubleValue)
    }

    /// Picture names and ids of the Discord application, for the preview only.
    private func loadAssetList() {
        let id = appID
        guard !id.isEmpty, id != assetsFor,
              let url = URL(string: "https://discord.com/api/v10/oauth2/applications/\(id)/assets") else { return }
        assetsFor = id
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
            for item in list {
                guard let name = item["name"] as? String, let asset = item["id"] as? String else { continue }
                assetURLs[name] = URL(string: "https://cdn.discordapp.com/app-assets/\(id)/\(asset).png")
            }
        }
    }

    private func fetchCover(_ song: [String: Any]) {
        guard let title = song["title"] as? String, let artist = song["artist"] as? String else { return }
        let key = title + "|" + artist
        guard covers[key] == nil else { return }
        covers[key] = ""
        Task {
            let term = "\(artist) \(title)"
            let sources: [(String, String, [(String, String)])] = [("itunes", "https://itunes.apple.com/search", [("term", term), ("entity", "song"), ("limit", "6")]),
                                          ("deezer", "https://api.deezer.com/search", [("q", term), ("limit", "6")])]
            for (source, base, query) in sources {
                var parts = URLComponents(string: base)!
                parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
                guard let url = parts.url, let (data, _) = try? await URLSession.shared.data(from: url) else { continue }
                let reply = await lua.ask(["op": "cover", "title": title, "artist": artist, "source": source,
                                           "payload": String(decoding: data, as: UTF8.self)])
                if let found = reply?["url"] as? String {
                    covers[key] = found
                    return
                }
            }
        }
    }

    /// Reads whichever live telemetry file is newest: ViceLua's telemetry.json or VISE's discord_rpc.json.
    private static func readLiveState(mods: URL) -> (text: String, mtime: Double)? {
        let fm = FileManager.default
        let viceFile = mods.appendingPathComponent("scripts/lml_rpc/telemetry.json")
        let viseFile = mods.appendingPathComponent("scripts/.data/discord_rpc.json")
        let viceDate = (try? fm.attributesOfItem(atPath: viceFile.path))?[.modificationDate] as? Date
        let viseDate = (try? fm.attributesOfItem(atPath: viseFile.path))?[.modificationDate] as? Date

        if let viceDate, viseDate == nil || viceDate >= viseDate!,
           let data = try? Data(contentsOf: viceFile),
           let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var live = raw
            let inWorld = (raw["in_world"] as? Bool) ?? (raw["online"] as? Bool) ?? false
            live["active"] = (raw["active"] as? Bool) ?? true
            live["online"] = inWorld
            live["loading"] = (raw["loading"] as? Bool) ?? false
            live["initial_loading"] = (raw["initial_loading"] as? Bool) ?? false
            live["paused"] = (raw["paused"] as? Bool) ?? false
            if let who = raw["who"] as? String, !who.isEmpty, live["protagonist"] == nil {
                live["protagonist"] = who.prefix(1).uppercased() + who.dropFirst().lowercased()
            }
            if let driving = raw["driving"] as? Bool, live["in_vehicle"] == nil {
                live["in_vehicle"] = driving
            }
            if let vehicle = raw["vehicle"] as? String, !vehicle.isEmpty, live["vehicle_model"] == nil {
                live["vehicle_model"] = vehicle.uppercased()
            }
            if let wanted = raw["wanted"], live["wanted_level"] == nil {
                live["wanted_level"] = wanted
            }
            if live["activity"] == nil {
                live["activity"] = (live["in_vehicle"] as? Bool == true) ? "Driving" : (inWorld ? "On Foot" : "Main Menu / Loading")
            }
            if let wrapped = try? JSONSerialization.data(withJSONObject: ["live": live]),
               let text = String(data: wrapped, encoding: .utf8) {
                return (text, viceDate.timeIntervalSince1970)
            }
        }
        if let viseDate, let text = try? String(contentsOf: viseFile, encoding: .utf8) {
            return (text, viseDate.timeIntervalSince1970)
        }
        return nil
    }

    /// Mission name and completion from the newest save header. Read only.
    private static func newestSave(_ root: URL) -> [String: Any] {
        var best: (Date, URL)?
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey])
        while let file = walker?.nextObject() as? URL {
            guard file.lastPathComponent == "0", file.path.contains("/SARC"),
                  let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
            if best == nil || date > best!.0 { best = (date, file) }
        }
        guard let file = best?.1, let handle = try? FileHandle(forReadingFrom: file) else { return [:] }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 0x164), header.count >= 0x160 else { return [:] }
        let bytes = [UInt8](header)
        guard Array(bytes[0..<4]) == Array("ASAV".utf8) else { return [:] }
        var units: [UInt16] = []
        for i in stride(from: 0x28, to: 0x120, by: 2) {
            let unit = UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
            if unit == 0 { break }
            units.append(unit)
        }
        var mission = String(decoding: units, as: UTF16.self)
            .replacingOccurrences(of: "^\\s*\\(Autosave\\)\\s*", with: "", options: [.regularExpression, .caseInsensitive])
        mission = mission.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [String: Any] = [:]
        if !mission.isEmpty { out["mission"] = mission }
        let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[0x158 + $1]) << (8 * $1) }
        let percent = Float(bitPattern: bits)
        if percent >= 0, percent <= 100 { out["completion_pct"] = (Double(percent) * 100).rounded() / 100 }
        return out
    }
}

/// The bundled Lua interpreter running presence.lua: one JSON line in, one out.
actor LuaBridge {
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?

    private func start() -> Bool {
        if process?.isRunning == true { return true }
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("rpc") else { return false }
        let new = Process()
        new.executableURL = folder.appendingPathComponent("lua")
        new.arguments = [folder.appendingPathComponent("presence.lua").path]
        let send = Pipe(), receive = Pipe()
        new.standardInput = send
        new.standardOutput = receive
        do { try new.run() } catch { return false }
        process = new
        input = send.fileHandleForWriting
        output = receive.fileHandleForReading
        return true
    }

    private func reply(to request: Data) -> Data? {
        guard start(), let input, let output else { return nil }
        do { try input.write(contentsOf: request + Data([10])) } catch { return nil }
        var line = Data()
        while line.last != 10 {
            let chunk = output.availableData
            if chunk.isEmpty { return nil }
            line.append(chunk)
        }
        return line
    }

    nonisolated func ask(_ request: [String: Any]) async -> [String: Any]? {
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              let answer = await reply(to: data) else { return nil }
        return try? JSONSerialization.jsonObject(with: answer) as? [String: Any]
    }
}

/// Discord's local socket protocol.
final class DiscordLink: @unchecked Sendable {
    enum Link { case same, fresh, failed }
    private let queue = DispatchQueue(label: "discord-ipc")
    private var socketID: Int32 = -1
    private var client = ""

    func connect(_ appID: String) async -> Link {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: self.open(appID)) }
        }
    }

    /// Sends the activity, or clears it when nil. Returns a message on failure.
    func send(_ activity: Data?) async -> String? {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: self.set(activity)) }
        }
    }

    func clearAndCloseAsync() async {
        await withCheckedContinuation { done in
            queue.async { self.shutdownLink(); done.resume() }
        }
    }

    func clearAndClose() { queue.sync { shutdownLink() } }

    private func shutdownLink() {
        guard socketID >= 0 else { return }
        _ = set(nil)
        drop()
    }

    private func drop() {
        if socketID >= 0 { close(socketID) }
        socketID = -1
    }

    private func open(_ appID: String) -> Link {
        if socketID >= 0 {
            var byte: UInt8 = 0
            let peeked = recv(socketID, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
            if client == appID && (peeked > 0 || (peeked < 0 && errno == EAGAIN)) { return .same }
            shutdownLink()
        }
        let folders = [NSTemporaryDirectory(), ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp", "/tmp"]
        for folder in folders {
            for n in 0..<10 {
                let path = (folder as NSString).appendingPathComponent("discord-ipc-\(n)")
                guard FileManager.default.fileExists(atPath: path), dial(path) else { continue }
                let hello = try? JSONSerialization.data(withJSONObject: ["v": 1, "client_id": appID])
                if let hello, write(op: 0, hello), let answer = readFrame(), answer.op == 1 {
                    client = appID
                    return .fresh
                }
                drop()
            }
        }
        return .failed
    }

    private func dial(_ path: String) -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        socketID = socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketID >= 0 else { return false }
        var yes: Int32 = 1
        setsockopt(socketID, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(socketID, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socketID, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 { drop() }
        return result == 0
    }

    private func set(_ activity: Data?) -> String? {
        guard socketID >= 0 else { return "Not connected to Discord." }
        var args: [String: Any] = ["pid": Int(getpid())]
        if let activity, let object = try? JSONSerialization.jsonObject(with: activity) { args["activity"] = object }
        let body: [String: Any] = ["cmd": "SET_ACTIVITY", "args": args, "nonce": UUID().uuidString]
        guard let data = try? JSONSerialization.data(withJSONObject: body), write(op: 1, data),
              let answer = readFrame(), answer.op != 2 else {
            drop()
            return "Discord closed the connection."
        }
        if let json = try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any], json["evt"] as? String == "ERROR" {
            let detail = (json["data"] as? [String: Any])?["message"] as? String ?? "unknown error"
            return "Discord rejected the update: \(detail)"
        }
        return nil
    }

    private func write(op: UInt32, _ body: Data) -> Bool {
        var frame = Data()
        for value in [op, UInt32(body.count)] { withUnsafeBytes(of: value.littleEndian) { frame.append(contentsOf: $0) } }
        frame.append(body)
        return frame.withUnsafeBytes { Darwin.send(socketID, $0.baseAddress, $0.count, 0) == $0.count }
    }

    private func readExactly(_ count: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < count {
            let got = recv(socketID, &buffer, min(buffer.count, count - data.count), 0)
            if got <= 0 { return nil }
            data.append(contentsOf: buffer[0..<got])
        }
        return data
    }

    private func readFrame() -> (op: UInt32, body: Data)? {
        guard let head = readExactly(8).map({ [UInt8]($0) }) else { return nil }
        func word(_ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(head[at + $1]) << (8 * $1) } }
        let length = Int(word(4))
        guard length <= 1 << 20, let body = readExactly(length) else { return nil }
        return (word(0), body)
    }
}
