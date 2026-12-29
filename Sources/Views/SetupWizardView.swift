import SwiftUI

struct SetupWizardView: View {
    @ObservedObject var store: ModStore
    @ObservedObject var monitor: SixMUIMonitor
    let onComplete: () -> Void

    @State private var step = 0
    @State private var movingForward = true
    @State private var backupNote = ""
    @State private var hasTools = false
    @State private var patchNoF7FP = true
    @State private var patching = false
    @State private var autoPatchStarted = false
    @State private var patchMessage = ""
    @AppStorage("saveBackupFolder") private var backupFolder = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let names = ["Start", "Game", "Backups", "Optional Patches", "Updates", "Done"]

    private var gameReady: Bool { !store.gameExePath.isEmpty && store.launcherURL != nil }

    private func go(_ by: Int) {
        movingForward = by > 0
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) { step += by }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ForEach(names.indices, id: \.self) { i in
                    VStack(spacing: 6) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.22))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Theme.accent.gradient)
                                    .scaleEffect(x: i <= step ? 1 : 0, anchor: .leading)
                            }
                            .frame(height: 6)
                        Text(names[i])
                            .font(.caption.weight(i == step ? .bold : .regular))
                            .foregroundStyle(i == step ? Color.primary : Color.secondary)
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 12)

            Group {
                switch step {
                case 0: welcomeStep
                case 1: gameStep
                case 2: backupStep
                case 3: patchesStep
                case 4: updatesStep
                default: readyStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .id(step)
            .transition(reduceMotion ? .identity : .asymmetric(
                insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
                removal: .opacity
            ))
            .clipped()

            HStack {
                if step > 0 { Button("Back") { go(-1) } }
                Spacer()
                Button(nextTitle) {
                    if step < names.count - 1 { go(1) } else { onComplete() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .modifier(WizardHover())
            }
            .controlSize(.large)
            .padding(24)
        }
        .frame(width: 620, height: 548)
        .task {
            // Auto-apply required core WinMac patches in the background without blocking UI checks.
            if !autoPatchStarted, store.repoRoot != nil {
                autoPatchStarted = true
                await applySelectedPatches(silent: true)
            }
        }
        .task {
            // Keep checking immediately so the Updates step detects installed Xcode / CLT on open.
            while !Task.isCancelled {
                let found = await Task.detached { Self.toolsInstalled() }.value
                if found != hasTools { withAnimation { hasTools = found } }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var nextTitle: String {
        switch step {
        case 0: return "Let’s Go"
        case 1: return gameReady ? "Next" : "Skip for Now"
        case 2: return backupFolder.isEmpty ? "Use Default" : "Next"
        case 3: return "Next"
        case 4: return hasTools ? "Next" : "Skip for Now"
        default: return "Start Modding"
        }
    }

    private func page<Content: View>(_ icon: String, _ color: Color, _ title: String, _ subtitle: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 14) {
            WizardHeroIcon(name: icon, color: color)
            Text(title).font(.largeTitle.weight(.bold))
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    private func card(_ icon: String, _ color: Color, _ title: String, _ detail: String, order: Int) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(color).frame(width: 30)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle)
            }
            Spacer()
        }
        .padding(14)
        .modifier(WizardCard())
        .modifier(WizardHover())
        .modifier(WizardReveal(order: order))
    }

    private var welcomeStep: some View {
        page("puzzlepiece.extension.fill", Theme.accent, "Welcome!", "Mods for your WinMac game, the easy way.") {
            card("1.circle.fill", Theme.accent, "Find your game", "We usually do this for you.", order: 1)
            card("2.circle.fill", Theme.accent, "Pick a backup folder", "Optional. Keeps copies of your saves.", order: 2)
            card("3.circle.fill", Theme.accent, "Play", "That’s it.", order: 3)
        }
    }

    private var gameStep: some View {
        page(gameReady ? "checkmark" : "gamecontroller.fill", gameReady ? .green : .orange,
             gameReady ? "Found your game" : "Where’s your game?",
             gameReady ? "Nothing to do here. Press Next." : "Press the orange button and pick what it asks for.") {
            card(store.gameExePath.isEmpty ? "xmark.circle.fill" : "checkmark.circle.fill",
                 store.gameExePath.isEmpty ? .orange : .green, "Game",
                 store.gameExePath.isEmpty ? "Not found yet" : store.gameExePath, order: 1)
            card(store.launcherURL == nil ? "xmark.circle.fill" : "checkmark.circle.fill",
                 store.launcherURL == nil ? .orange : .green, "WinMac",
                 store.repoRoot?.path ?? "Not found yet", order: 2)
            if store.gameExePath.isEmpty {
                Button("Choose Your Game…") { store.chooseGameFolderOrExe() }
                    .buttonStyle(.borderedProminent).tint(.orange).controlSize(.large)
            } else if store.launcherURL == nil {
                Button("Choose Your WinMac Folder…") { store.chooseWinMacFolder() }
                    .buttonStyle(.borderedProminent).tint(.orange).controlSize(.large)
                Button("Or choose repro-native.sh…") { store.chooseLauncherScript() }
                    .buttonStyle(.link)
            } else {
                Button("Wrong game? Change it") { store.chooseGameFolderOrExe() }
                    .buttonStyle(.link)
            }
        }
    }

    private var backupStep: some View {
        page("externaldrive.fill", .blue, "Save backups",
             "Optional. Where should copies of your saves go?\nNot sure? Press Use Default.") {
            card("folder.fill", .blue, backupFolder.isEmpty ? "Default folder" : "Your folder",
                 backupFolder.isEmpty ? "“WinMac Save Backups” in your home folder" : backupFolder, order: 1)
            HStack {
                Button("Choose a Folder…", action: chooseBackupFolder)
                if !backupFolder.isEmpty {
                    Button("Use Default Instead") { backupFolder = ""; backupNote = "" }
                }
            }
            .controlSize(.large)
            Text(backupNote.isEmpty ? "You can change this later in Save Files." : backupNote)
                .font(.caption)
                .foregroundStyle(backupNote.isEmpty ? Color.secondary : Color.red)
        }
    }

    private func chooseBackupFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // A backup inside the saves folder would end up copying itself.
        if (url.resolvingSymlinksInPath().path + "/").hasPrefix(SavesView.savesRoot.path + "/") {
            backupNote = "Pick a folder outside your saves folder."
            return
        }
        backupFolder = url.path
        backupNote = ""
    }

    private var patchesStep: some View {
        page("wrench.and.screwdriver.fill", Theme.accent, "Optional Patches",
             "Core compatibility patches apply automatically at Setup start.") {
            card("checkmark.seal.fill", .green, "Core patches applied automatically",
                 "Online UI, mod filtering, pause menu rendering, ghost PE wipe, and CrossArch unwind fixes.", order: 1)

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Disable WinMac F7 first-person keybind (fixes Kerosene & script conflict)", isOn: $patchNoF7FP)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(WizardCard())

            HStack(spacing: 10) {
                if patching { ProgressView().controlSize(.small) }
                Button(patching ? "Patching…" : "Apply Optional Patches") {
                    Task { await applySelectedPatches(silent: false) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(patching || store.repoRoot == nil)
            }
            if !patchMessage.isEmpty {
                Text(patchMessage)
                    .font(.caption)
                    .foregroundStyle(patchMessage.hasPrefix("Patch failed") || patchMessage.hasPrefix("Choose") ? Color.orange : Color.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func applySelectedPatches(silent: Bool = false) async {
        guard let root = store.repoRoot else {
            if !silent { patchMessage = "Choose your WinMac folder in the Game step first." }
            return
        }
        guard let patchDir = Bundle.main.resourceURL?.appendingPathComponent("winmac-nui-patch", isDirectory: true) else {
            if !silent { patchMessage = "Bundled patch files are missing." }
            return
        }
        var features: [String] = ["nui", "mod_filter", "pause_menu", "ghost_pe_wipe", "arm64ec_unwind", "fg_factor"]
        if patchNoF7FP { features.append("no_f7_fp") }

        patching = true
        patchMessage = silent ? "Auto-applying core WinMac patches…" : "Applying patches and rebuilding WinMac…"
        defer { patching = false }
        let script = patchDir.appendingPathComponent("apply-nui-patch.py")
        let featureArg = features.joined(separator: ",")
        let result: Result<String, Error> = await Task.detached {
            func run(_ exe: String, _ args: [String]) throws -> (Int32, String) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                p.currentDirectoryURL = root
                var env = ProcessInfo.processInfo.environment
                let home = NSHomeDirectory()
                var pathParts = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.cargo/bin"]
                let toolchains = "\(home)/.rustup/toolchains"
                if let entries = try? FileManager.default.contentsOfDirectory(atPath: toolchains) {
                    for entry in entries.sorted().reversed() {
                        let bin = "\(toolchains)/\(entry)/bin"
                        if FileManager.default.fileExists(atPath: "\(bin)/cargo") {
                            pathParts.append(bin)
                        }
                    }
                }
                pathParts += ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
                env["PATH"] = pathParts.joined(separator: ":")
                p.environment = env
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let out = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return (p.terminationStatus, out)
            }
            let (s1, o1) = try run("/usr/bin/python3", [script.path, root.path, "--features", featureArg])
            guard s1 == 0 else {
                let tail = o1.components(separatedBy: "\n").suffix(4).joined(separator: " ")
                throw FasterMP.Failure("Patch failed: \(tail.isEmpty ? "Unknown error" : tail)")
            }
            if features.contains("nui") || features.contains("pause_menu") || features.contains("fg_factor") {
                let mingw = FileManager.default.fileExists(atPath: "/opt/homebrew/bin/x86_64-w64-mingw32-gcc")
                    ? "/opt/homebrew/bin/x86_64-w64-mingw32-gcc" : "/usr/local/bin/x86_64-w64-mingw32-gcc"
                let (s2, o2) = try run("/bin/sh", ["tools/macos/metal-bridge.sh", "target/metal", mingw])
                guard s2 == 0 else {
                    let tail = o2.components(separatedBy: "\n").suffix(4).joined(separator: " ")
                    throw FasterMP.Failure("Patch failed (Metal bridge): \(tail.isEmpty ? "Build error" : tail)")
                }
                let arm64cc = root.appendingPathComponent("target/llvm-mingw/bin/arm64ec-w64-mingw32-clang").path
                if FileManager.default.isExecutableFile(atPath: arm64cc) {
                    _ = try? run("/bin/sh", ["tools/macos/metal-bridge.sh", "target/metal-arm64", arm64cc])
                    _ = try? run("/usr/bin/env", ["WINMAC_BRIDGE_ARCH=arm64", "/bin/sh", "tools/macos/metal-bridge.sh", "target/metal-arm64", arm64cc])
                }
            }
            let (s3, o3) = try run("/usr/bin/env", ["cargo", "build", "--release", "-p", "winmac", "--target", "x86_64-pc-windows-gnullvm"])
            guard s3 == 0 else {
                let tail = o3.components(separatedBy: "\n").suffix(4).joined(separator: " ")
                throw FasterMP.Failure("Patch failed (WinMac build): \(tail.isEmpty ? "Build error" : tail)")
            }
            let built = root.appendingPathComponent("target/x86_64-pc-windows-gnullvm/release/winmac.exe")
            let engineDir = root.appendingPathComponent("target/engine/x86_64-pc-windows-gnullvm/release", isDirectory: true)
            let engineCopy = engineDir.appendingPathComponent("winmac.exe")
            if FileManager.default.fileExists(atPath: built.path) {
                try? FileManager.default.createDirectory(at: engineDir, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: engineCopy)
                try? FileManager.default.copyItem(at: built, to: engineCopy)
            }
            return "Patched and rebuilt WinMac cleanly!"
        }.result
        switch result {
        case .success(let msg): patchMessage = msg
        case .failure(let err): patchMessage = err.localizedDescription
        }
    }

    private var updatesStep: some View {
        page(hasTools ? "checkmark" : "arrow.down.circle.fill", hasTools ? .green : .orange,
             hasTools ? "Updates are ready" : "Turn on auto update",
             hasTools ? "Nothing to do here. Press Next."
                      : "If you don’t install this, auto update won’t work.") {
            card(hasTools ? "checkmark.circle.fill" : "xmark.circle.fill", hasTools ? .green : .orange,
                 "Apple’s command line tools",
                 hasTools ? "Installed" : "Free, from Apple. Not installed yet.", order: 1)
            if !hasTools {
                Button("Install Now") {
                    // Opens Apple's own installer window.
                    let install = Process()
                    install.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
                    install.arguments = ["--install"]
                    try? install.run()
                }
                .buttonStyle(.borderedProminent).tint(.orange).controlSize(.large)
                Text("Press Install in the window Apple opens, then wait for it to finish.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Asks for the Swift compiler's location. This never opens an install prompt.
    private nonisolated static func toolsInstalled() -> Bool {
        if FileManager.default.isExecutableFile(atPath: "/Library/Developer/CommandLineTools/usr/bin/swiftc") {
            return true
        }
        let select = Process()
        select.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        select.arguments = ["-p"]
        let out = Pipe()
        select.standardOutput = out
        select.standardError = FileHandle.nullDevice
        guard (try? select.run()) != nil else { return false }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        select.waitUntilExit()
        let root = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard select.terminationStatus == 0, !root.isEmpty else { return false }
        return ["/usr/bin/swiftc", "/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"].contains {
            FileManager.default.isExecutableFile(atPath: root + $0)
        }
    }

    private var readyStep: some View {
        page("checkmark", .green, "You’re all set!", "Add mods from the sidebar, then press Launch Game.") {
            card("keyboard", Theme.accent, "Stuck in a mod menu?", "Press Fn+F8 to get your controls back.", order: 1)
            card("arrow.clockwise", .blue, "Want to see this again?", "Run setup again from the sidebar.", order: 2)
        }
    }
}

private struct WizardCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: .black.opacity(0.1), radius: 6, y: 3)
    }
}

private struct WizardReveal: ViewModifier {
    let order: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(x: shown || reduceMotion ? 0 : 14)
            .onAppear {
                withAnimation(.easeOut(duration: 0.3).delay(0.1 + Double(order) * 0.07)) {
                    shown = true
                }
            }
    }
}

private struct WizardHeroIcon: View {
    let name: String
    let color: Color
    @State private var shown = false
    @State private var floating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 27, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 56, height: 56)
            .background(RoundedRectangle(cornerRadius: 15).fill(color.gradient))
            .shadow(color: color.opacity(0.35), radius: 10, y: 4)
            .scaleEffect(shown || reduceMotion ? 1 : 0.5)
            .rotationEffect(.degrees(shown || reduceMotion ? 0 : -12))
            .offset(y: floating ? -2 : 2)
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.6).delay(0.12)) {
                    shown = true
                }
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true).delay(0.6)) {
                    floating = true
                }
            }
    }
}

private struct WizardHover: ViewModifier {
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(over && !reduceMotion ? 1.02 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: over)
            .onHover { over = $0 }
    }
}
