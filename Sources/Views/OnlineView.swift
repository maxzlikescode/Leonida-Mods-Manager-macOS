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

private final class LockedFlag: @unchecked Sendable {
    var value = false
}

private enum ServerPinger {
    /// Measures TCP connect latency in milliseconds, returning nil on timeout or failure.
    static func measure(host: String, port: UInt16, timeoutSeconds: Double = 1.4) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "leonida.ping.\(UUID().uuidString)")
            let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let start = CFAbsoluteTimeGetCurrent()
            let lock = NSLock()
            let finished = LockedFlag()

            let complete: @Sendable (Int?) -> Void = { value in
                lock.lock()
                if finished.value { lock.unlock(); return }
                finished.value = true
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
    @AppStorage("onlineRulesAccepted") private var onlineRulesAccepted = false
    @State private var showUsernamePrompt = false
    @State private var showRulesSheet = false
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

    private var cannotJoin: Bool { !installed || !onlineRulesAccepted || store.isLaunching || store.gameRunning }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Online",
                subtitle: servers.isEmpty ? "Browse and join FasterMP servers." : "\(shown.count) of \(servers.count) servers shown"
            ) {
                HStack(spacing: 8) {
                    Button("Server Rules") { showRulesSheet = true }
                        .controlSize(.small)
                    Button(onlineUsername.isEmpty ? "Set Username…" : "User: \(onlineUsername)") {
                        draftUsername = onlineUsername
                        showUsernamePrompt = true
                    }
                    .controlSize(.small)
                    Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh server list")
                        .controlSize(.small)
                        .disabled(loading)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                if !onlineRulesAccepted {
                    InlineNotice("You must accept the Online Server Rules before joining any server.", tone: .warning, icon: "shield.checkered") {
                        Button("Review Rules") { showRulesSheet = true }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }

                if !installed {
                    InlineNotice("FasterMP multiplayer is not installed or is turned off.", tone: .info, icon: "network") {
                        HStack(spacing: 8) {
                            if installing { ProgressView().controlSize(.small) }
                            Button("Install FasterMP") { Task { await install() } }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(installing || store.modsDir == nil || store.isLaunching || store.gameRunning)
                        }
                    }
                }

                // Two-pane browser: Server Table (left) + Filter Rail (right)
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 0) {
                        // Table column header
                        HStack(spacing: 10) {
                            Text("SERVER")
                            Spacer()
                            Text("MODE")
                                .frame(width: 72, alignment: .trailing)
                            Text("PING")
                                .frame(width: 64, alignment: .trailing)
                            Text("PLAYERS")
                                .frame(width: 82, alignment: .trailing)
                            Text("")
                                .frame(width: 52)
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        Divider().opacity(0.6)

                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(shown.enumerated()), id: \.element.id) { idx, server in
                                    if idx > 0 {
                                        Divider().opacity(0.55).padding(.leading, 14)
                                    }
                                    row(server)
                                        .modifier(SubtleHoverRow())
                                }
                            }
                        }
                        .overlay {
                            if loading {
                                ProgressView("Loading servers…")
                                    .controlSize(.small)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if shown.isEmpty {
                                EmptyStatePanel(
                                    icon: "globe",
                                    title: servers.isEmpty ? "No servers available" : "No servers match your filters",
                                    message: servers.isEmpty
                                        ? "Refresh the list or use Direct Connect in the sidebar."
                                        : "Clear one or more filters on the right to see more servers."
                                )
                            }
                        }
                    }
                    .background(Theme.cardFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))

                    // Right Filter Rail
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("FILTERS")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                            Spacer()
                            if hasActiveFilters {
                                Button("Reset") {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        search = ""
                                        regionFilter = "All"
                                        languageFilter = "All"
                                        locationFilter = "All"
                                        maxPingFilter = 0
                                    }
                                }
                                .buttonStyle(.link)
                                .controlSize(.small)
                                .font(.caption2)
                            }
                        }

                        TextField("Search name or tag…", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)

                        filterPicker("Region", selection: $regionFilter, items: availableRegions)
                        filterPicker("Language", selection: $languageFilter, items: availableLanguages)
                        filterPicker("Location", selection: $locationFilter, items: availableLocations)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Max Ping").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            Picker("", selection: $maxPingFilter) {
                                Text("Any").tag(0)
                                Text("< 80 ms").tag(80)
                                Text("< 150 ms").tag(150)
                                Text("< 250 ms").tag(250)
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Sort By").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            Picker("", selection: $sortMode) {
                                ForEach(OnlineSort.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)
                        }

                        Divider().opacity(0.6)

                        // Live summary
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("Players shown")
                                    .font(.caption2).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(shown.reduce(0) { $0 + $1.count })")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                            }
                            HStack {
                                Text("Pinged")
                                    .font(.caption2).foregroundStyle(.secondary)
                                Spacer()
                                HStack(spacing: 4) {
                                    if pinging { ProgressView().controlSize(.mini) }
                                    Text("\(pings.count)/\(servers.count)")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                }
                            }
                        }

                        Spacer(minLength: 0)

                        Button {
                            error = nil
                            showDirect = true
                        } label: {
                            Label("Direct Connect…", systemImage: "link")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)

                        Text("Fn+F8 opens FasterMP in game.")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .frame(width: 214)
                    .background(Theme.cardFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                }
                .frame(maxHeight: .infinity)
            }
            .padding(24)
        }
        .task {
            if !onlineRulesAccepted {
                showRulesSheet = true
            } else if onlineUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draftUsername = ""
                showUsernamePrompt = true
            }
            await refresh()
        }
        .sheet(isPresented: $showDirect) { directSheet }
        .sheet(isPresented: $showUsernamePrompt) { usernameSheet }
        .sheet(isPresented: $showRulesSheet) {
            onlineRulesSheet
        }
    }

    private var onlineRulesSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "shield.checkered")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                Text("Online Server Rules")
                    .font(.title3.weight(.bold))
            }
            Text("All users must comply with the following rules before joining an online server. These requirements are mandatory and apply to every player.")
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                ruleBullet("You must follow the server rules at all times.")
                ruleBullet("Cheating, exploiting, or manipulating gameplay for an unfair advantage is prohibited.")
                ruleBullet("You must disable all incompatible modifications before joining an online server.")
                ruleBullet("Attempts to bypass online restrictions may result in access being denied.")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 0.75))

            Text("Incompatible Story Mode modifications are automatically isolated before entering Online Mode and restored after the online session exits.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
            HStack {
                Spacer()
                if !onlineRulesAccepted {
                    Button("Decline") { showRulesSheet = false }
                        .keyboardShortcut(.cancelAction)
                    Button("I Accept") {
                        onlineRulesAccepted = true
                        showRulesSheet = false
                        if onlineUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            draftUsername = ""
                            showUsernamePrompt = true
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Close") { showRulesSheet = false }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 460)
        .tint(Theme.accent)
    }

    private func ruleBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.shield")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .padding(.top, 2)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func requestJoin(server: OnlineServer?, address: String, fingerprint: String, mode: String) {
        guard onlineRulesAccepted else {
            showRulesSheet = true
            return
        }
        error = nil
        showDirect = false
        if let server {
            FasterMPOverlay.shared.setServerContext(server: server, modsDir: store.modsDir, playerName: onlineUsername)
            FasterMPOverlay.shared.startTracking(modsDir: store.modsDir)
        }
        join(address: address, fingerprint: fingerprint, mode: mode)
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

    private func filterPicker(_ label: String, selection: Binding<String>, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Picker("", selection: selection) {
                ForEach(items, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: .infinity)
        }
    }

    private func pingBadge(_ ms: Int?) -> some View {
        let color: Color = {
            guard let ms else { return .secondary }
            if ms < 80 { return .green }
            if ms < 150 { return .yellow }
            if ms < 250 { return .orange }
            return .red
        }()
        return HStack(spacing: 4) {
            Circle().fill(color.opacity(ms == nil ? 0.35 : 1)).frame(width: 6, height: 6)
            Text(ms.map { "\($0) ms" } ?? "—")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(ms == nil ? Color.secondary.opacity(0.6) : color)
        }
        .frame(width: 64, alignment: .trailing)
    }

    private func playerBar(_ count: Int, max maxPlayers: Int) -> some View {
        let ratio = maxPlayers > 0 ? min(1.0, Double(count) / Double(maxPlayers)) : 0
        return VStack(alignment: .trailing, spacing: 3) {
            Text("\(count) / \(maxPlayers)")
                .font(.caption.weight(.medium).monospacedDigit())
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(ratio >= 0.95 ? Color.orange : Theme.accent)
                        .frame(width: geo.size.width * ratio)
                }
            }
            .frame(height: 3.5)
        }
        .frame(width: 82)
    }

    private func row(_ server: OnlineServer) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(server.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(server.detectedRegion)
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.accent.opacity(0.14)))
                        .foregroundStyle(Theme.accent)
                    Text(server.detectedLanguage)
                        .font(.system(size: 9, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .foregroundStyle(.secondary)
                }
                if let text = server.description, !text.isEmpty {
                    Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if server.tags?.contains("fluxer-required") == true {
                    Text("Requires Fluxer sign-in").font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 4)
            Text(server.mode.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
            pingBadge(pings[server.id])
            playerBar(server.count, max: server.max_players ?? 0)
            Button("Join") {
                requestJoin(server: server, address: server.join, fingerprint: server.fingerprint, mode: server.mode.file)
            }
            .controlSize(.small)
            .frame(width: 52)
            .disabled(cannotJoin || ((server.max_players ?? 0) > 0 && server.count >= (server.max_players ?? 0)))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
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

/// Isolates incompatible Story Mode modifications during Online Mode by moving
/// them into `mods/.parked-for-online/` with a JSON manifest so every file is
/// preserved across crashes and restored exactly when returning to Story Mode.
enum OnlineParking {
    private static let folderName = ".parked-for-online"
    private static let manifestName = "manifest.json"
    private static let onlineAllowedDLLs: Set<String> = ["sixm.dll", "sixm_host.dll"]

    struct ParkedEntry: Codable {
        let originalRelativePath: String
        let parkedRelativePath: String
        let isDirectory: Bool
    }

    struct Manifest: Codable {
        let version: Int
        let createdAt: TimeInterval
        var entries: [ParkedEntry]
    }

    static func folder(in mods: URL) -> URL {
        mods.appendingPathComponent(folderName, isDirectory: true)
    }

    static func manifestURL(in mods: URL) -> URL {
        folder(in: mods).appendingPathComponent(manifestName)
    }

    /// True if an `.dll` or `.asi` file is compatible with Online Mode.
    static func isOnlineAllowedPlugin(_ fileName: String) -> Bool {
        let lower = fileName.lowercased()
        return onlineAllowedDLLs.contains(lower) || lower.hasSuffix(".disabled")
    }

    /// Isolates all incompatible mods, plugins, active scripts, and `override/`
    /// before launching Online Mode. Rolls back completely if any move fails.
    static func park(_ mods: URL, context: LaunchContext, disabled: Set<String>) throws {
        guard context.isMultiplayer || context.isVanilla else {
            restore(mods, keeping: disabled)
            return
        }
        let fm = FileManager.default
        let parkedRoot = folder(in: mods)
        try fm.createDirectory(at: parkedRoot, withIntermediateDirectories: true)

        var manifest = loadManifest(in: mods) ?? Manifest(
            version: 1,
            createdAt: Date().timeIntervalSince1970,
            entries: []
        )
        var newlyMoved: [(from: URL, to: URL, entry: ParkedEntry)] = []

        func moveItem(relPath: String, isDir: Bool) throws {
            let src = mods.appendingPathComponent(relPath)
            guard fm.fileExists(atPath: src.path) else { return }
            let dst = parkedRoot.appendingPathComponent(relPath)
            if fm.fileExists(atPath: dst.path) {
                throw FasterMP.Failure("Cannot isolate \(relPath): backup copy already exists in .parked-for-online/.")
            }
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: src, to: dst)
            let entry = ParkedEntry(originalRelativePath: relPath, parkedRelativePath: relPath, isDirectory: isDir)
            newlyMoved.append((src, dst, entry))
            manifest.entries.append(entry)
        }

        do {
            // 1. Top-level mods/ plugins (.dll / .asi), keeping only SixM files for Online Mode.
            let topEntries = (try? fm.contentsOfDirectory(at: mods, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
            for url in topEntries {
                let name = url.lastPathComponent
                let ext = url.pathExtension.lowercased()
                guard ext == "dll" || ext == "asi" else { continue }
                if context.isMultiplayer && isOnlineAllowedPlugin(name) { continue }
                try moveItem(relPath: name, isDir: false)
            }

            // 2. mods/plugins/ (.dll / .asi) — all VISE/gameplay plugins isolated.
            let pluginsDir = mods.appendingPathComponent("plugins", isDirectory: true)
            if let pluginEntries = try? fm.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                for url in pluginEntries {
                    let ext = url.pathExtension.lowercased()
                    guard ext == "dll" || ext == "asi" else { continue }
                    try moveItem(relPath: "plugins/\(url.lastPathComponent)", isDir: false)
                }
            }

            // 3. Active Lua/Luau scripts in mods/scripts/.
            let scriptsDir = mods.appendingPathComponent("scripts", isDirectory: true)
            if let scriptEntries = try? fm.contentsOfDirectory(at: scriptsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                for url in scriptEntries {
                    let ext = url.pathExtension.lowercased()
                    guard ext == "lua" || ext == "luau" else { continue }
                    try moveItem(relPath: "scripts/\(url.lastPathComponent)", isDir: false)
                }
            }

            // 4. Active mods/override/ files (asset/handling/gameplay overrides).
            let overrideDir = mods.appendingPathComponent("override", isDirectory: true)
            if let overrideEntries = try? fm.contentsOfDirectory(at: overrideDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
               !overrideEntries.isEmpty {
                for url in overrideEntries {
                    var isDir: ObjCBool = false
                    fm.fileExists(atPath: url.path, isDirectory: &isDir)
                    try moveItem(relPath: "override/\(url.lastPathComponent)", isDir: isDir.boolValue)
                }
            }

            // Persist manifest atomically so crashes can always recover every file.
            if !manifest.entries.isEmpty {
                try saveManifest(manifest, in: mods)
            }

            // Post-isolation verification: guarantee no incompatible plugin remains loadable.
            let remaining = ((try? fm.contentsOfDirectory(at: mods, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .filter { url in
                    let ext = url.pathExtension.lowercased()
                    guard ext == "dll" || ext == "asi" else { return false }
                    return context.isVanilla || !isOnlineAllowedPlugin(url.lastPathComponent)
                }
            if !remaining.isEmpty {
                throw FasterMP.Failure("Clean launch check failed; incompatible file(s) remained active: \(remaining.map(\.lastPathComponent).joined(separator: ", "))")
            }
        } catch {
            // Roll back everything moved in this call so user files stay intact.
            for item in newlyMoved.reversed() {
                try? fm.moveItem(at: item.to, to: item.from)
            }
            if let existing = loadManifest(in: mods), existing.entries.isEmpty {
                try? fm.removeItem(at: parkedRoot)
            }
            throw error
        }
    }

    /// Restores parked mods back to their exact original paths.
    /// Never overwrites an existing file at the destination.
    @discardableResult
    static func restore(_ mods: URL, keeping disabled: Set<String> = []) -> Int {
        let fm = FileManager.default
        let parkedRoot = folder(in: mods)
        guard fm.fileExists(atPath: parkedRoot.path) else { return 0 }

        var restoredCount = 0
        var remaining: [ParkedEntry] = []

        if let manifest = loadManifest(in: mods) {
            for entry in manifest.entries {
                let src = parkedRoot.appendingPathComponent(entry.parkedRelativePath)
                let dst = mods.appendingPathComponent(entry.originalRelativePath)
                let nameLower = dst.lastPathComponent.lowercased()
                let isDisabled = disabled.contains(entry.originalRelativePath.lowercased()) || disabled.contains(nameLower)
                if isDisabled {
                    remaining.append(entry)
                    continue
                }
                guard fm.fileExists(atPath: src.path) else { continue }
                if fm.fileExists(atPath: dst.path) {
                    // Preserve both copies instead of overwriting user data.
                    remaining.append(entry)
                    continue
                }
                do {
                    try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(at: src, to: dst)
                    restoredCount += 1
                } catch {
                    remaining.append(entry)
                }
            }
            if remaining.isEmpty {
                try? fm.removeItem(at: manifestURL(in: mods))
            } else {
                var updated = manifest
                updated.entries = remaining
                try? saveManifest(updated, in: mods)
            }
        }

        // Also recover any legacy parked .dll/.asi files without a manifest.
        if let walker = fm.enumerator(atPath: parkedRoot.path) {
            var legacy: [String] = []
            for case let path as String in walker {
                if path == manifestName { continue }
                let ext = (path as NSString).pathExtension.lowercased()
                if ext == "dll" || ext == "asi" { legacy.append(path) }
            }
            for path in legacy {
                let nameLower = (path as NSString).lastPathComponent.lowercased()
                if disabled.contains(path.lowercased()) || disabled.contains(nameLower) { continue }
                let src = parkedRoot.appendingPathComponent(path)
                let dst = mods.appendingPathComponent(path)
                if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                    try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if (try? fm.moveItem(at: src, to: dst)) != nil { restoredCount += 1 }
                }
            }
        }

        // Remove empty .parked-for-online directory once everything is cleanly restored.
        if remaining.isEmpty,
           let contents = try? fm.contentsOfDirectory(atPath: parkedRoot.path),
           contents.isEmpty {
            try? fm.removeItem(at: parkedRoot)
        }
        return restoredCount
    }

    private static func loadManifest(in mods: URL) -> Manifest? {
        guard let data = try? Data(contentsOf: manifestURL(in: mods)) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    private static func saveManifest(_ manifest: Manifest, in mods: URL) throws {
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: manifestURL(in: mods), options: .atomic)
    }
}
