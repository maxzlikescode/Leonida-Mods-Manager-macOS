import SwiftUI
import WebKit

/// Downloads that may install without the review sheet.
@MainActor var autoInstallFiles: Set<URL> = []

/// libertycity.net in a tab. The user browses and clicks Download; nothing is scraped.
@MainActor
final class ModSite: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    static let shared = ModSite()
    static let home = URL(string: "https://libertycity.net/files/gta-6/mods/")!
    let web = WKWebView()
    weak var store: ModStore?
    private var saved: [ObjectIdentifier: (file: URL, trusted: Bool)] = [:]

    override init() {
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.load(URLRequest(url: Self.home))
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let header = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        decisionHandler(!response.canShowMIMEType || header.lowercased().hasPrefix("attachment") ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        web.load(action.request)
        return nil
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Leonida Mod Loader/Downloads/\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(suggestedFilename)
        let host = response.url?.host() ?? ""
        saved[ObjectIdentifier(download)] = (file, host == "libertycity.net" || host.hasSuffix(".libertycity.net"))
        store?.statusMessage = "Downloading \(suggestedFilename)…"
        completionHandler(file)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = saved.removeValue(forKey: ObjectIdentifier(download)), let store else { return }
        guard ["zip", "dll", "asi"].contains(item.file.pathExtension.lowercased()) else {
            store.statusMessage = "This file type can’t be installed automatically."
            NSWorkspace.shared.activateFileViewerSelecting([item.file])
            return
        }
        if item.trusted && UserDefaults.standard.object(forKey: "autoInstallLibertyCity") as? Bool ?? false {
            autoInstallFiles.insert(item.file)
        }
        store.queueInspect(url: item.file, provides: [])
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        saved[ObjectIdentifier(download)] = nil
        store?.statusMessage = "Download failed: \(error.localizedDescription)"
    }
}

private struct WebHost: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { ModSite.shared.web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct BrowseView: View {
    @ObservedObject var store: ModStore
    @AppStorage("modProvider") private var provider = "gamebanana"

    var body: some View {
        VStack(spacing: 0) {
            Picker("Source", selection: $provider) {
                Text("GameBanana").tag("gamebanana")
                Text("LibertyCity").tag("libertycity")
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .padding(.top, 12)
            if provider == "gamebanana" {
                GameBananaView(store: store)
            } else {
                LibertyCityView(store: store)
            }
        }
        .onAppear { ModSite.shared.store = store }
    }
}

private struct LibertyCityView: View {
    @ObservedObject var store: ModStore
    @AppStorage("autoInstallLibertyCity") private var auto = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button("Back") { ModSite.shared.web.goBack() }
                Button("Reload") { ModSite.shared.web.reload() }
                Button("GTA 6 Mods") { ModSite.shared.web.load(URLRequest(url: ModSite.home)) }
                Spacer()
                Toggle("Auto-install (not a malware scan)", isOn: $auto)
            }
            .padding(12)
            WebHost()
        }
    }
}
