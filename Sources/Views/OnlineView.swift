// Online tab for FasterMP (sixm). The server list, release check and
// launch-join handoff are adapted and trimmed from Florida Driving Sim's
// OnlineManager.swift (GPL-3.0-or-later). Modified for Leonida Mod Loader, 2026.
// The in-game menu is FasterMP's own, drawn by sixm.dll.
import AppKit
import CryptoKit
import Network
import SwiftUI

struct OnlineServer: Decodable, Identifiable {
    var name: String
    var description: String?
    var players: [String]?
    var player_count: Int?
    var max_players: Int?
    var tags: [String]?
    var fingerprint: String
    var join: String

    var id: String { join + fingerprint }
    var count: Int { max(players?.count ?? 0, player_count ?? 0) }
    var mode: (file: String, label: String, suffix: String) {
        for m in [("free", "Free Roam", " (free roam)"), ("story", "Story", " (story mode)")]
        where name.lowercased().hasSuffix(m.2) { return m }
        return ("any", "Any", "")
    }
    var title: String { String(name.dropLast(mode.suffix.count)) }

    var hostAndPort: (host: String, port: UInt16)? {
        guard let colon = join.lastIndex(of: ":") else { return nil }
        let host = String(join[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        guard !host.isEmpty, let port = UInt16(join[join.index(after: colon)...]) else { return nil }
        return (host, port)
    }

    private var searchableTokens: Set<String> {
        var tokens = Set((tags ?? []).map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) })
        let combined = (name + " " + (description ?? "")).lowercased()
        // Split on non-alphanumeric separators so [EU], |BR|, (US) become clean tokens.
        for part in combined.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }) {
            tokens.insert(String(part))
        }
        return tokens
    }

    var detectedRegion: String {
        let t = searchableTokens
        let lower = (name + " " + (description ?? "")).lowercased()
        if !t.isDisjoint(with: ["eu", "europe", "uk", "gb", "de", "fr", "nl", "pl", "se", "fi", "no", "dk", "es", "it", "pt", "cz", "ro", "hu", "be", "at", "ch", "ie"]) || lower.contains("[eu]") { return "EU" }
        if !t.isDisjoint(with: ["na", "us", "usa", "canada", "ca", "north-america", "na-east", "na-west", "us-east", "us-west"]) || lower.contains("[us]") || lower.contains("[na]") { return "NA" }
        if !t.isDisjoint(with: ["sa", "br", "brazil", "brasil", "latam", "ar", "cl", "co", "mx", "south-america"]) || lower.contains("[br]") || lower.contains("[sa]") { return "SA" }
        if !t.isDisjoint(with: ["as", "asia", "in", "india", "jp", "japan", "kr", "cn", "sg", "sea", "ph", "id", "th", "vn", "my", "pk"]) || lower.contains("[as]") || lower.contains("[in]") { return "AS" }
        if !t.isDisjoint(with: ["oc", "oce", "au", "australia", "nz", "new-zealand"]) || lower.contains("[au]") || lower.contains("[oce]") { return "OC" }
        if !t.isDisjoint(with: ["me", "mena", "ae", "uae", "saudi", "eg", "tr", "turkey", "israel"]) || lower.contains("[me]") || lower.contains("[tr]") { return "ME" }
        if !t.isDisjoint(with: ["ru", "cis", "russia", "ua", "kz", "by"]) || lower.contains("[ru]") { return "EU/RU" }
        return "Global"
    }

    var detectedLocation: String {
        let map: [(code: String, label: String, keys: [String])] = [
            ("US", "United States", ["us", "usa", "us-east", "us-west", "miami", "ny", "la", "texas"]),
            ("UK", "United Kingdom", ["uk", "gb", "england", "london", "british"]),
            ("CA", "Canada", ["ca", "canada"]),
            ("BR", "Brazil", ["br", "brazil", "brasil", "pt-br"]),
            ("DE", "Germany", ["de", "germany", "deutsch", "german"]),
            ("FR", "France", ["fr", "france", "french", "francais"]),
            ("RU", "Russia", ["ru", "russia", "russian", "cis"]),
            ("PL", "Poland", ["pl", "poland", "polish", "polski"]),
            ("TR", "Turkey", ["tr", "turkey", "turkish", "turkiye"]),
            ("ES", "Spain", ["es", "spain", "espana"]),
            ("IT", "Italy", ["it", "italy", "italia", "italian"]),
            ("NL", "Netherlands", ["nl", "netherlands", "dutch"]),
            ("SE", "Sweden", ["se", "sweden", "svenska"]),
            ("AU", "Australia", ["au", "australia", "oce"]),
            ("IN", "India", ["in", "india", "hindi"]),
            ("JP", "Japan", ["jp", "japan", "japanese"]),
            ("MX", "Mexico", ["mx", "mexico"]),
            ("AR", "Argentina", ["ar", "argentina"]),
        ]
        let t = searchableTokens
        for entry in map where !t.isDisjoint(with: entry.keys) {
            return entry.label
        }
        return detectedRegion
    }

    var detectedLanguage: String {
        let t = searchableTokens
        let combined = name + " " + (description ?? "")
        if combined.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) || !t.isDisjoint(with: ["ru", "russian", "русский"]) {
            return "Russian"
        }
        if combined.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) || !t.isDisjoint(with: ["ar", "arabic"]) {
            return "Arabic"
        }
        if combined.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) || !t.isDisjoint(with: ["zh", "cn", "chinese"]) {
            return "Chinese"
        }
        if !t.isDisjoint(with: ["pt", "pt-br", "br", "portuguese", "portugues", "brasil", "faccoes", "policia", "servidor"]) {
            return "Portuguese"
        }
        if !t.isDisjoint(with: ["es", "spanish", "espanol", "latam", "hispano"]) {
            return "Spanish"
        }
        if !t.isDisjoint(with: ["fr", "french", "francais", "français"]) {
            return "French"
        }
        if !t.isDisjoint(with: ["de", "german", "deutsch"]) {
            return "German"
        }
        if !t.isDisjoint(with: ["tr", "turkish", "turkce", "türkçe"]) {
            return "Turkish"
        }
        if !t.isDisjoint(with: ["pl", "polish", "polski"]) {
            return "Polish"
        }
        if !t.isDisjoint(with: ["it", "italian", "italiano"]) {
            return "Italian"
        }
        if !t.isDisjoint(with: ["en", "eng", "english", "uk", "us", "usa"]) {
            return "English"
        }
        return "English"
    }
}

private enum OnlineSort: String, CaseIterable, Identifiable {
    case players = "Players"
    case ping = "Ping"
    case name = "Name"

    var id: String { rawValue }
}

private enum ServerPinger {
    /// Measures TCP connect latency in milliseconds, returning nil on timeout or failure.
    static func measure(host: String, port: UInt16, timeoutSeconds: Double = 1.4) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "leonida.ping.\(UUID().uuidString)")
            let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let start = CFAbsoluteTimeGetCurrent()
            var finished = false
            let lock = NSLock()

            func complete(_ value: Int?) {
                lock.lock()
                if finished { lock.unlock(); return }
                finished = true
                lock.unlock()
                conn.cancel()
                continuation.resume(returning: value)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let ms = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded()))
                    complete(ms)
                case .failed, .cancelled:
                    complete(nil)
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                complete(nil)
            }
        }
    }
}

private struct ServerList: Decodable { let servers: [OnlineServer] }

enum FasterMP {
    static let directory = URL(string: "https://sixm-servers.vercel.app/api/servers")!
    static let releases = URL(string: "https://github.com/traidy2222/FasterMP/releases/latest/download")!
    static let zipName = "sixm-mod-p11.zip"
    static let dataRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Leonida Mod Loader/fastermp", isDirectory: true)

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("The server did not respond correctly.") }
        return data
    }

    /// Downloads the official release and checks it against its SHA-256 list.
    static func download() async throws -> URL {
        let sums = String(decoding: try await fetch(releases.appendingPathComponent("SHA256SUMS.txt")), as: UTF8.self)
        let line = sums.split(whereSeparator: \.isNewline).first {
            $0.hasSuffix(" " + zipName) || $0.hasSuffix("*" + zipName)
        }
        guard let expected = line?.prefix(64).lowercased() else { throw Failure("The release has no checksum for \(zipName).") }
        let data = try await fetch(releases.appendingPathComponent(zipName))
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { throw Failure("The download failed its checksum and was discarded.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(zipName)
        try data.write(to: file, options: .atomic)
        return file
    }

    /// One line, "<address:port> <fingerprint> <mode>". Server data is untrusted, so it is checked.
    static func joinLine(address: String, fingerprint: String, mode: String) throws -> Data {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let print = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard address.contains(":"), !address.contains(where: \.isWhitespace) else {
            throw Failure("Enter an address like example.com:30120.")
        }
        guard print.count == 64, print.allSatisfy(\.isHexDigit) else {
            throw Failure("The fingerprint must be 64 hex characters.")
        }
        let line = Data("\(address) \(print) \(mode)\n".utf8)
        guard line.count <= 512 else { throw Failure("That address is too long.") }
        return line
    }
}

struct OnlineView: View {
    @ObservedObject var store: ModStore
    @AppStorage("sixmDataDir") private var customDataDir = ""
    @AppStorage("onlineUsername") private var onlineUsername = ""
    @State private var showUsernamePrompt = false
    @State private var draftUsername = ""
    @State private var servers: [OnlineServer] = []
    @State private var pings: [String: Int] = [:]
    @State private var pinging = false
    @State private var search = ""
    @State private var regionFilter = "All"
    @State private var languageFilter = "All"
    @State private var locationFilter = "All"
    @State private var maxPingFilter = 0 // 0 = Any
    @State private var sortMode: OnlineSort = .players
    @State private var loading = false
    @State private var installing = false
    @State private var error: String?
    @State private var pendingJoin: (server: OnlineServer?, address: String, fingerprint: String, mode: String)?
    @State private var rulesCountdown = 5
    @State private var rulesTimer: Timer?
    @State private var address = ""
    @State private var fingerprint = ""
    @State private var showDirect = false

    private var installed: Bool {
        let names = Set(store.installedMods.map { $0.fileName.lowercased() })
        return names.contains("sixm.dll") && names.contains("sixm_host.dll")
    }

    /// FasterMP's data folder: the one the loader hands it, unless the user picked another.
    private var dataDir: URL? {
        if !customDataDir.isEmpty { return URL(fileURLWithPath: customDataDir, isDirectory: true) }
        return FasterMP.dataRoot.appendingPathComponent("mods-data/sixm", isDirectory: true)
    }

    private var availableRegions: [String] {
        ["All"] + Set(servers.map(\.detectedRegion)).sorted()
    }

    private var availableLanguages: [String] {
        ["All"] + Set(servers.map(\.detectedLanguage)).sorted()
    }

    private var availableLocations: [String] {
        ["All"] + Set(servers.map(\.detectedLocation)).sorted()
    }

    private var hasActiveFilters: Bool {
        regionFilter != "All" || languageFilter != "All" || locationFilter != "All" || maxPingFilter > 0 || !search.isEmpty
    }

    private var shown: [OnlineServer] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = servers.filter { s in
            if regionFilter != "All" && s.detectedRegion != regionFilter { return false }
            if languageFilter != "All" && s.detectedLanguage != languageFilter { return false }
            if locationFilter != "All" && s.detectedLocation != locationFilter { return false }
            if maxPingFilter > 0 {
                guard let ms = pings[s.id], ms <= maxPingFilter else { return false }
            }
            if !q.isEmpty {
                let match = s.name.localizedCaseInsensitiveContains(q)
                    || (s.description ?? "").localizedCaseInsensitiveContains(q)
                    || s.detectedLocation.localizedCaseInsensitiveContains(q)
                    || s.detectedLanguage.localizedCaseInsensitiveContains(q)
                    || (s.tags ?? []).contains(where: { $0.localizedCaseInsensitiveContains(q) })
                if !match { return false }
            }
            return true
        }
        switch sortMode {
        case .players:
            return filtered.sorted { $0.count > $1.count }
        case .ping:
            return filtered.sorted { (pings[$0.id] ?? Int.max) < (pings[$1.id] ?? Int.max) }
        case .name:
            return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    private var cannotJoin: Bool { !installed || store.isLaunching || store.gameRunning }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Online").font(.title2.weight(.bold))
                Spacer()
                Button(onlineUsername.isEmpty ? "Set Username…" : "User: \(onlineUsername)") {
                    draftUsername = onlineUsername
                    showUsernamePrompt = true
                }
                .controlSize(.small)
                Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh server list")
                    .disabled(loading)
            }

            if !installed {
                HStack {
                    Text("FasterMP multiplayer is not installed or is turned off.")
                    Spacer()
                    if installing { ProgressView().controlSize(.small) }
                    Button("Install FasterMP") { Task { await install() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(installing || store.modsDir == nil || store.isLaunching || store.gameRunning)
                }
                .padding(12)
                .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: 10))
            }

            TextField("Search servers, tags, location, or language…", text: $search)
                .textFieldStyle(.roundedBorder)

            // Region / Language / Location / Ping / Sort filter bar
            HStack(spacing: 8) {
                Picker("Region", selection: $regionFilter) {
                    ForEach(availableRegions, id: \.self) { Text($0 == "All" ? "Region: All" : $0).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)

                Picker("Language", selection: $languageFilter) {
                    ForEach(availableLanguages, id: \.self) { Text($0 == "All" ? "Language: All" : $0).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)

                Picker("Location", selection: $locationFilter) {
                    ForEach(availableLocations, id: \.self) { Text($0 == "All" ? "Location: All" : $0).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)

                Picker("Ping", selection: $maxPingFilter) {
                    Text("Ping: Any").tag(0)
                    Text("< 80 ms").tag(80)
                    Text("< 150 ms").tag(150)
                    Text("< 250 ms").tag(250)
                }
                .labelsHidden()
                .controlSize(.small)

                Picker("Sort", selection: $sortMode) {
                    ForEach(OnlineSort.allCases) { Text("Sort: \($0.rawValue)").tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)

                Spacer(minLength: 0)

                if pinging {
                    ProgressView().controlSize(.mini)
                }
                if hasActiveFilters {
                    Button("Clear") {
                        search = ""
                        regionFilter = "All"
                        languageFilter = "All"
                        locationFilter = "All"
                        maxPingFilter = 0
                    }
                    .controlSize(.small)
                }
            }

            if let error {
                Text(error).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { server in
                        row(server)
                        Divider().padding(.leading, 12)
                    }
                }
            }
            .background(Theme.cardFill)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                if loading { ProgressView() }
                else if shown.isEmpty { Text("No servers found.").foregroundStyle(.secondary) }
            }

            Button("Direct Connect and Advanced…") {
                error = nil
                showDirect = true
            }

            Text("Only join servers you trust. Press F8 in game (Fn+F8 on most Mac keyboards) for the FasterMP menu.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .task {
            if onlineUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draftUsername = ""
                showUsernamePrompt = true
            }
            await refresh()
        }
        .sheet(isPresented: $showDirect) { directSheet }
        .sheet(isPresented: $showUsernamePrompt) { usernameSheet }
        .sheet(isPresented: Binding(get: { pendingJoin != nil }, set: { if !$0 { cancelPendingJoin() } })) {
            onlineRulesSheet
        }
    }

    private var onlineRulesSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "shield.checkered")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                Text("Online Rules Agreement").font(.headline)
            }
            Text("Please follow by the rules, be kind, be respectful, don't use cheats.")
                .font(.body.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Text("All of your personal mods are automatically disabled for online sessions (without moving or deleting your files).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { cancelPendingJoin() }
                    .keyboardShortcut(.cancelAction)
                Button(rulesCountdown > 0 ? "I Agree (\(rulesCountdown)s)" : "I Agree & Join") {
                    confirmPendingJoin()
                }
                .buttonStyle(.borderedProminent)
                .disabled(rulesCountdown > 0)
            }
        }
        .padding(22)
        .frame(width: 420)
        .tint(Theme.accent)
        .onAppear { startRulesCountdown() }
        .onDisappear { rulesTimer?.invalidate(); rulesTimer = nil }
    }

    private func startRulesCountdown() {
        rulesTimer?.invalidate()
        rulesCountdown = 5
        rulesTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { timer in
            Task { @MainActor in
                if rulesCountdown > 1 {
                    rulesCountdown -= 1
                } else {
                    rulesCountdown = 0
                    timer.invalidate()
                }
            }
        }
    }

    private func requestJoin(server: OnlineServer?, address: String, fingerprint: String, mode: String) {
        error = nil
        showDirect = false
        rulesCountdown = 5
        pendingJoin = (server, address, fingerprint, mode)
    }

    private func cancelPendingJoin() {
        rulesTimer?.invalidate()
        rulesTimer = nil
        pendingJoin = nil
    }

    private func confirmPendingJoin() {
        guard let target = pendingJoin else { return }
        cancelPendingJoin()
        if let server = target.server {
            FasterMPOverlay.shared.setServerContext(server: server, modsDir: store.modsDir, playerName: onlineUsername)
            FasterMPOverlay.shared.startTracking(modsDir: store.modsDir)
        }
        join(address: target.address, fingerprint: target.fingerprint, mode: target.mode)
    }

    private var usernameSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose your Online Username").font(.headline)
            Text("This name is shown on your native macOS overlay when you join a server.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Enter username", text: $draftUsername)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                if !onlineUsername.isEmpty {
                    Button("Cancel") { showUsernamePrompt = false }
                        .keyboardShortcut(.cancelAction)
                }
                Button("Save") {
                    let clean = draftUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    onlineUsername = clean
                    showUsernamePrompt = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draftUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .tint(Theme.accent)
    }

    /// A sheet, so it never changes the size of the page behind it.
    private var directSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Direct Connect").font(.headline)
            TextField("Address, such as example.com:30120", text: $address)
            TextField("Certificate fingerprint (64 characters)", text: $fingerprint)
            if let error {
                Text(error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            Divider().padding(.vertical, 4)

            Text("FasterMP data folder").font(.headline)
            Text(dataDir?.path ?? "Not set")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            HStack {
                Button("Choose Folder…", action: chooseFolder)
                if !customDataDir.isEmpty { Button("Use Default") { customDataDir = "" } }
            }

            HStack {
                Spacer()
                Button("Close") { showDirect = false }
                    .keyboardShortcut(.cancelAction)
                Button("Launch and Join") { requestJoin(server: nil, address: address, fingerprint: fingerprint, mode: "any") }
                    .buttonStyle(.borderedProminent)
                    .disabled(cannotJoin || address.isEmpty || fingerprint.isEmpty)
            }
            .padding(.top, 8)
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 440)
        .tint(Theme.accent)
    }

    private func pingBadge(_ ms: Int?) -> some View {
        let color: Color = {
            guard let ms else { return .secondary }
            if ms < 80 { return .green }
            if ms < 150 { return .yellow }
            if ms < 250 { return .orange }
            return .red
        }()
        return Text(ms.map { "\($0) ms" } ?? "—")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(color)
            .frame(width: 52, alignment: .trailing)
    }

    private func row(_ server: OnlineServer) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(server.title).fontWeight(.medium).lineLimit(1)
                    Text(server.detectedRegion)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.accent.opacity(0.16)))
                        .foregroundStyle(Theme.accent)
                    Text(server.detectedLanguage)
                        .font(.system(size: 9.5, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .foregroundStyle(.secondary)
                }
                if let text = server.description, !text.isEmpty {
                    Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if server.tags?.contains("fluxer-required") == true {
                    Text("Requires Fluxer sign-in").font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer()
            Text(server.mode.label).font(.caption).foregroundStyle(.secondary)
            pingBadge(pings[server.id])
            Text("\(server.count) / \(server.max_players ?? 0)").font(.callout.monospacedDigit())
            Button("Join") {
                requestJoin(server: server, address: server.join, fingerprint: server.fingerprint, mode: server.mode.file)
            }
                .disabled(cannotJoin || ((server.max_players ?? 0) > 0 && server.count >= (server.max_players ?? 0)))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func refresh() async {
        loading = true
        defer { loading = false }
        do {
            let list = try JSONDecoder().decode(ServerList.self, from: try await FasterMP.fetch(FasterMP.directory))
            let sorted = list.servers.filter { !$0.name.isEmpty }.sorted { $0.count > $1.count }
            servers = sorted
            error = nil
            Task { await measurePings(for: sorted) }
        } catch {
            self.error = "Could not load servers: \(error.localizedDescription)"
        }
    }

    private func measurePings(for list: [OnlineServer]) async {
        pinging = true
        defer { pinging = false }
        let targets = list.prefix(80)
        await withTaskGroup(of: (String, Int?).self) { group in
            for s in targets {
                guard let hp = s.hostAndPort else { continue }
                group.addTask {
                    let ms = await ServerPinger.measure(host: hp.host, port: hp.port)
                    return (s.id, ms)
                }
            }
            for await (id, ms) in group {
                if let ms { pings[id] = ms }
            }
        }
    }

    /// The download goes through the normal install sheet, so it is scanned like any mod.
    private func install() async {
        installing = true
        defer { installing = false }
        do {
            if try installBundled() {
                error = nil
                return
            }
            store.queueInspect(url: try await FasterMP.download(), provides: [])
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Copies the FasterMP files shipped in the app. Existing files are kept,
    /// because FasterMP updates its own client.
    private func installBundled() throws -> Bool {
        let fm = FileManager.default
        guard let shipped = Bundle.main.resourceURL?.appendingPathComponent("dependencies/fastermp", isDirectory: true),
              let mods = store.modsDir else { return false }
        let files = ["sixm.dll", "sixm_host.dll"]
        guard files.allSatisfy({ fm.fileExists(atPath: shipped.appendingPathComponent($0).path) }) else { return false }
        try fm.createDirectory(at: mods, withIntermediateDirectories: true)
        for name in files where !fm.fileExists(atPath: mods.appendingPathComponent(name).path) {
            try fm.copyItem(at: shipped.appendingPathComponent(name), to: mods.appendingPathComponent(name))
        }
        store.refresh()
        store.statusMessage = "Installed FasterMP."
        return true
    }

    private func join(address: String, fingerprint: String, mode: String) {
        guard store.launcherURL != nil, !store.gameExePath.isEmpty,
              FileManager.default.fileExists(atPath: store.gameExePath), let dir = dataDir else {
            error = "Choose your game and launch script in Settings first."
            return
        }
        do {
            let line = try FasterMP.joinLine(address: address, fingerprint: fingerprint, mode: mode)
            let beside = store.modsDir?.deletingLastPathComponent().appendingPathComponent("mods-data/sixm", isDirectory: true)
            error = nil
            showDirect = false
            ScriptFiles.parkIfMultiplayer(store)
            store.launchGameWithMods(.multiplayer(joinLine: line, dataDirs: [dir, beside].compactMap { $0 }))
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { customDataDir = url.path }
    }
}

/// Why the game is being started.
enum LaunchContext {
    case story
    /// Story Mode with every plugin set aside for this one session.
    case vanilla
    case multiplayer(joinLine: Data, dataDirs: [URL])

    var isVanilla: Bool {
        if case .vanilla = self { return true }
        return false
    }

    var isMultiplayer: Bool {
        if case .multiplayer = self { return true }
        return false
    }

    /// Clears any earlier selection, then writes this one just before the game starts.
    func prepareJoinFiles(mods: URL) throws {
        let fm = FileManager.default
        var folders = [FasterMP.dataRoot.appendingPathComponent("mods-data/sixm", isDirectory: true),
                       mods.deletingLastPathComponent().appendingPathComponent("mods-data/sixm", isDirectory: true)]
        if case .multiplayer(_, let dirs) = self { folders += dirs }
        for folder in folders {
            for name in ["launch-join.txt", "launch-join.pending"] {
                try? fm.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        guard case .multiplayer(let line, let dirs) = self else { return }
        for folder in dirs {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try line.write(to: folder.appendingPathComponent("launch-join.txt"), options: .atomic)
        }
    }

    /// FasterMP can reject a selection as expired, and a first start can take minutes,
    /// so the unread file's date is kept current. FasterMP renames it once it reads it.
    @MainActor func keepJoinFresh(while store: ModStore) {
        guard case .multiplayer(_, let dirs) = self else { return }
        Task { @MainActor in
            while store.isLaunching {
                for dir in dirs {
                    let file = dir.appendingPathComponent("launch-join.txt")
                    try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}

/// Clean mod filtering is handled directly inside WinMac (`loadorder.txt`,
/// `WINMAC_MODS_SKIP`, and `WINMAC_MODS_ONLINE_ONLY=1`), so files are no longer
/// moved into `.parked-for-online/`. `restore` only brings back leftovers from
/// older versions of the loader.
enum OnlineParking {
    private static let folderName = ".parked-for-online"

    static func park(_ mods: URL, context: LaunchContext, disabled: Set<String>) throws {
        // Restore any files parked by an earlier loader version; WinMac now skips
        // disabled/non-online mods directly in memory without moving files on disk.
        restore(mods, keeping: [])
    }

    static func folder(in mods: URL) -> URL {
        mods.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Brings back any leftover files parked by an earlier version of the loader.
    static func restore(_ mods: URL, keeping disabled: Set<String> = []) {
        let fm = FileManager.default
        let parked = mods.appendingPathComponent(folderName, isDirectory: true)
        guard let walker = fm.enumerator(atPath: parked.path) else { return }
        var files: [String] = []
        for case let path as String in walker where ["dll", "asi"].contains((path as NSString).pathExtension.lowercased()) {
            files.append(path)
        }
        for path in files where !disabled.contains((path as NSString).lastPathComponent.lowercased()) {
            let destination = mods.appendingPathComponent(path)
            if !fm.fileExists(atPath: destination.path) {
                try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.moveItem(at: parked.appendingPathComponent(path), to: destination)
            }
        }
    }
}
