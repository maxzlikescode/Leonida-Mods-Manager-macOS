import SwiftUI

private let gbGame = 26449  // Grand Theft Auto VI on GameBanana

private struct GBList: Decodable { let _aRecords: [GBMod] }
private struct GBMod: Decodable, Identifiable {
    struct Media: Decodable { let _aImages: [Image]? }
    struct Image: Decodable { let _sBaseUrl: String; let _sFile: String }
    let _idRow: Int
    let _sName: String
    let _sProfileUrl: String?
    let _aPreviewMedia: Media?
    var id: Int { _idRow }
    var image: URL? { _aPreviewMedia?._aImages?.first.flatMap { URL(string: "\($0._sBaseUrl)/\($0._sFile)") } }
}
private struct GBProfile: Decodable {
    struct File: Decodable {
        let _sFile: String
        let _sDownloadUrl: String
        let _sAvResult: String?
        let _bContainsExe: Bool?
    }
    let _sDescription: String?
    let _nDownloadCount: Int?
    let _aFiles: [File]?
    /// Installable, passed GameBanana's scan, no programs inside.
    var safeFile: File? {
        _aFiles?.first { file in
            ["zip", "dll", "asi"].contains((file._sFile as NSString).pathExtension.lowercased())
                && file._sAvResult == "clean" && file._bContainsExe != true
        }
    }
}

private func gbGet<T: Decodable>(_ path: String) async throws -> T {
    guard let url = URL(string: "https://gamebanana.com/apiv11/" + path) else { throw URLError(.badURL) }
    var request = URLRequest(url: url)
    request.setValue("LeonidaModLoader", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    return try JSONDecoder().decode(T.self, from: data)
}

private struct GBCard: View {
    let mod: GBMod
    @ObservedObject var store: ModStore
    @AppStorage("autoInstall") private var auto = true
    @State private var profile: GBProfile?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.secondary.opacity(0.12)
                .frame(height: 140)
                .overlay {
                    AsyncImage(url: mod.image) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(mod._sName).font(.headline).lineLimit(2)
            Text(profile?._sDescription ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(3)
            Spacer(minLength: 0)
            HStack {
                if let count = profile?._nDownloadCount {
                    Label("\(count)", systemImage: "arrow.down").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let link = mod._sProfileUrl.flatMap(URL.init(string:)) {
                    Button("Details") { NSWorkspace.shared.open(link) }
                }
                Button(busy ? "Downloading…" : "Download") { Task { await download() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || profile?.safeFile == nil)
                    .help("Needs a .zip, .dll or .asi that passed GameBanana’s scan")
            }
        }
        .padding(14)
        .frame(height: 320)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
        .task { profile = try? await gbGet("Mod/\(mod.id)/ProfilePage") }
    }

    private func download() async {
        guard let file = profile?.safeFile, let url = URL(string: file._sDownloadUrl) else { return }
        busy = true
        defer { busy = false }
        do {
            let (temp, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Leonida Mod Loader/Downloads/\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let dest = folder.appendingPathComponent((file._sFile as NSString).lastPathComponent)
            try FileManager.default.moveItem(at: temp, to: dest)
            if auto { autoInstallFiles.insert(dest) }
            store.queueInspect(url: dest, provides: [])
        } catch {
            store.statusMessage = "Download failed: \(error.localizedDescription)"
        }
    }
}

struct GameBananaView: View {
    @ObservedObject var store: ModStore
    @AppStorage("autoInstall") private var auto = true
    @State private var mods: [GBMod] = []
    @State private var sort = "Generic_MostDownloaded"
    @State private var page = 1
    @State private var query = ""
    @State private var message = "Loading…"

    private var shown: [GBMod] {
        query.isEmpty ? mods : mods.filter { $0._sName.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Picker("Sort", selection: $sort) {
                    Text("Most downloaded").tag("Generic_MostDownloaded")
                    Text("Most liked").tag("Generic_MostLiked")
                    Text("Newest").tag("Generic_Newest")
                }
                .fixedSize()
                TextField("Filter this page", text: $query).textFieldStyle(.roundedBorder)
                Toggle("Auto-install clean mods", isOn: $auto)
            }
            ScrollView {
                if shown.isEmpty { Text(message).foregroundStyle(.secondary).padding(40) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16)], spacing: 16) {
                    ForEach(shown) { GBCard(mod: $0, store: store) }
                }
            }
            HStack {
                Button("Previous") { page -= 1 }.disabled(page == 1)
                Text("Page \(page)")
                Button("Next") { page += 1 }.disabled(mods.count < 15)
            }
        }
        .padding(16)
        .task(id: "\(sort) \(page)") { await load() }
        .onChange(of: sort) { page = 1 }
    }

    private func load() async {
        mods = []
        message = "Loading…"
        do {
            let list: GBList = try await gbGet("Mod/Index?_nPage=\(page)&_nPerpage=15&_aFilters%5BGeneric_Game%5D=\(gbGame)&_sSort=\(sort)")
            mods = list._aRecords
            message = "No mods match."
        } catch {
            message = "Couldn’t load GameBanana: \(error.localizedDescription)"
        }
    }
}
