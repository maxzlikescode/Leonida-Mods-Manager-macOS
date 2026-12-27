import CryptoKit
import SwiftUI

struct AppRelease {
    let version: [Int]
    let name: String
    let notes: String
    let url: URL
    let digest: String?
}

private struct UpdateError: LocalizedError { let errorDescription: String?; init(_ t: String) { errorDescription = t } }

private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Leonida Mod Loader/Update")
/// Kept outside the folder above, so it survives a failed or cancelled update.
private let buildLog = support.deletingLastPathComponent().appendingPathComponent("update-build.log")

/// The dotted number in a tag or version string: "v1.3.0-anim2" gives [1, 3, 0].
private func versionNumber(_ text: String) -> [Int]? {
    guard let range = text.range(of: #"\d+(\.\d+)+"#, options: .regularExpression) else { return nil }
    return text[range].split(separator: ".").map { Int($0) ?? 0 }
}

private func isNewer(_ a: [Int], than b: [Int]) -> Bool {
    let length = max(a.count, b.count)
    let left = a + Array(repeating: 0, count: length - a.count)
    let right = b + Array(repeating: 0, count: length - b.count)
    return right.lexicographicallyPrecedes(left)
}

/// Stops a tool and everything it started, such as the compilers a build runs.
private func killTree(_ process: Process) {
    let top = process.processIdentifier
    guard top > 0, process.isRunning else { return }
    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-A", "-o", "pid=,ppid="]
    let out = Pipe()
    ps.standardOutput = out
    var pairs: [(pid: Int32, parent: Int32)] = []
    if (try? ps.run()) != nil {
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        ps.waitUntilExit()
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ").compactMap { Int32($0) }
            if fields.count == 2 { pairs.append((fields[0], fields[1])) }
        }
    }
    // List them all before killing, because orphans lose their parent.
    var all = [top]
    var index = 0
    while index < all.count {
        all += pairs.filter { $0.parent == all[index] }.map(\.pid)
        index += 1
    }
    for pid in all { kill(pid, SIGTERM) }
}

private func logTail(_ url: URL) -> String {
    guard let data = try? Data(contentsOf: url) else { return "" }
    return String(decoding: data, as: UTF8.self)
        .split(separator: "\n").suffix(30).joined(separator: "\n")
        .replacingOccurrences(of: NSHomeDirectory(), with: "~")
}

private func runTool(_ tool: String, _ arguments: [String], log url: URL) async throws -> Int32 {
    let log = try FileHandle(forWritingTo: url)
    defer { try? log.close() }
    _ = try log.seekToEnd()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = log
    process.standardError = log
    let timeout = DispatchWorkItem {
        try? log.write(contentsOf: Data("\nStopped: it took longer than 15 minutes.\n".utf8))
        killTree(process)
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 900, execute: timeout)
    defer { timeout.cancel() }
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { done in
            process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { done.resume(throwing: error); return }
            if Task.isCancelled { killTree(process) }
        }
    } onCancel: {
        killTree(process)
    }
}

private final class DownloadBox: @unchecked Sendable { var task: URLSessionDownloadTask? }

extension ModStore {
    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    /// A release is offered only when its version number is higher than this copy's.
    func checkForUpdates() {
        finishPreviousUpdate()
        updateStatus = "Checking for updates…"
        let api = URL(string: "https://api.github.com/repos/maxzlikescode/Leonida-Mods-Manager-macOS/releases/latest")!
        var request = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LeonidaModLoader", forHTTPHeaderField: "User-Agent")
        Task {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw UpdateError(code == 404 ? "No releases found." : "GitHub returned HTTP \(code).")
                }
                let labels = [json["tag_name"], json["name"]].compactMap { $0 as? String }
                guard let version = labels.lazy.compactMap({ versionNumber($0) }).first else {
                    throw UpdateError("The latest release has no version number, so it wasn’t offered.")
                }
                guard isNewer(version, than: versionNumber(appVersion) ?? []) else {
                    release = nil
                    updateVersion = nil
                    updateStatus = "You’re up to date."
                    return
                }
                // An attached macOS zip first; with no attachments, the release's own source zip.
                let assets = json["assets"] as? [[String: Any]] ?? []
                let zips = assets.filter {
                    let n = ($0["name"] as? String ?? "").lowercased()
                    return n.hasSuffix(".zip") && !n.contains("windows") && !n.contains("linux")
                }
                let asset = zips.first { ($0["name"] as? String ?? "").lowercased().contains("mac") } ?? zips.first
                let link = assets.isEmpty ? json["zipball_url"] as? String : asset?["browser_download_url"] as? String
                guard let link, let url = URL(string: link) else {
                    throw UpdateError("The latest release has no macOS .zip to install.")
                }
                let title = [json["name"], json["tag_name"]].compactMap { $0 as? String }.first { !$0.isEmpty }
                release = AppRelease(version: version, name: title ?? "New release", notes: json["body"] as? String ?? "",
                                     url: url, digest: asset?["digest"] as? String)
                updateVersion = release?.name
                updateStatus = "\(release?.name ?? "A new release") is available."
                // Let the card appear hidden first, so its entrance animates.
                try? await Task.sleep(for: .milliseconds(400))
                showUpdatePopup = true
            } catch {
                updateStatus = "Update check failed: \(error.localizedDescription)"
            }
        }
    }

    /// Opens the popup. Also used by the Settings button.
    func downloadUpdate() { showUpdatePopup = true }

    /// The swap script leaves "ok" or "failed" behind. It removes "ok" itself once the new app has stayed open.
    private func finishPreviousUpdate() {
        let fm = FileManager.default
        let ok = support.appendingPathComponent("ok")
        if fm.fileExists(atPath: support.appendingPathComponent("failed").path) {
            statusMessage = "The update failed, so the previous version was restored."
            try? fm.removeItem(at: support)
        } else if let made = (try? fm.attributesOfItem(atPath: ok.path))?[.modificationDate] as? Date {
            statusMessage = "Update installed."
            // Left over only if the script was interrupted.
            if Date().timeIntervalSince(made) > 120 { try? fm.removeItem(at: support) }
        }
    }

    func cancelUpdate() {
        guard let updateTask, let stage = updateStage, !stage.hasPrefix("Replacing") else { return }
        updateStage = "Cancelling"
        updateProgress = nil
        updateTask.cancel()
    }

    func installUpdate() {
        guard let release, updateStage == nil else { return }
        updateError = nil
        updateLog = nil
        updateStage = "Starting update"
        updateTask = Task {
            do {
                let fm = FileManager.default
                let app = Bundle.main.bundleURL
                guard !gameRunning, !isLaunching else { throw UpdateError("Close the game first.") }
                guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
                      fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
                    throw UpdateError("The loader’s folder can’t be changed. Move the app somewhere you own and reopen it.")
                }
                try? fm.removeItem(at: support)
                try fm.createDirectory(at: support, withIntermediateDirectories: true)
                fm.createFile(atPath: buildLog.path, contents: nil)

                try Task.checkCancellation()
                updateStage = "Downloading update"
                let zip = support.appendingPathComponent("release.zip")
                try await fetchRelease(release.url, to: zip)

                try Task.checkCancellation()
                updateStage = "Verifying downloaded files"
                updateProgress = nil
                guard let digest = release.digest, digest.hasPrefix("sha256:") else {
                    throw UpdateError("This release has no published checksum, so it wasn’t installed.")
                }
                let sum = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
                guard "sha256:" + sum == digest else { throw UpdateError("The download’s checksum doesn’t match.") }
                let out = support.appendingPathComponent("unpacked")
                try await run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path], "The downloaded zip is damaged.")

                updateStage = "Preparing installation"
                let files = fm.enumerator(at: out, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
                var new = files.first { $0.lastPathComponent == app.lastPathComponent || $0.lastPathComponent == "Leonida Mod Loader.app" }
                // Source releases are built here. The checksum above has already passed.
                if new == nil, let script = files.first(where: { $0.lastPathComponent == "Build Mod Loader.command" }) {
                    updateStage = "Preparing installation (building, this can take a few minutes)"
                    try await run("/bin/bash", [script.path], "The new version failed to build. Are Apple’s command line tools installed?")
                    new = script.deletingLastPathComponent().appendingPathComponent("Leonida Mod Loader.app")
                }
                guard let new, let bundle = Bundle(url: new), bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
                      let exe = bundle.executableURL, fm.isExecutableFile(atPath: exe.path) else {
                    throw UpdateError("This release doesn’t contain a usable copy of the loader.")
                }
                // Don't swap in a build that lacks features this copy has.
                for feature in ["save-files", "vise-runtime", "vise-lib"]
                where !fm.fileExists(atPath: new.appendingPathComponent("Contents/Resources/\(feature)").path) {
                    throw UpdateError("That release is missing Save Files or Scripts support, so nothing was replaced.")
                }
                // The tag can be newer than the files in it, so check the app itself.
                let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
                guard let text = info?["CFBundleShortVersionString"] as? String, let version = versionNumber(text),
                      isNewer(version, than: versionNumber(appVersion) ?? []) else {
                    throw UpdateError("The download isn’t newer than version \(appVersion), so nothing was replaced.")
                }
                try await run("/usr/bin/codesign", ["--verify", "--deep", new.path], "The new app failed its signature check.")
                guard !gameRunning, !isLaunching else { throw UpdateError("Close the game first.") }

                try Task.checkCancellation()
                updateStage = "Replacing existing files (the loader will restart)"
                try handOff(new: new, app: app)
                try await Task.sleep(for: .seconds(1))
                NSApp.terminate(nil)
            } catch {
                updateStage = nil
                updateProgress = nil
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: support)
                } else {
                    updateError = error.localizedDescription
                }
            }
        }
    }

    private func fetchRelease(_ url: URL, to dest: URL) async throws {
        var watch: NSKeyValueObservation?
        defer { watch?.invalidate() }
        let box = DownloadBox()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                // Gives up if nothing arrives for a minute.
                let request = URLRequest(url: url, timeoutInterval: 60)
                let task = URLSession.shared.downloadTask(with: request) { temp, response, error in
                    do {
                        if let error { throw error }
                        guard let temp, (response as? HTTPURLResponse)?.statusCode == 200 else {
                            throw UpdateError("The download failed.")
                        }
                        try FileManager.default.moveItem(at: temp, to: dest)
                        done.resume()
                    } catch { done.resume(throwing: error) }
                }
                watch = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                    let value = progress.totalUnitCount > 0 ? progress.fractionCompleted : nil
                    Task { @MainActor in
                        if self?.updateStage == "Downloading update" { self?.updateProgress = value }
                    }
                }
                box.task = task
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: {
            box.task?.cancel()
        }
    }

    /// Output goes to the build log, and cancelling stops the tool.
    private func run(_ tool: String, _ arguments: [String], _ failure: String) async throws {
        let status = try await runTool(tool, arguments, log: buildLog)
        try Task.checkCancellation()
        guard status == 0 else {
            updateLog = buildLog
            throw UpdateError(failure + "\n\n" + logTail(buildLog))
        }
    }

    /// Swaps the app once this process has quit, and puts the old one back if the new one won't stay open.
    private func handOff(new: URL, app: URL) throws {
        let script = """
        pid="$1"; new="$2"; app="$3"; state="$4"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        old="$app.old"; rm -rf "$old"
        fail() { mkdir -p "$state"; rm -f "$state/ok"; touch "$state/failed"; open "$app"; exit 1; }
        mv "$app" "$old" || fail
        restore() { rm -rf "$app"; mv "$old" "$app"; fail; }
        ditto "$new" "$app" && codesign --verify --deep "$app" || restore
        mkdir -p "$state"; touch "$state/ok"
        open -n "$app" || restore
        sleep 8
        ps -axww -o command= | grep -F -- "$app/Contents/MacOS/" | grep -vF grep >/dev/null || restore
        rm -rf "$old" "$state"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script, "update", "\(ProcessInfo.processInfo.processIdentifier)", new.path, app.path, support.path]
        try process.run()
    }
}

struct UpdatePopup: View {
    @ObservedObject var store: ModStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Update available").font(.title2.bold())
            Text(store.release?.name ?? "").font(.headline).foregroundStyle(.secondary).lineLimit(2)
            if let stage = store.updateStage {
                Spacer()
                Text(stage).contentTransition(.opacity)
                if let value = store.updateProgress { ProgressView(value: value) } else { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel Update") { store.cancelUpdate() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(stage == "Cancelling" || stage.hasPrefix("Replacing"))
            } else {
                ScrollView {
                    if let error = store.updateError {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(Color.red)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        GitHubMarkdownView(markdown: store.release?.notes ?? "")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                HStack {
                    Button("Install Later") { store.showUpdatePopup = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    if store.updateError != nil, let log = store.updateLog {
                        Button("Show Log") { NSWorkspace.shared.open(log) }
                    }
                    Button("Install This Update") { store.installUpdate() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22)
        .frame(width: 460, height: 390)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
    }
}

/// Renders GitHub-flavored Markdown release notes cleanly (headings, bold/italic,
/// inline code, fenced code blocks, bullets, numbered lists, blockquotes, links, rules).
struct GitHubMarkdownView: View {
    let markdown: String

    private enum Block: Identifiable {
        case heading(Int, String)
        case paragraph(String)
        case bullet(String, Int)
        case numbered(String, String, Int)
        case quote(String)
        case code(String)
        case rule

        var id: String { UUID().uuidString }
    }

    private func parseBlocks(_ raw: String) -> [Block] {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var blocks: [Block] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }
            if trimmed.hasPrefix("```") {
                var codeLines: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.code(codeLines.joined(separator: "\n")))
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.rule)
                i += 1
                continue
            }
            if let range = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                let hashes = trimmed[range].prefix(while: { $0 == "#" }).count
                let text = String(trimmed[range.upperBound...])
                blocks.append(.heading(hashes, text))
                i += 1
                continue
            }
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    if qt.hasPrefix("> ") {
                        quoteLines.append(String(qt.dropFirst(2)))
                        i += 1
                    } else if qt == ">" {
                        quoteLines.append("")
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.quote(quoteLines.joined(separator: "\n")))
                continue
            }
            if let range = line.range(of: #"^(\s*)([-*+])\s+"#, options: .regularExpression) {
                let prefix = String(line[range])
                let indent = prefix.prefix(while: { $0 == " " || $0 == "\t" }).count / 2
                let text = String(line[range.upperBound...])
                blocks.append(.bullet(text, min(indent, 3)))
                i += 1
                continue
            }
            if let range = line.range(of: #"^(\s*)(\d+\.)\s+"#, options: .regularExpression) {
                let prefix = String(line[range]).trimmingCharacters(in: .whitespaces)
                let indent = line[range].prefix(while: { $0 == " " || $0 == "\t" }).count / 2
                let text = String(line[range.upperBound...])
                blocks.append(.numbered(prefix, text, min(indent, 3)))
                i += 1
                continue
            }
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let next = lines[i].trimmingCharacters(in: .whitespaces)
                if next.isEmpty
                    || next.hasPrefix("#")
                    || next.hasPrefix("```")
                    || next.hasPrefix("> ")
                    || next == "---" || next == "***" || next == "___"
                    || next.range(of: #"^([-*+]|\d+\.)\s+"#, options: .regularExpression) != nil {
                    break
                }
                paraLines.append(next)
                i += 1
            }
            blocks.append(.paragraph(paraLines.joined(separator: " ")))
        }
        return blocks
    }

    private func inlineText(_ text: String) -> Text {
        if let attr = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attr)
        }
        return Text(text)
    }

    var body: some View {
        let blocks = parseBlocks(markdown)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let text):
                    inlineText(text)
                        .font(level == 1 ? .title3.weight(.bold) : level == 2 ? .headline.weight(.bold) : .subheadline.weight(.semibold))
                        .padding(.top, level <= 2 ? 6 : 2)
                case .paragraph(let text):
                    inlineText(text)
                        .font(.callout)
                        .foregroundStyle(.primary)
                case .bullet(let text, let indent):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        inlineText(text).font(.callout)
                    }
                    .padding(.leading, CGFloat(indent * 14))
                case .numbered(let num, let text, let indent):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(num).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        inlineText(text).font(.callout)
                    }
                    .padding(.leading, CGFloat(indent * 14))
                case .quote(let text):
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.accentColor.opacity(0.6))
                            .frame(width: 3)
                        inlineText(text)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                case .code(let code):
                    Text(code)
                        .font(.system(.caption, design: .monospaced))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                case .rule:
                    Divider().padding(.vertical, 4)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where the corner button sits, so the popup can travel to it.
struct UpdateAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// One card that stays alive: it shrinks into the corner button and grows back out of it.
struct UpdateOverlay: View {
    @ObservedObject var store: ModStore
    let target: Anchor<CGRect>?
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let shown = store.showUpdatePopup
            let rect = target.map { proxy[$0] } ?? .zero
            let centre = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let travel = !shown && !reduceMotion && target != nil
            let move: Animation? = animated ? .smooth(duration: 0.45) : nil
            // Fade in at once, but fade out only near the end of the journey.
            let fade: Animation? = animated ? (shown ? .easeOut(duration: 0.18) : .easeIn(duration: 0.2).delay(0.22)) : nil
            ZStack {
                Color.black.opacity(shown ? 0.3 : 0)
                    .animation(move, value: shown)
                UpdatePopup(store: store)
                    .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
                    .scaleEffect(travel ? max(rect.width / 380, 0.1) : 1)
                    .offset(x: travel ? rect.midX - centre.x : 0, y: travel ? rect.midY - centre.y : 0)
                    .animation(move, value: shown)
                    .opacity(shown ? 1 : 0)
                    .animation(fade, value: shown)
                    .animation(animated ? .easeInOut(duration: 0.25) : nil, value: store.updateStage)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(store.showUpdatePopup)
        .disabled(!store.showUpdatePopup)
        .accessibilityHidden(!store.showUpdatePopup)
    }
}
