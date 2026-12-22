import SwiftUI

struct SetupWizardView: View {
    @ObservedObject var store: ModStore
    @ObservedObject var monitor: SixMUIMonitor
    let onComplete: () -> Void

    @State private var step: Int = 0
    private let totalSteps = 4
    @State private var movingForward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stepAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top progress header
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(0..<totalSteps, id: \.self) { idx in
                        Capsule()
                            .fill(Color.secondary.opacity(0.22))
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(Color.accentColor.gradient)
                                    .scaleEffect(x: idx <= step ? 1 : 0, anchor: .leading)
                            }
                            .frame(height: 6)
                    }
                }
                Text("Step \(step + 1) of \(totalSteps)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)

            // Step content
            Group {
                switch step {
                case 0: welcomeStep
                case 1: gameFolderStep
                case 2: environmentStep
                default: readyStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 32)
            .padding(.vertical, 20)
            .id(step)
            .transition(reduceMotion ? .identity : .asymmetric(
                insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
                removal: .opacity
            ))
            .clipped()

            Divider()

            // Footer navigation
            HStack {
                if step > 0 {
                    Button("Back") {
                        movingForward = false
                        withAnimation(stepAnimation) { step -= 1 }
                    }
                }
                Spacer()
                if step < totalSteps - 1 {
                    Button("Continue") {
                        movingForward = true
                        withAnimation(stepAnimation) { step += 1 }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Finish Setup") {
                        onComplete()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .frame(width: 600, height: 470)
    }

    private var welcomeStep: some View {
        VStack(spacing: 16) {
            WizardHeroIcon(name: "puzzlepiece.extension.fill", color: .accentColor)
            Text("Welcome to Leonida Mod Loader")
                .font(.title.weight(.bold))
            Text("Supports WinMac only")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Install, scan, and manage mods for your WinMac game — with a live SixM UI mirror, WinMac-native ViceHook overlay support, and hot DLL injection.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            VStack(alignment: .leading, spacing: 10) {
                featureRow("checkmark.shield.fill", .green, "Automatic compatibility & safety scanner for .zip, .dll, and .asi mods")
                    .modifier(WizardReveal(order: 1))
                featureRow("macwindow", .blue, "Live SixM UI mirror & remote key controls (Fn+F8 / Fn+F9)")
                    .modifier(WizardReveal(order: 2))
                featureRow("syringe.fill", .purple, "In-process live DLL injector while the game is running")
                    .modifier(WizardReveal(order: 3))
                featureRow("sparkles", .orange, "Curated list of officially supported WinMac mods")
                    .modifier(WizardReveal(order: 4))
            }
            .padding(16)
            .modifier(WizardCard())
        }
    }

    private var gameFolderStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Locate Your Game")
                .font(.title2.weight(.bold))
            Text("We auto-detect your game folder from WinMac.app settings. You can also choose your game executable or folder manually.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                statusRow(
                    title: "Game Executable",
                    value: store.gameExePath.isEmpty ? "Not set yet" : store.gameExePath,
                    ok: !store.gameExePath.isEmpty
                )
                    .modifier(WizardReveal(order: 1))
                Divider()
                statusRow(
                    title: "Mods Folder",
                    value: store.modsDir?.path ?? "Will be created beside your game executable",
                    ok: store.modsDir != nil
                )
                    .modifier(WizardReveal(order: 2))
                Divider()
                statusRow(
                    title: "Installed Plugins",
                    value: "\(store.installedMods.count) plugin(s) detected",
                    ok: true
                )
                    .modifier(WizardReveal(order: 3))
            }
            .padding(14)
            .modifier(WizardCard())

            HStack {
                Button("Choose Game Executable or Folder…") {
                    store.chooseGameFolderOrExe()
                    monitor.updateModsDir(store.modsDir)
                }
                .buttonStyle(.borderedProminent)
                if store.modsDir != nil {
                    Button("Open Mods Folder") {
                        store.openModsFolder()
                    }
                }
            }
            Spacer()
        }
    }

    private var environmentStep: some View {
        let hasRoot = store.repoRoot != nil
        let hasLauncher = store.repoRoot.map {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("tools/macos/repro-native.sh").path)
        } ?? false

        return VStack(alignment: .leading, spacing: 16) {
            Text("Environment Check")
                .font(.title2.weight(.bold))
            Text("Quick check to make sure Leonida Mod Loader can launch the game and talk to the Metal overlay bridge.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                checkRow(
                    ok: hasRoot,
                    title: "WinMac Checkout",
                    detail: store.repoRoot?.path ?? "Keep Leonida Mod Loader.app beside setup.sh so Launch Game can find winmac.sh."
                )
                    .modifier(WizardReveal(order: 1))
                Divider()
                checkRow(
                    ok: hasLauncher,
                    title: "Native Metal Launcher",
                    detail: hasLauncher ? "repro-native.sh found (uses your saved 16 GB / FSR 4 / controller settings)." : "tools/macos/repro-native.sh not found."
                )
                    .modifier(WizardReveal(order: 2))
                Divider()
                checkRow(
                    ok: true,
                    title: "Live Overlay Bridge",
                    detail: "Mirrors SixM (F8/F9) and WinMac-native ViceHook/VINCO (F4) straight to Metal without Direct2D."
                )
                    .modifier(WizardReveal(order: 3))
            }
            .padding(14)
            .modifier(WizardCard())

            Spacer()
        }
    }

    private var readyStep: some View {
        VStack(spacing: 16) {
            WizardHeroIcon(name: "checkmark", color: .green)
            Text("You’re All Set!")
                .font(.title.weight(.bold))
            Text("Use the sidebar to manage mods, view the Officially Supported list, control SixM live, or hot-inject DLLs.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            VStack(alignment: .leading, spacing: 8) {
                featureRow("keyboard", .accentColor, "In-game hotkeys: Fn+F8 (SixM menu), Fn+F9 (console), Fn+F4 (VINCO)")
                    .modifier(WizardReveal(order: 1))
                featureRow("hand.raised.fill", .orange, "If a menu blocks movement, press Fn+F8 or click Release Input")
                    .modifier(WizardReveal(order: 2))
                featureRow("arrow.clockwise", .blue, "You can re-run this setup wizard anytime from the sidebar")
                    .modifier(WizardReveal(order: 3))
            }
            .padding(14)
            .modifier(WizardCard())
        }
    }

    private func featureRow(_ icon: String, _ color: Color, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 20)
            Text(text)
                .font(.subheadline)
            Spacer()
        }
    }

    private func statusRow(title: String, value: String, ok: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(value)
                    .font(.caption.monospaced())
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Spacer()
        }
    }

    private func checkRow(ok: Bool, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.shield.fill" : "xmark.shield.fill")
                .foregroundStyle(ok ? .green : .red)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 62, height: 62)
            .background(RoundedRectangle(cornerRadius: 16).fill(color.gradient))
            .shadow(color: color.opacity(0.4), radius: 12, y: 5)
            .scaleEffect(shown || reduceMotion ? 1 : 0.5)
            .rotationEffect(.degrees(shown || reduceMotion ? 0 : -12))
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.6).delay(0.12)) {
                    shown = true
                }
            }
    }
}
