import AppKit
import AVFoundation
import CryptoKit
import Foundation
import Network
import SwiftUI

enum Protagonist: String, Codable, CaseIterable, Identifiable {
    case jason
    case lucia

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .jason: return "Jason"
        case .lucia: return "Lucia"
        }
    }

    var assetName: String { rawValue }

    var accent: Color {
        switch self {
        case .jason: return Color(red: 0.28, green: 0.72, blue: 1.0)
        case .lucia: return Color(red: 0.96, green: 0.36, blue: 0.62)
        }
    }

    var other: Protagonist {
        self == .jason ? .lucia : .jason
    }
}

enum RoomCode {
    private static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    static let length = 6

    static func generate() -> String {
        String((0..<length).map { _ in alphabet.randomElement()! })
    }

    static func normalize(_ input: String) -> String? {
        let cleaned = input
            .uppercased()
            .filter { $0.isLetter || $0.isNumber }
        guard cleaned.count >= 5 && cleaned.count <= 6,
              cleaned.allSatisfy({ alphabet.contains($0) || $0 == "I" || $0 == "O" || $0 == "0" || $0 == "1" }) else {
            return nil
        }
        return cleaned
    }
}

/// Compact masked invite code (`LML-XXXXX-XXXXX-XXX`) for UPnP internet sessions.
/// Encodes IPv4 + port masked with a SHA-256 keystream derived from a 16-bit token.
struct MaskedEndpointCode: Equatable {
    let host: String
    let port: UInt16
    let token: UInt16

    private static let prefix = "LML-"
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let salt = Data("lml-upnp-mp-v1".utf8)

    private static func keystream(for token: UInt16) -> [UInt8] {
        var seed = Data([UInt8(token >> 8), UInt8(token & 0xFF)])
        seed.append(salt)
        return Array(SHA256.hash(data: seed))
    }

    func encode() -> String? {
        let ip = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard ip.count == 4, port > 0 else { return nil }
        let ks = Self.keystream(for: token)
        let bytes: [UInt8] = [
            ip[0] ^ ks[0], ip[1] ^ ks[1], ip[2] ^ ks[2], ip[3] ^ ks[3],
            UInt8(port >> 8) ^ ks[4], UInt8(port & 0xFF) ^ ks[5],
            UInt8(token >> 8), UInt8(token & 0xFF),
        ]
        var buf = 0, bits = 0, out = ""
        for b in bytes {
            buf = (buf << 8) | Int(b); bits += 8
            while bits >= 5 { bits -= 5; out.append(Self.alphabet[(buf >> bits) & 0x1F]) }
        }
        if bits > 0 { out.append(Self.alphabet[(buf << (5 - bits)) & 0x1F]) }
        return "\(Self.prefix)\(out.prefix(5))-\(out.dropFirst(5).prefix(5))-\(out.dropFirst(10))"
    }

    static func decode(_ input: String) -> MaskedEndpointCode? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.hasPrefix(prefix) else { return nil }
        let body = String(trimmed.dropFirst(prefix.count))
        var map: [Character: Int] = [:]
        for (i, c) in alphabet.enumerated() { map[c] = i }
        var buf = 0, bits = 0, bytes: [UInt8] = []
        for ch in body where ch != "-" && ch != " " {
            guard let v = map[ch] else { return nil }
            buf = (buf << 5) | v; bits += 5
            if bits >= 8 { bits -= 8; bytes.append(UInt8((buf >> bits) & 0xFF)) }
        }
        guard bytes.count == 8 else { return nil }
        let token = (UInt16(bytes[6]) << 8) | UInt16(bytes[7])
        let ks = keystream(for: token)
        let port = (UInt16(bytes[4] ^ ks[4]) << 8) | UInt16(bytes[5] ^ ks[5])
        guard port > 0 else { return nil }
        let host = "\(bytes[0] ^ ks[0]).\(bytes[1] ^ ks[1]).\(bytes[2] ^ ks[2]).\(bytes[3] ^ ks[3])"
        return MaskedEndpointCode(host: host, port: port, token: token)
    }
}

enum MultiplayerMode: String, Codable, CaseIterable, Identifiable {
    case storyStart = "story_start"
    case storyHostSave = "story_host_save"
    case freeRoam = "free_roam"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .storyStart: return "Start Story from Start"
        case .storyHostSave: return "Start Story from Host's Save"
        case .freeRoam: return "Free Roam"
        }
    }

    var shortLabel: String {
        switch self {
        case .storyStart: return "Story (New)"
        case .storyHostSave: return "Story (Host Save)"
        case .freeRoam: return "Free Roam"
        }
    }

    var summary: String {
        switch self {
        case .storyStart: return "Fresh isolated multiplayer save slot."
        case .storyHostSave: return "Copies host's Story save into a separate MP folder."
        case .freeRoam: return "Isolated free-roam slot (stores, cruising, chaos)."
        }
    }
}

struct MPChatMessage: Identifiable, Equatable {
    let id = UUID()
    let sender: String
    let protagonist: Protagonist
    let text: String
    let timestamp: Date
    let isSelf: Bool
}

private struct MPMessage: Codable {
    var type: String
    var code: String?
    var name: String?
    var protagonist: String?
    var hostName: String?
    var hostProtagonist: String?
    var guestName: String?
    var guestProtagonist: String?
    var inActivePlay: Bool?
    var mode: String?
    var text: String?
    var audio: String?
    var reason: String?
    var message: String?
    var pubKey: String?
    var seq: UInt64?
    var box: String?
    var sync: String? // base64 48-byte binary SyncPacket (LML2)
}

@MainActor
final class LocalMultiplayerSession: ObservableObject {
    enum Role: String {
        case none
        case host
        case guest
    }

    enum Phase: String {
        case idle
        case hosting
        case connecting
        case lobby
        case activePlay
    }

    struct RejectionPrompt: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
        let isDuplicateProtagonist: Bool
        let conflictingProtagonist: Protagonist?
    }

    enum UPnPState: Equatable {
        case off
        case mapping
        case ready
        case unavailable(String)
    }

    static let maxPlayers = 2
    private static let bonjourType = "_lmlmp._tcp"
    private static let selectedProtagonistKey = "mpSelectedProtagonist"
    private static let pickerSeenKey = "mpCharacterPickerSeen"
    private static let playerNameKey = "mpLocalPlayerName"
    private static let upnpEnabledKey = "mpAutoUPnPEnabled"

    @Published var selectedProtagonist: Protagonist
    @Published var hasPickedCharacterOnce: Bool
    @Published var playerName: String
    @Published var autoUPnP: Bool
    @Published var upnpState: UPnPState = .off
    @Published var internetJoinCode: String = ""
    @Published var mode: MultiplayerMode = .storyStart
    @Published var separatedSaveStatus: String = ""
    @Published var chatMessages: [MPChatMessage] = []
    @Published var voiceEnabled: Bool = false
    @Published var micMuted: Bool = false
    @Published var voiceStatus: String = ""
    @Published var localMicLevel: Float = 0
    @Published var remoteSpeaking: Bool = false
    @Published var isEncrypted: Bool = false
    @Published var role: Role = .none
    @Published var phase: Phase = .idle
    @Published var roomCode: String = ""
    @Published var hostPort: UInt16 = 0
    @Published var remoteName: String = ""
    @Published var remoteProtagonist: Protagonist?
    @Published var statusMessage: String = ""
    @Published var errorMessage: String = ""
    @Published var rejectionPrompt: RejectionPrompt?

    private static let maxBufferBytes = 256 * 1024
    private static let maxVoiceFrameBytes = 16 * 1024
    private static let syncPacketBytes = 64 // matches sizeof(lml::coop::SyncPacket)
    private static let launcherSyncPort: UInt16 = 49777
    private static let pluginSyncPort: UInt16 = 49778

    @Published var syncPacketsSent: Int = 0
    @Published var syncPacketsReceived: Int = 0

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var syncListener: NWListener?
    private var syncOutConn: NWConnection?
    private var browseTimeout: DispatchWorkItem?
    private var guestConnection: NWConnection?
    private var clientConnection: NWConnection?
    private var incomingBuffers: [ObjectIdentifier: Data] = [:]
    private var cryptoSessions: [ObjectIdentifier: MPTransportCrypto] = [:]
    private var handshakeTimers: [ObjectIdentifier: DispatchWorkItem] = [:]
    private var pendingGuestCode: String = ""
    private var remoteSpeakDecay: DispatchWorkItem?
    private let upnpMapper = UPnPPortMapper()
    private var activeUPnPMapping: UPnPPortMapper.Mapping?
    private var expectedToken: String = ""
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var playbackFormat: AVAudioFormat?
    private weak var modsStore: ModStore?

    var isInSession: Bool {
        role != .none && phase != .idle
    }

    /// Disables protagonist swapping while in a multiplayer session (lobby and active play).
    var isCharacterSwapLocked: Bool {
        isInSession
    }

    var playerCount: Int {
        switch role {
        case .none: return 0
        case .host: return guestConnection != nil && remoteProtagonist != nil ? 2 : 1
        case .guest: return (phase == .lobby || phase == .activePlay) ? 2 : 1
        }
    }

    init() {
        let savedChar = UserDefaults.standard.string(forKey: Self.selectedProtagonistKey)
            .flatMap(Protagonist.init(rawValue:))
        self.selectedProtagonist = savedChar ?? .jason
        self.hasPickedCharacterOnce = UserDefaults.standard.bool(forKey: Self.pickerSeenKey)
        self.autoUPnP = UserDefaults.standard.object(forKey: Self.upnpEnabledKey) as? Bool ?? true
        let savedName = UserDefaults.standard.string(forKey: Self.playerNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.playerName = savedName.isEmpty ? (Host.current().localizedName ?? "Player") : savedName
    }

    func attachStore(_ store: ModStore) {
        self.modsStore = store
        writeLockFile()
    }

    func setAutoUPnP(_ enabled: Bool) {
        autoUPnP = enabled
        UserDefaults.standard.set(enabled, forKey: Self.upnpEnabledKey)
        if role == .host && (phase == .lobby || phase == .activePlay) {
            if enabled {
                enableUPnPMapping()
            } else {
                disableUPnPMapping()
            }
        }
    }

    private func enableUPnPMapping() {
        guard role == .host, hostPort > 0 else { return }
        let port = hostPort
        let token = UInt16.random(in: 1...UInt16.max)
        expectedToken = String(format: "%04X", token)
        upnpState = .mapping
        internetJoinCode = ""
        Task { [weak self] in
            guard let self else { return }
            do {
                let mapping = try await self.upnpMapper.mapTCPPort(port)
                await MainActor.run {
                    guard self.role == .host, self.hostPort == port, self.autoUPnP else {
                        Task { await self.upnpMapper.unmap(mapping) }
                        return
                    }
                    self.activeUPnPMapping = mapping
                    self.upnpState = .ready
                    self.internetJoinCode = MaskedEndpointCode(
                        host: mapping.externalIPv4,
                        port: mapping.externalPort,
                        token: token
                    ).encode() ?? ""
                }
            } catch {
                await MainActor.run {
                    guard self.role == .host, self.hostPort == port else { return }
                    self.upnpState = .unavailable(error.localizedDescription)
                    self.internetJoinCode = ""
                }
            }
        }
    }

    private func disableUPnPMapping() {
        let old = activeUPnPMapping
        activeUPnPMapping = nil
        internetJoinCode = ""
        expectedToken = ""
        upnpState = .off
        if let old {
            Task { [upnpMapper] in
                await upnpMapper.unmap(old)
            }
        }
    }

    func updatePlayerName(_ newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        playerName = trimmed.isEmpty ? "Player" : String(trimmed.prefix(24))
        UserDefaults.standard.set(playerName, forKey: Self.playerNameKey)
    }

    /// Selects the player's protagonist. Ignored while locked in a multiplayer session.
    @discardableResult
    func selectProtagonist(_ choice: Protagonist, markPickerSeen: Bool = false) -> Bool {
        if isCharacterSwapLocked {
            statusMessage = "Character swapping is disabled while in a multiplayer session."
            return false
        }
        selectedProtagonist = choice
        UserDefaults.standard.set(choice.rawValue, forKey: Self.selectedProtagonistKey)
        if markPickerSeen {
            hasPickedCharacterOnce = true
            UserDefaults.standard.set(true, forKey: Self.pickerSeenKey)
        }
        writeLockFile()
        return true
    }

    func markPickerSeen() {
        hasPickedCharacterOnce = true
        UserDefaults.standard.set(true, forKey: Self.pickerSeenKey)
    }

    // MARK: - Hosting (6-letter Bonjour room code, zero servers, no IP in code)

    func startHosting() {
        stopSession(silent: true)
        errorMessage = ""
        rejectionPrompt = nil
        roomCode = RoomCode.generate()

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: .any)
            listener.service = NWListener.Service(name: roomCode, type: Self.bonjourType)
            self.listener = listener
            self.role = .host
            self.phase = .hosting
            self.remoteName = ""
            self.remoteProtagonist = nil
            self.statusMessage = "Starting local room..."

            listener.stateUpdateHandler = { [weak self] newState in
                Task { @MainActor in
                    guard let self, self.listener === listener else { return }
                    switch newState {
                    case .ready:
                        self.hostPort = listener.port?.rawValue ?? 0
                        self.phase = .lobby
                        self.statusMessage = "Room \(self.roomCode) is live. Waiting for 1 guest (1/\(Self.maxPlayers))."
                        if self.autoUPnP {
                            self.enableUPnPMapping()
                        }
                        self.writeLockFile()
                    case .failed(let error):
                        self.errorMessage = "Local host failed: \(error.localizedDescription)"
                        self.stopSession(silent: true)
                    case .cancelled:
                        break
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in
                    guard let self, self.role == .host else {
                        conn.cancel()
                        return
                    }
                    self.handleIncomingConnection(conn)
                }
            }

            listener.start(queue: .main)
            writeLockFile()
        } catch {
            errorMessage = "Could not start local TCP listener: \(error.localizedDescription)"
            stopSession(silent: true)
        }
    }

    func setMode(_ newMode: MultiplayerMode) {
        guard role == .none || role == .host else { return }
        mode = newMode
        prepareSeparatedSave(for: newMode)
        if role == .host, let guestConnection, let remoteProtagonist {
            let msg = MPMessage(
                type: "state",
                hostName: playerName,
                hostProtagonist: selectedProtagonist.rawValue,
                guestName: remoteName,
                guestProtagonist: remoteProtagonist.rawValue,
                inActivePlay: phase == .activePlay,
                mode: newMode.rawValue
            )
            send(msg, on: guestConnection)
        }
        writeLockFile()
    }

    private var multiplayerSavesRoot: URL {
        SavesView.savesRoot.deletingLastPathComponent().appendingPathComponent("MultiplayerSaves", isDirectory: true)
    }

    func prepareSeparatedSave(for targetMode: MultiplayerMode) {
        let fm = FileManager.default
        let dst = multiplayerSavesRoot.appendingPathComponent(targetMode.rawValue, isDirectory: true)
        do {
            try fm.createDirectory(at: dst, withIntermediateDirectories: true)
            if targetMode == .storyHostSave && role != .guest {
                if let latest = latestStorySaveFolder() {
                    let snap = dst.appendingPathComponent("host_snapshot", isDirectory: true)
                    if fm.fileExists(atPath: snap.path) { try fm.removeItem(at: snap) }
                    try fm.copyItem(at: latest, to: snap)
                    separatedSaveStatus = "Copied host Story save into separate MP folder (normal Story save untouched)."
                } else {
                    separatedSaveStatus = "Separate MP folder ready (no Story save found to copy yet)."
                }
            } else {
                separatedSaveStatus = "Using isolated MP folder: MultiplayerSaves/\(targetMode.rawValue) (normal Story saves untouched)."
            }
        } catch {
            separatedSaveStatus = "Could not prepare isolated MP save folder: \(error.localizedDescription)"
        }
    }

    private func latestStorySaveFolder() -> URL? {
        let fm = FileManager.default
        let root = SavesView.savesRoot
        func children(_ url: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        }
        func mtime(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        return children(root)
            .flatMap { children($0.appendingPathComponent("saves")) }
            .flatMap(children)
            .filter { $0.lastPathComponent.hasPrefix("00000000-0000-0000-0000-") }
            .max { mtime($0) < mtime($1) }
    }

    // MARK: - Text Chat

    func sendChat(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let conn = (role == .host ? guestConnection : clientConnection) else { return }
        let clipped = String(text.prefix(400))
        chatMessages.append(MPChatMessage(
            sender: playerName,
            protagonist: selectedProtagonist,
            text: clipped,
            timestamp: Date(),
            isSelf: true
        ))
        let msg = MPMessage(
            type: "chat",
            name: playerName,
            protagonist: selectedProtagonist.rawValue,
            text: clipped
        )
        send(msg, on: conn)
    }

    // MARK: - Voice Chat (16 kHz mono Int16 PCM via AVAudioEngine)

    func toggleVoiceChat() {
        if voiceEnabled {
            stopVoiceChat()
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                if !granted {
                    self.voiceStatus = "Microphone access denied in System Settings."
                    return
                }
                self.startVoiceChat()
            }
        }
    }

    private func startVoiceChat() {
        stopVoiceChat()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        guard let wireFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true) else {
            voiceStatus = "Could not configure voice audio format."
            return
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: wireFormat)

        let input = engine.inputNode
        let hwFormat = input.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: hwFormat, to: wireFormat) else {
            voiceStatus = "Microphone format conversion unavailable."
            return
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let ratio = wireFormat.sampleRate / hwFormat.sampleRate
            let outCap = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: wireFormat, frameCapacity: outCap) else { return }
            var supplied = false
            var convErr: NSError?
            converter.convert(to: outBuf, error: &convErr) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true
                status.pointee = .haveData
                return buffer
            }
            guard convErr == nil, outBuf.frameLength > 0, let ch = outBuf.int16ChannelData else { return }
            let sampleCount = Int(outBuf.frameLength)
            let byteCount = sampleCount * 2
            guard byteCount <= Self.maxVoiceFrameBytes else { return }
            // Compute RMS mic level for live meter
            var sumSq: Double = 0
            for i in 0..<sampleCount {
                let s = Double(ch[0][i]) / 32768.0
                sumSq += s * s
            }
            let rms = min(1.0, Float(sqrt(sumSq / Double(max(1, sampleCount))) * 3.5))
            let b64 = Data(bytes: ch[0], count: byteCount).base64EncodedString()
            Task { @MainActor in
                self.localMicLevel = self.micMuted ? 0 : rms
                guard self.voiceEnabled, !self.micMuted,
                      let conn = (self.role == .host ? self.guestConnection : self.clientConnection) else { return }
                self.send(MPMessage(type: "voice", audio: b64), on: conn)
            }
        }

        do {
            try engine.start()
            player.play()
            audioEngine = engine
            playerNode = player
            playbackFormat = wireFormat
            voiceEnabled = true
            micMuted = false
            voiceStatus = "Voice live (16 kHz local P2P)."
        } catch {
            voiceStatus = "Voice start failed: \(error.localizedDescription)"
        }
    }

    func stopVoiceChat() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        playerNode?.stop()
        audioEngine?.stop()
        audioEngine = nil
        playerNode = nil
        playbackFormat = nil
        voiceEnabled = false
        localMicLevel = 0
        remoteSpeaking = false
        remoteSpeakDecay?.cancel()
        remoteSpeakDecay = nil
        voiceStatus = ""
    }

    private func playIncomingVoice(_ b64: String) {
        guard voiceEnabled,
              let engine = audioEngine, engine.isRunning,
              let player = playerNode,
              let fmt = playbackFormat,
              let raw = Data(base64Encoded: b64),
              raw.count >= 2, raw.count <= Self.maxVoiceFrameBytes else { return }
        let frames = AVAudioFrameCount(raw.count / 2)
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames),
              let ch = buf.int16ChannelData else { return }
        buf.frameLength = frames
        raw.copyBytes(to: UnsafeMutableRawBufferPointer(start: ch[0], count: Int(frames) * 2))
        if !player.isPlaying { player.play() }
        player.scheduleBuffer(buf, completionHandler: nil)

        remoteSpeaking = true
        remoteSpeakDecay?.cancel()
        let decay = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.remoteSpeaking = false }
        }
        remoteSpeakDecay = decay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: decay)
    }

    func setActivePlay(_ active: Bool) {
        guard role == .host, phase == .lobby || phase == .activePlay else { return }
        phase = active ? .activePlay : .lobby
        statusMessage = active
            ? "Active play started — protagonist swapping is locked."
            : "Returned to lobby — protagonist swapping remains locked."
        if let guestConnection, let remoteProtagonist {
            let msg = MPMessage(
                type: "state",
                hostName: playerName,
                hostProtagonist: selectedProtagonist.rawValue,
                guestName: remoteName,
                guestProtagonist: remoteProtagonist.rawValue,
                inActivePlay: active
            )
            send(msg, on: guestConnection)
        }
        writeLockFile()
    }

    private func handleIncomingConnection(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        // Drop unauthenticated connections that don't finish handshake within 5 seconds.
        let timer = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.guestConnection !== conn else { return }
                self.incomingBuffers.removeValue(forKey: id)
                self.cryptoSessions.removeValue(forKey: id)
                self.handshakeTimers.removeValue(forKey: id)
                conn.cancel()
            }
        }
        handshakeTimers[id] = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timer)

        conn.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor in
                guard let self else { return }
                switch newState {
                case .failed, .cancelled:
                    self.cleanupConnection(conn)
                default:
                    break
                }
            }
        }
        conn.start(queue: .main)
        receiveLoop(on: conn)
    }

    private func handleHostMessage(_ msg: MPMessage, from conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        switch msg.type {
        case "hello":
            // Key agreement handshake bound to the room code / UPnP token.
            let sentCode = (msg.code ?? "").uppercased()
            let validBonjour = !roomCode.isEmpty && sentCode == roomCode
            let validUPnP = !expectedToken.isEmpty && sentCode == expectedToken
            guard validBonjour || validUPnP, let peerKey = msg.pubKey else {
                sendAndClosePlain(MPMessage(type: "reject", reason: "code", message: "Room code did not match this host."), on: conn)
                return
            }
            let crypto = MPTransportCrypto()
            do {
                try crypto.establish(peerPublicKeyBase64: peerKey, isHost: true, roomSalt: sentCode)
                cryptoSessions[id] = crypto
                sendPlain(MPMessage(type: "hello_ack", pubKey: crypto.publicKeyBase64), on: conn)
            } catch {
                sendAndClosePlain(MPMessage(type: "reject", reason: "crypto", message: "Encrypted handshake failed."), on: conn)
            }
            return

        case "join":
            // Require completed E2E encryption before accepting join.
            guard cryptoSessions[id]?.isReady == true else {
                sendAndClosePlain(MPMessage(type: "reject", reason: "crypto", message: "Encryption required."), on: conn)
                return
            }
            // Validate room code (Bonjour) OR masked UPnP token
            let sent = (msg.code ?? "").uppercased()
            let validBonjour = !roomCode.isEmpty && sent == roomCode
            let validUPnP = !expectedToken.isEmpty && sent == expectedToken
            guard validBonjour || validUPnP else {
                let reject = MPMessage(
                    type: "reject",
                    reason: "code",
                    message: "Room code did not match this host."
                )
                sendAndClose(reject, on: conn)
                return
            }
            // Enforce strict 2-player cap (host + 1 guest)
            if let existing = guestConnection, existing !== conn {
                let reject = MPMessage(
                    type: "reject",
                    reason: "full",
                    message: "This session is already full (2/2 players)."
                )
                sendAndClose(reject, on: conn)
                return
            }
            // Validate protagonist
            guard let guestChar = msg.protagonist.flatMap(Protagonist.init(rawValue:)) else {
                let reject = MPMessage(
                    type: "reject",
                    reason: "invalid_protagonist",
                    message: "Invalid protagonist selection."
                )
                sendAndClose(reject, on: conn)
                return
            }
            // Requirement 4: Host-authoritative unique protagonist enforcement
            if guestChar == selectedProtagonist {
                let reject = MPMessage(
                    type: "reject",
                    reason: "duplicate_protagonist",
                    message: "Both players picked \(guestChar.displayName). One player must switch characters before joining."
                )
                statusMessage = "Rejected a join attempt: guest also picked \(guestChar.displayName)."
                sendAndClose(reject, on: conn)
                return
            }
            // Accepted!
            handshakeTimers.removeValue(forKey: ObjectIdentifier(conn))?.cancel()
            guestConnection = conn
            isEncrypted = cryptoSessions[ObjectIdentifier(conn)]?.isReady == true
            startLocalSyncBridge()
            remoteName = (msg.name ?? "Guest").trimmingCharacters(in: .whitespacesAndNewlines)
            if remoteName.isEmpty { remoteName = "Guest" }
            remoteProtagonist = guestChar
            if phase == .hosting { phase = .lobby }
            statusMessage = "\(remoteName) joined as \(guestChar.displayName) (2/\(Self.maxPlayers))."
            let welcome = MPMessage(
                type: "welcome",
                hostName: playerName,
                hostProtagonist: selectedProtagonist.rawValue,
                guestName: remoteName,
                guestProtagonist: guestChar.rawValue,
                inActivePlay: phase == .activePlay,
                mode: mode.rawValue
            )
            send(welcome, on: conn)
            writeLockFile()

        case "chat":
            if let text = msg.text, !text.isEmpty {
                chatMessages.append(MPChatMessage(
                    sender: msg.name ?? (remoteName.isEmpty ? "Guest" : remoteName),
                    protagonist: msg.protagonist.flatMap(Protagonist.init(rawValue:)) ?? remoteProtagonist ?? selectedProtagonist.other,
                    text: text,
                    timestamp: Date(),
                    isSelf: false
                ))
            }

        case "voice":
            if let b64 = msg.audio { playIncomingVoice(b64) }

        case "sync":
            if let b64 = msg.sync { forwardSyncToPlugin(b64) }

        case "leave":
            if guestConnection === conn {
                let leftName = remoteName.isEmpty ? "Guest" : remoteName
                guestConnection = nil
                remoteName = ""
                remoteProtagonist = nil
                statusMessage = "\(leftName) left the session (1/\(Self.maxPlayers))."
                incomingBuffers.removeValue(forKey: ObjectIdentifier(conn))
                conn.cancel()
                writeLockFile()
            }

        default:
            break
        }
    }

    // MARK: - Joining (6-letter Bonjour OR masked LML-... UPnP Internet code)

    func joinSession(codeInput: String) {
        let trimmed = codeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.uppercased().hasPrefix("LML-") {
            guard let decoded = MaskedEndpointCode.decode(trimmed),
                  let nwPort = NWEndpoint.Port(rawValue: decoded.port) else {
                errorMessage = "Invalid internet join code."
                return
            }
            stopSession(silent: true)
            errorMessage = ""
            rejectionPrompt = nil
            role = .guest
            phase = .connecting
            roomCode = ""
            statusMessage = "Connecting to host over internet..."
            writeLockFile()
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(decoded.host), port: nwPort)
            connect(to: endpoint, code: String(format: "%04X", decoded.token))
            return
        }

        guard let normalized = RoomCode.normalize(codeInput) else {
            errorMessage = "Enter a 6-letter room code (Wi-Fi/Mac) or an LML-... internet code."
            return
        }
        stopSession(silent: true)
        errorMessage = ""
        rejectionPrompt = nil

        self.role = .guest
        self.phase = .connecting
        self.roomCode = normalized
        self.statusMessage = "Looking for room \(normalized)..."
        self.writeLockFile()

        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: Self.bonjourType, domain: nil), using: params)
        self.browser = browser

        let timeout = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.role == .guest, self.clientConnection == nil else { return }
                self.errorMessage = "Could not find room \(normalized) on this Mac or local network."
                self.stopSession(silent: true)
            }
        }
        self.browseTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, self.browser === browser, self.clientConnection == nil else { return }
                for result in results {
                    if case let .service(name, _, _, _) = result.endpoint,
                       name.uppercased() == normalized {
                        self.browseTimeout?.cancel()
                        self.browseTimeout = nil
                        browser.cancel()
                        self.browser = nil
                        self.connect(to: result.endpoint, code: normalized)
                        return
                    }
                }
            }
        }

        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.browser === browser else { return }
                if case let .failed(error) = state {
                    self.errorMessage = "Room discovery failed: \(error.localizedDescription)"
                    self.stopSession(silent: true)
                }
            }
        }

        browser.start(queue: .main)
    }

    private func connect(to endpoint: NWEndpoint, code: String) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        self.clientConnection = conn
        self.pendingGuestCode = code
        let crypto = MPTransportCrypto()
        self.cryptoSessions[ObjectIdentifier(conn)] = crypto
        self.statusMessage = "Securing encrypted connection..."

        conn.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor in
                guard let self, self.clientConnection === conn else { return }
                switch newState {
                case .ready:
                    let hello = MPMessage(
                        type: "hello",
                        code: code,
                        pubKey: crypto.publicKeyBase64
                    )
                    self.sendPlain(hello, on: conn)
                case .failed(let error):
                    self.errorMessage = "Could not join room: \(error.localizedDescription)"
                    self.stopSession(silent: true)
                case .cancelled:
                    break
                default:
                    break
                }
            }
        }

        conn.start(queue: .main)
        receiveLoop(on: conn)
    }

    private func handleGuestMessage(_ msg: MPMessage) {
        switch msg.type {
        case "hello_ack":
            guard let conn = clientConnection,
                  let crypto = cryptoSessions[ObjectIdentifier(conn)],
                  let hostKey = msg.pubKey else {
                errorMessage = "Encrypted handshake failed."
                stopSession(silent: true)
                return
            }
            do {
                try crypto.establish(peerPublicKeyBase64: hostKey, isHost: false, roomSalt: pendingGuestCode)
                isEncrypted = true
                let join = MPMessage(
                    type: "join",
                    code: pendingGuestCode,
                    name: playerName,
                    protagonist: selectedProtagonist.rawValue
                )
                send(join, on: conn)
            } catch {
                errorMessage = "Encrypted key agreement failed."
                stopSession(silent: true)
            }

        case "welcome":
            remoteName = msg.hostName ?? "Host"
            remoteProtagonist = msg.hostProtagonist.flatMap(Protagonist.init(rawValue:))
            if let m = msg.mode.flatMap(MultiplayerMode.init(rawValue:)) {
                mode = m
                prepareSeparatedSave(for: m)
            }
            phase = (msg.inActivePlay == true) ? .activePlay : .lobby
            startLocalSyncBridge()
            let hostChar = remoteProtagonist?.displayName ?? "Unknown"
            statusMessage = "Connected to \(remoteName) (\(hostChar)). You are \(selectedProtagonist.displayName) (2/\(Self.maxPlayers))."
            writeLockFile()

        case "state":
            if let hn = msg.hostName { remoteName = hn }
            if let hp = msg.hostProtagonist.flatMap(Protagonist.init(rawValue:)) { remoteProtagonist = hp }
            if let m = msg.mode.flatMap(MultiplayerMode.init(rawValue:)) {
                mode = m
                prepareSeparatedSave(for: m)
            }
            let active = msg.inActivePlay == true
            phase = active ? .activePlay : .lobby
            statusMessage = active
                ? "Host started active play — protagonist swapping is locked."
                : "Host returned to lobby — protagonist swapping remains locked."
            writeLockFile()

        case "chat":
            if let text = msg.text, !text.isEmpty {
                chatMessages.append(MPChatMessage(
                    sender: msg.name ?? (remoteName.isEmpty ? "Host" : remoteName),
                    protagonist: msg.protagonist.flatMap(Protagonist.init(rawValue:)) ?? remoteProtagonist ?? selectedProtagonist.other,
                    text: text,
                    timestamp: Date(),
                    isSelf: false
                ))
            }

        case "voice":
            if let b64 = msg.audio { playIncomingVoice(b64) }

        case "sync":
            if let b64 = msg.sync { forwardSyncToPlugin(b64) }

        case "reject":
            let message = msg.message ?? "Join rejected by host."
            let isDup = msg.reason == "duplicate_protagonist"
            let conflict = isDup ? selectedProtagonist : nil
            stopSession(silent: true)
            rejectionPrompt = RejectionPrompt(
                title: isDup ? "Protagonist Already Taken" : "Could Not Join Session",
                message: message,
                isDuplicateProtagonist: isDup,
                conflictingProtagonist: conflict
            )
            errorMessage = message

        case "leave":
            let leftHost = remoteName.isEmpty ? "Host" : remoteName
            stopSession(silent: true)
            statusMessage = "\(leftHost) closed the local session."

        default:
            break
        }
    }

    func stopSession(silent: Bool = false) {
        if let conn = guestConnection {
            sendAndClose(MPMessage(type: "leave"), on: conn)
        }
        if let conn = clientConnection {
            sendAndClose(MPMessage(type: "leave"), on: conn)
        }
        stopVoiceChat()
        stopLocalSyncBridge()
        disableUPnPMapping()
        chatMessages.removeAll()
        browseTimeout?.cancel()
        browseTimeout = nil
        browser?.cancel()
        browser = nil
        listener?.cancel()
        listener = nil
        guestConnection = nil
        clientConnection = nil
        incomingBuffers.removeAll()
        cryptoSessions.removeAll()
        for t in handshakeTimers.values { t.cancel() }
        handshakeTimers.removeAll()
        isEncrypted = false
        pendingGuestCode = ""
        role = .none
        phase = .idle
        roomCode = ""
        hostPort = 0
        remoteName = ""
        remoteProtagonist = nil
        if !silent {
            statusMessage = "Left session. Character swapping is unlocked."
        }
        writeLockFile()
    }

    // MARK: - Transport Helpers (E2E AES-256-GCM newline-delimited JSON)

    private func sendPlain(_ msg: MPMessage, on conn: NWConnection) {
        guard var data = try? JSONEncoder().encode(msg) else { return }
        data.append(0x0A)
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendAndClosePlain(_ msg: MPMessage, on conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        incomingBuffers.removeValue(forKey: id)
        cryptoSessions.removeValue(forKey: id)
        handshakeTimers.removeValue(forKey: id)?.cancel()
        guard var data = try? JSONEncoder().encode(msg) else {
            conn.cancel()
            return
        }
        data.append(0x0A)
        conn.send(content: data, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private func encodeWire(_ msg: MPMessage, for conn: NWConnection) -> Data? {
        guard let plain = try? JSONEncoder().encode(msg) else { return nil }
        let id = ObjectIdentifier(conn)
        if let crypto = cryptoSessions[id], crypto.isReady {
            guard let env = try? crypto.seal(plain),
                  var wrapped = try? JSONEncoder().encode(MPMessage(type: "enc", seq: env.seq, box: env.box)) else {
                return nil
            }
            wrapped.append(0x0A)
            return wrapped
        }
        var out = plain
        out.append(0x0A)
        return out
    }

    private func send(_ msg: MPMessage, on conn: NWConnection) {
        guard let data = encodeWire(msg, for: conn) else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendAndClose(_ msg: MPMessage, on conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        let data = encodeWire(msg, for: conn)
        incomingBuffers.removeValue(forKey: id)
        cryptoSessions.removeValue(forKey: id)
        handshakeTimers.removeValue(forKey: id)?.cancel()
        guard let data else {
            conn.cancel()
            return
        }
        conn.send(content: data, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private func receiveLoop(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 32768) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                let id = ObjectIdentifier(conn)
                if let data, !data.isEmpty {
                    var buf = self.incomingBuffers[id] ?? Data()
                    // Hard cap receive buffer to prevent memory-exhaustion DoS.
                    if buf.count + data.count > Self.maxBufferBytes {
                        self.cleanupConnection(conn)
                        conn.cancel()
                        return
                    }
                    buf.append(data)
                    while let nl = buf.firstIndex(of: 0x0A) {
                        let line = Data(buf.prefix(upTo: nl))
                        buf.removeSubrange(...nl)
                        guard let outer = try? JSONDecoder().decode(MPMessage.self, from: line) else { continue }
                        let msg: MPMessage
                        if outer.type == "enc", let seq = outer.seq, let box = outer.box,
                           let crypto = self.cryptoSessions[id], crypto.isReady {
                            guard let plain = try? crypto.open(.init(seq: seq, box: box)),
                                  let inner = try? JSONDecoder().decode(MPMessage.self, from: plain) else {
                                // Invalid tag or replay attack: drop connection immediately.
                                self.cleanupConnection(conn)
                                conn.cancel()
                                return
                            }
                            msg = inner
                        } else if outer.type == "hello" || outer.type == "hello_ack" || outer.type == "reject" {
                            msg = outer
                        } else {
                            // Refuse unexpected plaintext traffic after handshake.
                            continue
                        }
                        if self.role == .host {
                            self.handleHostMessage(msg, from: conn)
                        } else if self.role == .guest {
                            self.handleGuestMessage(msg)
                        }
                    }
                    self.incomingBuffers[id] = buf
                }
                if isComplete || error != nil {
                    self.cleanupConnection(conn)
                    return
                }
                self.receiveLoop(on: conn)
            }
        }
    }

    private func cleanupConnection(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        incomingBuffers.removeValue(forKey: id)
        cryptoSessions.removeValue(forKey: id)
        handshakeTimers.removeValue(forKey: id)?.cancel()
        if guestConnection === conn {
            let leftName = remoteName.isEmpty ? "Guest" : remoteName
            guestConnection = nil
            isEncrypted = false
            remoteName = ""
            remoteProtagonist = nil
            if role == .host {
                statusMessage = "\(leftName) disconnected (1/\(Self.maxPlayers))."
            }
            writeLockFile()
        } else if clientConnection === conn {
            clientConnection = nil
            isEncrypted = false
            if role == .guest {
                role = .none
                phase = .idle
                remoteName = ""
                remoteProtagonist = nil
                if errorMessage.isEmpty && rejectionPrompt == nil {
                    statusMessage = "Disconnected from host."
                }
                writeLockFile()
            }
        }
    }

    // MARK: - Loopback UDP Sync Bridge (48-byte binary <-> lml_coop_sync.asi, zero disk I/O)

    private func startLocalSyncBridge() {
        stopLocalSyncBridge()
        syncPacketsSent = 0
        syncPacketsReceived = 0

        if let port = NWEndpoint.Port(rawValue: Self.pluginSyncPort) {
            let out = NWConnection(host: .ipv4(.loopback), port: port, using: .udp)
            out.start(queue: .main)
            syncOutConn = out
        }

        if let listenPort = NWEndpoint.Port(rawValue: Self.launcherSyncPort),
           let udpListener = try? NWListener(using: .udp, on: listenPort) {
            udpListener.newConnectionHandler = { [weak self] conn in
                conn.start(queue: .main)
                Task { @MainActor in
                    self?.receiveLocalSyncLoop(on: conn)
                }
            }
            udpListener.start(queue: .main)
            syncListener = udpListener
        }
    }

    private func receiveLocalSyncLoop(on conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            Task { @MainActor in
                guard let self else { return }
                if let data, data.count == Self.syncPacketBytes,
                   let peer = (self.role == .host ? self.guestConnection : self.clientConnection),
                   self.isEncrypted {
                    self.syncPacketsSent &+= 1
                    self.send(MPMessage(type: "sync", sync: data.base64EncodedString()), on: peer)
                }
                if error == nil, self.syncListener != nil {
                    self.receiveLocalSyncLoop(on: conn)
                }
            }
        }
    }

    private func forwardSyncToPlugin(_ b64: String) {
        guard let raw = Data(base64Encoded: b64),
              raw.count == Self.syncPacketBytes,
              let out = syncOutConn else { return }
        syncPacketsReceived &+= 1
        out.send(content: raw, completion: .contentProcessed { _ in })
    }

    private func stopLocalSyncBridge() {
        syncListener?.cancel()
        syncListener = nil
        syncOutConn?.cancel()
        syncOutConn = nil
    }

    // MARK: - Character Swap Lock Persistence

    private func writeLockFile() {
        guard let mods = modsStore?.modsDir else { return }
        let fm = FileManager.default
        // Silently install backend C++ co-op sync plugin (hidden from Mods tab).
        if isInSession,
           let srcASI = Bundle.main.resourceURL?.appendingPathComponent("lml-coop/lml_coop_sync.asi"),
           fm.fileExists(atPath: srcASI.path) {
            let dstASI = mods.appendingPathComponent("lml_coop_sync.asi")
            if (try? Data(contentsOf: srcASI)) != (try? Data(contentsOf: dstASI)) {
                try? fm.removeItem(at: dstASI)
                try? fm.copyItem(at: srcASI, to: dstASI)
            }
        }
        let dir = mods.appendingPathComponent("scripts/lml_duo", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // Ensure the companion Lua script is installed so in-game character swapping is locked.
        if isInSession,
           let bundled = Bundle.main.resourceURL?.appendingPathComponent("duo", isDirectory: true) {
            for file in ["manifest.ini", "main.lua"] {
                let src = bundled.appendingPathComponent(file)
                let dst = dir.appendingPathComponent(file)
                if fm.fileExists(atPath: src.path),
                   (try? Data(contentsOf: src)) != (try? Data(contentsOf: dst)) {
                    try? fm.removeItem(at: dst)
                    try? fm.copyItem(at: src, to: dst)
                }
            }
        }
        let isFreeRoam = (mode == .freeRoam)
        let payload: [String: Any] = [
            "in_session": isInSession,
            "swap_disabled": isCharacterSwapLocked,
            "block_partner_calls": isInSession,
            "block_partner_texts": isInSession,
            "block_ambient_partner_texts": isInSession,
            "allow_other_texts": true,
            "in_forced_solo": false,
            "disable_story": isFreeRoam,
            "disable_story_missions": isFreeRoam,
            "disable_story_cutscenes": isFreeRoam,
            "disable_story_calls_texts": isFreeRoam,
            "disable_chapter_restrictions": isFreeRoam,
            "spawn_policy": isFreeRoam ? "end_of_story_last_safehouse" : (mode == .storyHostSave ? "host_save" : "story_start"),
            "role": role.rawValue,
            "phase": phase.rawValue,
            "mode": mode.rawValue,
            "save_dir": multiplayerSavesRoot.appendingPathComponent(mode.rawValue).path,
            "protagonist": selectedProtagonist.rawValue,
            "partner_protagonist": (remoteProtagonist ?? selectedProtagonist.other).rawValue,
            "player_count": playerCount,
            "max_players": Self.maxPlayers,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return }
        try? data.write(to: dir.appendingPathComponent("mp_lock.json"), options: .atomic)
    }

}
