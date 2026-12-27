import Foundation

enum WebViewEngineKind: String, Codable, Sendable {
    case webView2 = "WebView2"
    case cef = "CEF"
    case electron = "Electron"
}

/// Describes a detected mod binary that embeds a Windows browser runtime.
struct WebViewModMatch: Identifiable, Equatable, Codable, Sendable {
    let id: String
    let name: String
    let engine: WebViewEngineKind
    let binaryPath: String
    let webRootPath: String?
    let virtualHosts: [String]
    let signature: String
    let protocolHint: String
}

/// Discovers WebView2 / CEF / Electron-based mods inside the user's mods folder
/// and pairs them with Leonida's bundled universal macOS WKWebView host.
enum WebViewBridge {
    private static let signatures: [(Data, WebViewEngineKind)] = [
        (Data("CreateCoreWebView2Environment".utf8), .webView2),
        (Data("CreateWebViewEnvironmentWithOptionsInternal".utf8), .webView2),
        (Data("WebView2Loader.dll".utf8), .webView2),
        (Data("ICoreWebView2".utf8), .webView2),
        (Data("Microsoft.MSEdgeWebView".utf8), .webView2),
        (Data("webview2-com".utf8), .webView2),
        (Data("msedgewebview2".utf8), .webView2),
        (Data("wry::".utf8), .webView2),
        (Data("libcef.dll".utf8), .cef),
        (Data("cef_initialize".utf8), .cef),
        (Data("electron.asar".utf8), .electron),
    ]

    private static let supportedExtensions: Set<String> = ["exe", "dll", "asi"]
    private static let maxScanBytes = 32 * 1024 * 1024
    private static let cacheLock = NSLock()
    private static var cache: [String: (size: UInt64, mtime: Date, hit: (String, WebViewEngineKind)?)] = [:]

    /// Path to the bundled universal native macOS WKWebView host binary.
    static var bundledHostURL: URL? {
        guard let url = Bundle.main.resourceURL?
            .appendingPathComponent("rgvi-phone/rgvi-phone-host-mac"),
              FileManager.default.isExecutableFile(atPath: url.path) else {
            return nil
        }
        return url
    }

    /// Location where Leonida writes the live manifest of detected WebView mods.
    static var manifestURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LeonidaModLoader/webview-mods.json")
    }

    /// Scans `modsDir` (including `plugins/**`) for binaries embedding WebView2/CEF/Electron,
    /// discovers their web roots & virtual hostnames, and writes `webview-mods.json`.
    @discardableResult
    static func scan(modsDir: URL) -> [WebViewModMatch] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: modsDir.path) else { return [] }

        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: modsDir,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var matches: [WebViewModMatch] = []
        for case let url as URL in enumerator {
            let ext = url.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else { continue }
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  vals.isRegularFile == true,
                  let fileSize = vals.fileSize,
                  fileSize > 0, fileSize <= maxScanBytes else { continue }
            let size = UInt64(fileSize)
            let mtime = vals.contentModificationDate ?? .distantPast

            guard let (sig, kind) = detectSignature(at: url, size: size, mtime: mtime) else { continue }
            let webRoot = findWebRoot(near: url, modsDir: modsDir)
            let hosts = webRoot.map { discoverVirtualHosts(in: $0) } ?? []
            let protocolHint = detectProtocolHint(webRoot: webRoot, binary: url)
            let name = url.deletingPathExtension().lastPathComponent
            matches.append(WebViewModMatch(
                id: url.path,
                name: name,
                engine: kind,
                binaryPath: url.path,
                webRootPath: webRoot?.path,
                virtualHosts: hosts,
                signature: sig,
                protocolHint: protocolHint
            ))
        }
        let sorted = matches.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        writeManifest(sorted)
        return sorted
    }

    private static func detectSignature(at url: URL, size: UInt64, mtime: Date) -> (String, WebViewEngineKind)? {
        cacheLock.lock()
        if let entry = cache[url.path], entry.size == size, entry.mtime == mtime {
            cacheLock.unlock()
            return entry.hit
        }
        cacheLock.unlock()

        let found: (String, WebViewEngineKind)? = autoreleasepool {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            for (sig, kind) in signatures {
                if data.range(of: sig) != nil, let text = String(data: sig, encoding: .utf8) {
                    return (text, kind)
                }
            }
            return nil
        }

        cacheLock.lock()
        cache[url.path] = (size: size, mtime: mtime, hit: found)
        cacheLock.unlock()
        return found
    }

    private static func findWebRoot(near binary: URL, modsDir: URL) -> URL? {
        let fm = FileManager.default
        let dir = binary.deletingLastPathComponent()
        let base = binary.deletingPathExtension().lastPathComponent
            .lowercased()
            .replacingOccurrences(of: "-host", with: "")
            .replacingOccurrences(of: "_host", with: "")
        let scriptsDir = modsDir.appendingPathComponent("scripts")

        var candidates: [URL] = [
            dir,
            dir.appendingPathComponent("web"),
            dir.appendingPathComponent("ui"),
            dir.appendingPathComponent("dist"),
            dir.appendingPathComponent("apps"),
        ]
        if let entries = try? fm.contentsOfDirectory(at: scriptsDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for entry in entries {
                let lower = entry.lastPathComponent.lowercased()
                let stem = lower.replacingOccurrences(of: "_phone", with: "")
                if lower.contains("phone") || lower.contains("web") || lower.contains("ui")
                    || (!stem.isEmpty && base.contains(stem)) {
                    candidates.append(entry)
                }
            }
        }
        for c in candidates {
            let hasApps = fm.fileExists(atPath: c.appendingPathComponent("apps").path)
            let hasIndex = fm.fileExists(atPath: c.appendingPathComponent("index.html").path)
            let hasSDK = fm.fileExists(atPath: c.appendingPathComponent("sdk/phone.js").path)
            if hasApps || hasIndex || hasSDK {
                return c
            }
        }
        return nil
    }

    /// Extracts virtual HTTPS hosts (e.g. `app.rgvi-phone`, `app.phone-kit`) from a mod's JS/HTML files.
    private static func discoverVirtualHosts(in webRoot: URL) -> [String] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: webRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let regex = try? NSRegularExpression(pattern: #"https?://(app\.[a-zA-Z0-9._-]+)/"#)
        var hosts: Set<String> = []
        var scanned = 0
        for case let file as URL in enumerator {
            guard scanned < 24 else { break }
            let ext = file.pathExtension.lowercased()
            guard ext == "js" || ext == "html" || ext == "htm" else { continue }
            guard let vals = try? file.resourceValues(forKeys: [.fileSizeKey]),
                  (vals.fileSize ?? 0) <= 512_000,
                  let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            scanned += 1
            let ns = text as NSString
            regex?.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
                guard let m, m.numberOfRanges >= 2 else { return }
                hosts.insert(ns.substring(with: m.range(at: 1)).lowercased())
            }
        }
        return hosts.sorted()
    }

    private static func detectProtocolHint(webRoot: URL?, binary: URL) -> String {
        if let webRoot, FileManager.default.fileExists(atPath: webRoot.appendingPathComponent("sdk/phone.js").path) {
            return "phone-kit-json-stdio"
        }
        let lower = binary.lastPathComponent.lowercased()
        if lower.contains("phone-host") || lower.contains("rgvi-phone") {
            return "phone-kit-json-stdio"
        }
        return "webview2-generic"
    }

    private static func writeManifest(_ matches: [WebViewModMatch]) {
        let url = manifestURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(matches) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
