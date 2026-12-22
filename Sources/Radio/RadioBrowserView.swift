import SwiftUI
import WebKit

@MainActor
final class RadioWebModel: ObservableObject {
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var isLoading: Bool = false
    @Published var currentTitle: String = ""
    @Published var currentURL: URL?

    fileprivate var webView: WKWebView?

    func load(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        if webView?.url?.host != url.host {
            webView?.load(URLRequest(url: url))
        }
    }

    func forceLoad(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        webView?.load(URLRequest(url: url))
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { webView?.reload() }

    func openExternal() {
        if let url = currentURL ?? webView?.url {
            NSWorkspace.shared.open(url)
        }
    }
}

struct EmbeddedRadioWebView: NSViewRepresentable {
    @ObservedObject var model: RadioWebModel
    let initialURL: String

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // persist sign-in cookies across launches
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = context.coordinator
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        wv.allowsBackForwardNavigationGestures = true
        model.webView = wv

        if let url = URL(string: initialURL) {
            wv.load(URLRequest(url: url))
        }
        return wv
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        model.webView = nsView
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: RadioWebModel
        init(model: RadioWebModel) { self.model = model }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                model.isLoading = true
                model.canGoBack = webView.canGoBack
                model.canGoForward = webView.canGoForward
                model.currentURL = webView.url
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                model.isLoading = false
                model.canGoBack = webView.canGoBack
                model.canGoForward = webView.canGoForward
                model.currentURL = webView.url
                model.currentTitle = webView.title ?? ""
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                model.isLoading = false
            }
        }
    }
}

struct RadioBrowserContainer: View {
    @ObservedObject var webModel: RadioWebModel
    let serviceName: String
    let homeURL: String
    let tint: Color
    var drmNote: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { webModel.goBack() } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!webModel.canGoBack)
                .controlSize(.small)

                Button { webModel.goForward() } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!webModel.canGoForward)
                .controlSize(.small)

                Button { webModel.reload() } label: {
                    Image(systemName: webModel.isLoading ? "xmark" : "arrow.clockwise")
                }
                .controlSize(.small)

                Button { webModel.forceLoad(homeURL) } label: {
                    Image(systemName: "house")
                }
                .controlSize(.small)
                .help("Go to \(serviceName) home")

                HStack(spacing: 6) {
                    Circle().fill(tint).frame(width: 7, height: 7)
                    Text(webModel.currentTitle.isEmpty ? serviceName : webModel.currentTitle)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                    if webModel.isLoading {
                        ProgressView().controlSize(.mini)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))

                Button { webModel.openExternal() } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .controlSize(.small)
                .help("Open in default browser")
            }

            if let drmNote {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                    Text(drmNote).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }

            EmbeddedRadioWebView(model: webModel, initialURL: homeURL)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
        }
        .onAppear {
            webModel.load(homeURL)
        }
    }
}
