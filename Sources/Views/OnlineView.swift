// Online tab for FasterMP (sixm). The server list, release check and
// launch-join handoff are adapted and trimmed from Florida Driving Sim's
// OnlineManager.swift (GPL-3.0-or-later). Modified for Leonida Mod Loader, 2026.
// The in-game menu is FasterMP's own, drawn by sixm.dll.
import AppKit
import CryptoKit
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
    @State private var search = ""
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

    private var shown: [OnlineServer] {
        search.isEmpty ? servers : servers.filter {
            $0.name.localizedCaseInsensitiveContains(search) || ($0.description ?? "").localizedCaseInsensitiveContains(search)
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

            TextField("Search servers", text: $search).textFieldStyle(.roundedBorder)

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

    private func row(_ server: OnlineServer) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(server.title).fontWeight(.medium).lineLimit(1)
                if let text = server.description, !text.isEmpty {
                    Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if server.tags?.contains("fluxer-required") == true {
                    Text("Requires Fluxer sign-in").font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer()
            Text(server.mode.label).font(.caption).foregroundStyle(.secondary)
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
            servers = list.servers.filter { !$0.name.isEmpty }.sorted { $0.count > $1.count }
            error = nil
        } catch {
            self.error = "Could not load servers: \(error.localizedDescription)"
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
