import AppKit
import Foundation
import WebKit

// Universal native macOS WKWebView host for WebView2-based game mods
// (phone-kit, real-garages-vi, and any mod speaking JSON-over-stdio).
//
// Supported CLI flags:
//   --root <dir>           Local folder mapped to our custom scheme
//   --frames <dir>         Output directory for captured frames
//   --width <px>           Viewport width (default: 690)
//   --height <px>          Viewport height (default: 1206)
//   --fps <n>              Capture frame rate (default: 15, max: 60)
//   --format <png|bmp|jpg> Frame image format (default: png)
//   --url <url>            Optional initial URL to load immediately
//   --scheme-host <host>   Virtual host rewritten to local scheme (e.g. app.rgvi-phone)
//
// Supported stdin JSON commands:
//   hello | open | close | load_url | navigate | eval | resize | set_size
//   pad | key | mouse | click | scroll | reply | event | ping | exit

final class LocalModSchemeHandler: NSObject, WKURLSchemeHandler {
    let rootURL: URL

    init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(NSError(domain: "winmac-webview", code: 400))
            return
        }
        var rel = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if rel.isEmpty { rel = "index.html" }
        var fileURL = rootURL.appendingPathComponent(rel).standardizedFileURL
        if !fileURL.path.hasPrefix(rootURL.path) {
            urlSchemeTask.didFailWithError(NSError(domain: "winmac-webview", code: 403))
            return
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), isDir.boolValue {
            fileURL = fileURL.appendingPathComponent("index.html")
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            urlSchemeTask.didFailWithError(NSError(domain: "winmac-webview", code: 404))
            return
        }
        let mime = mimeType(for: fileURL.pathExtension.lowercased())
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": mime,
                "Content-Length": "\(data.count)",
                "Access-Control-Allow-Origin": "*",
                "Cache-Control": "no-store",
            ]
        )!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "ico": return "image/x-icon"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "wasm": return "application/wasm"
        case "mp3": return "audio/mpeg"
        case "ogg": return "audio/ogg"
        case "wav": return "audio/wav"
        default: return "application/octet-stream"
        }
    }
}

final class UniversalWebViewHost: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    let webRoot: URL
    let framesDir: URL
    let schemeName = "winmac-mod"
    let schemeHosts: [String]
    let frameFormat: String
    let captureInterval: TimeInterval
    let initialURL: String?
    let outLock = NSLock()

    var width: CGFloat
    var height: CGFloat
    var window: NSWindow!
    var webView: WKWebView!
    var currentApp: String?
    var seq: Int = 0
    var captureTimer: Timer?
    var capturing = false
    var appsList: [[String: Any]] = []

    init(
        webRoot: URL,
        framesDir: URL,
        width: CGFloat,
        height: CGFloat,
        fps: Double,
        frameFormat: String,
        schemeHosts: [String],
        initialURL: String?
    ) {
        self.webRoot = webRoot
        self.framesDir = framesDir
        self.width = max(64, width)
        self.height = max(64, height)
        self.captureInterval = 1.0 / min(60.0, max(1.0, fps))
        self.frameFormat = frameFormat
        self.schemeHosts = schemeHosts
        self.initialURL = initialURL
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)
        discoverApps()

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(LocalModSchemeHandler(rootURL: webRoot), forURLScheme: schemeName)
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let contentController = config.userContentController
        contentController.add(self, name: "winmacHost")

        let hostArrayJSON = (try? String(data: JSONSerialization.data(withJSONObject: schemeHosts), encoding: .utf8)) ?? "[]"

        // Universal WebView2 compatibility shim: supports window.chrome.webview,
        // window.external.invoke, and rewriting virtual HTTPS hosts to winmac-mod://.
        let shimJS = """
        (() => {
          const scheme = '\(schemeName)';
          const virtualHosts = \(hostArrayJSON);
          const rewriteURL = (u) => {
            if (typeof u !== 'string') return u;
            for (const h of virtualHosts) {
              const prefix = 'https://' + h + '/';
              if (u.startsWith(prefix)) return scheme + '://app/' + u.slice(prefix.length);
              const httpPrefix = 'http://' + h + '/';
              if (u.startsWith(httpPrefix)) return scheme + '://app/' + u.slice(httpPrefix.length);
            }
            return u;
          };

          const listeners = [];
          window.__rgviDispatch = (msg) => {
            const ev = { data: msg };
            for (const fn of listeners.slice()) {
              try { fn(ev); } catch (e) {}
            }
          };
          window.__winmacDispatch = window.__rgviDispatch;

          const send = (payload) => {
            try { window.webkit.messageHandlers.winmacHost.postMessage(payload); } catch (e) {}
          };

          window.chrome = window.chrome || {};
          window.chrome.webview = {
            postMessage(m) { send(m); },
            addEventListener(type, fn) {
              if (type === 'message' && typeof fn === 'function') listeners.push(fn);
            },
            removeEventListener(type, fn) {
              const i = listeners.indexOf(fn);
              if (i >= 0) listeners.splice(i, 1);
            },
            hostObjects: {}
          };

          window.external = window.external || {};
          if (typeof window.external.invoke !== 'function') {
            window.external.invoke = (s) => send({ t: 'invoke', data: String(s) });
          }

          // Rewrite dynamically added stylesheets/images/fetches pointing to virtual WebView2 hosts.
          const origFetch = window.fetch;
          if (typeof origFetch === 'function') {
            window.fetch = (input, init) => {
              if (typeof input === 'string') return origFetch.call(window, rewriteURL(input), init);
              if (input && typeof input.url === 'string') {
                const next = rewriteURL(input.url);
                if (next !== input.url) return origFetch.call(window, new Request(next, input), init);
              }
              return origFetch.call(window, input, init);
            };
          }

          document.addEventListener('DOMContentLoaded', () => {
            document.querySelectorAll('link[href],script[src],img[src]').forEach((el) => {
              if (el.href) { const r = rewriteURL(el.href); if (r !== el.href) el.href = r; }
              if (el.src) { const r = rewriteURL(el.src); if (r !== el.src) el.src = r; }
            });
          });
        })();
        """
        contentController.addUserScript(WKUserScript(source: shimJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))

        let sdkPath = webRoot.appendingPathComponent("sdk/phone.js")
        if let sdk = try? String(contentsOf: sdkPath, encoding: .utf8) {
            var patched = sdk
            for h in schemeHosts {
                patched = patched.replacingOccurrences(of: "https://\(h)/", with: "\(schemeName)://app/")
                patched = patched.replacingOccurrences(of: "http://\(h)/", with: "\(schemeName)://app/")
            }
            contentController.addUserScript(WKUserScript(source: patched, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }

        let rect = NSRect(x: -5000, y: -5000, width: width, height: height)
        window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black

        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        window.contentView = webView

        if let initialURL, !initialURL.isEmpty {
            load(urlString: initialURL)
            startCapture()
        }

        startStdinReader()
        fputs("[winmac-webview] WKWebView ready (\(Int(width))x\(Int(height)), fmt=\(frameFormat), root=\(webRoot.path), apps=\(appsList.count))\n", stderr)
    }

    private func discoverApps() {
        appsList.removeAll()
        let appsDir = webRoot.appendingPathComponent("apps")
        if let entries = try? FileManager.default.contentsOfDirectory(at: appsDir, includingPropertiesForKeys: nil) {
            for dir in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let manifestURL = dir.appendingPathComponent("app.json")
                guard let data = try? Data(contentsOf: manifestURL),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let id = (obj["id"] as? String) ?? dir.lastPathComponent
                let label = (obj["label"] as? String) ?? id.capitalized
                var item: [String: Any] = ["id": id, "label": label]
                if let icon = obj["icon"] as? String {
                    let iconURL = dir.appendingPathComponent(icon)
                    if FileManager.default.fileExists(atPath: iconURL.path) {
                        item["icon"] = iconURL.path
                    }
                }
                appsList.append(item)
            }
        }
        // Fallback for single-page WebView2 mods (root index.html with no apps/ directory).
        if appsList.isEmpty, FileManager.default.fileExists(atPath: webRoot.appendingPathComponent("index.html").path) {
            let name = webRoot.lastPathComponent
            appsList.append(["id": name, "label": name])
        }
    }

    private func load(urlString: String) {
        var target = urlString
        for h in schemeHosts {
            target = target.replacingOccurrences(of: "https://\(h)/", with: "\(schemeName)://app/")
            target = target.replacingOccurrences(of: "http://\(h)/", with: "\(schemeName)://app/")
        }
        if let url = URL(string: target), url.scheme != nil {
            webView.load(URLRequest(url: url))
        } else {
            let fileURL = webRoot.appendingPathComponent(target)
            webView.loadFileURL(fileURL, allowingReadAccessTo: webRoot)
        }
    }

    private func emit(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let line = String(data: data, encoding: .utf8) else { return }
        outLock.lock()
        defer { outLock.unlock() }
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private func dispatchToPage(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.__winmacDispatch && window.__winmacDispatch(\(json));", completionHandler: nil)
    }

    private func startStdinReader() {
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            while let line = readLine(strippingNewline: true) {
                guard let data = line.data(using: .utf8),
                      let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                DispatchQueue.main.async { self?.handleMessage(msg) }
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    private func handleMessage(_ msg: [String: Any]) {
        guard let t = msg["t"] as? String else { return }
        switch t {
        case "ping":
            emit(["t": "pong"])
        case "hello":
            discoverApps()
            emit(["t": "apps", "list": appsList])
        case "open":
            guard let app = msg["app"] as? String else { return }
            currentApp = app
            seq = 0
            let appIndex = webRoot.appendingPathComponent("apps/\(app)/index.html")
            if FileManager.default.fileExists(atPath: appIndex.path) {
                load(urlString: "\(schemeName)://app/apps/\(app)/index.html")
            } else {
                load(urlString: "\(schemeName)://app/index.html")
            }
            startCapture()
        case "load_url", "navigate":
            if let u = msg["url"] as? String {
                if currentApp == nil { currentApp = "web" }
                load(urlString: u)
                startCapture()
            }
        case "close":
            stopCapture()
            currentApp = nil
            webView.loadHTMLString("", baseURL: nil)
        case "eval", "js":
            if let code = msg["code"] as? String {
                webView.evaluateJavaScript(code, completionHandler: nil)
            }
        case "resize", "set_size":
            if let w = (msg["w"] as? Double) ?? (msg["width"] as? Double),
               let h = (msg["h"] as? Double) ?? (msg["height"] as? Double),
               w >= 64, h >= 64 {
                width = CGFloat(w)
                height = CGFloat(h)
                window.setContentSize(NSSize(width: width, height: height))
                webView.frame = NSRect(x: 0, y: 0, width: width, height: height)
            }
        case "scroll":
            let dx = (msg["dx"] as? Double) ?? 0
            let dy = (msg["dy"] as? Double) ?? 0
            webView.evaluateJavaScript("window.scrollBy(\(dx), \(dy));", completionHandler: nil)
        case "click", "mouse":
            if let x = msg["x"] as? Double, let y = msg["y"] as? Double {
                let js = "(() => { const el = document.elementFromPoint(\(x), \(y)); if (el) el.click(); })();"
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
        case "pad", "key", "reply", "event":
            dispatchToPage(msg)
        case "exit":
            NSApp.terminate(nil)
        default:
            dispatchToPage(msg)
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let dict = message.body as? [String: Any], let t = dict["t"] as? String {
            var out = dict
            if t == "call" || t == "emit" || t == "exit" {
                out["app"] = currentApp ?? ""
                emit(out)
            } else if t == "log", let m = dict["m"] as? String {
                fputs("[winmac-webview] \(m)\n", stderr)
            } else {
                emit(out)
            }
        } else if let str = message.body as? String {
            emit(["t": "message", "app": currentApp ?? "", "data": str])
        }
    }

    // Never block the headless WebView on JS alerts/confirms.
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        fputs("[winmac-webview] alert: \(message)\n", stderr)
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }

    private func startCapture() {
        stopCapture()
        captureTimer = Timer.scheduledTimer(withTimeInterval: captureInterval, repeats: true) { [weak self] _ in
            self?.captureFrame()
        }
    }

    private func stopCapture() {
        captureTimer?.invalidate()
        captureTimer = nil
    }

    private func captureFrame() {
        guard currentApp != nil, !capturing else { return }
        capturing = true
        let cfg = WKSnapshotConfiguration()
        cfg.rect = NSRect(x: 0, y: 0, width: width, height: height)
        cfg.snapshotWidth = NSNumber(value: Int(width))
        webView.takeSnapshot(with: cfg) { [weak self] image, _ in
            guard let self else { return }
            defer { self.capturing = false }
            guard let image, self.currentApp != nil,
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff) else { return }
            let fileType: NSBitmapImageRep.FileType
            let ext: String
            var props: [NSBitmapImageRep.PropertyKey: Any] = [:]
            switch self.frameFormat {
            case "bmp": fileType = .bmp; ext = "bmp"
            case "jpg", "jpeg": fileType = .jpeg; ext = "jpg"; props[.compressionFactor] = 0.88
            default: fileType = .png; ext = "png"
            }
            guard let encoded = rep.representation(using: fileType, properties: props) else { return }
            self.seq += 1
            let path = self.framesDir.appendingPathComponent("frame_\(self.seq % 4).\(ext)")
            do {
                try encoded.write(to: path, options: .atomic)
                self.emit(["t": "frame", "path": path.path, "seq": self.seq, "w": Int(self.width), "h": Int(self.height)])
            } catch {}
        }
    }
}

var rootPath = ""
var framesPath = ""
var width: CGFloat = 690
var height: CGFloat = 1206
var fps: Double = 15
var format = "png"
var initialURL: String? = nil
var schemeHosts: [String] = ["app.rgvi-phone", "app.phone-kit", "app.winmac-mod", "app.local"]

let args = CommandLine.arguments
var i = 1
while i < args.count {
    switch args[i] {
    case "--root": if i + 1 < args.count { rootPath = args[i + 1]; i += 1 }
    case "--frames": if i + 1 < args.count { framesPath = args[i + 1]; i += 1 }
    case "--width": if i + 1 < args.count, let v = Double(args[i + 1]) { width = CGFloat(v); i += 1 }
    case "--height": if i + 1 < args.count, let v = Double(args[i + 1]) { height = CGFloat(v); i += 1 }
    case "--fps": if i + 1 < args.count, let v = Double(args[i + 1]) { fps = v; i += 1 }
    case "--format": if i + 1 < args.count { format = args[i + 1].lowercased(); i += 1 }
    case "--url": if i + 1 < args.count { initialURL = args[i + 1]; i += 1 }
    case "--scheme-host":
        if i + 1 < args.count {
            let h = args[i + 1].lowercased()
            if !schemeHosts.contains(h) { schemeHosts.insert(h, at: 0) }
            i += 1
        }
    default: break
    }
    i += 1
}

let rootURL = rootPath.isEmpty
    ? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    : URL(fileURLWithPath: rootPath)
let framesURL = framesPath.isEmpty
    ? rootURL.appendingPathComponent("frames")
    : URL(fileURLWithPath: framesPath)

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let delegate = UniversalWebViewHost(
    webRoot: rootURL,
    framesDir: framesURL,
    width: width,
    height: height,
    fps: fps,
    frameFormat: format,
    schemeHosts: schemeHosts,
    initialURL: initialURL
)
app.delegate = delegate
app.run()
