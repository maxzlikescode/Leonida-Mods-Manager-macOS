import AppKit
import Carbon.HIToolbox
import SwiftUI

enum AchievementPlatform: String, CaseIterable, Identifiable {
    case xbox = "xbox"
    case ps5 = "ps5"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .xbox: return "Xbox"
        case .ps5: return "PS5"
        }
    }

    static var current: AchievementPlatform {
        let raw = UserDefaults.standard.string(forKey: "achievementPlatform") ?? "xbox"
        return AchievementPlatform(rawValue: raw) ?? .xbox
    }
}

/// Loads bundled GTA VI artwork from `Resources/rpc/assets/<name>.png` for achievement/trophy cards.
enum AchievementArtwork {
    private static var cache: [String: NSImage] = [:]

    static func image(named name: String?) -> NSImage? {
        guard let name, !name.isEmpty else { return nil }
        if let hit = cache[name] { return hit }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("rpc/assets/\(name).png"),
              let img = NSImage(contentsOf: url) else {
            return nil
        }
        cache[name] = img
        return img
    }
}

/// Renders an Xbox Series X|S or PS5 style achievement/trophy toast above all windows
/// without stealing focus or mouse clicks. Scales cleanly on every resolution.
@MainActor
final class AchievementToast {
    static let shared = AchievementToast()

    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerInstalled = false

    private init() {}

    /// Registers a global hotkey (`⌥⌘A` / Option+Command+A) to preview the active platform's
    /// popup over the game window without switching to Leonida Mod Loader.
    func registerTestHotkey() {
        FGAutoToast.shared.startMonitoring()
        guard !hotKeyHandlerInstalled else { return }
        hotKeyHandlerInstalled = true

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ in
                Task { @MainActor in
                    let p = AchievementPlatform.current
                    AchievementToast.shared.show(
                        title: "Trust — Breakfast Run",
                        gamerscore: 10,
                        tierName: "Bronze",
                        tierColor: p == .ps5
                            ? Color(red: 0.80, green: 0.52, blue: 0.32)
                            : Color(red: 0.06, green: 0.49, blue: 0.06),
                        artworkName: "together",
                        platform: p
                    )
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            nil
        )

        let hotKeyID = EventHotKeyID(signature: 0x4C4D4C41, id: 1) // 'LMLA'
        let modifiers = UInt32(optionKey | cmdKey)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_A),
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func show(
        title: String,
        gamerscore: Int,
        tierName: String = "Bronze",
        tierColor: Color = Color(red: 0.06, green: 0.49, blue: 0.06),
        artworkName: String? = "gtavi_1",
        platform: AchievementPlatform = AchievementPlatform.current
    ) {
        dismissWork?.cancel()
        panel?.orderOut(nil)
        panel = nil

        NSSound(named: "Glass")?.play()

        let screen = NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let p: NSPanel
        let holdSeconds: Double

        if platform == .ps5 {
            let cardW = min(max(vf.width * 0.25, 320), 388)
            let cardH: CGFloat = 56
            let canvasW = cardW + 24
            let canvasH = cardH + 20
            let topOffset = max(min(vf.height * 0.025, 28), 14)
            let rightOffset = max(min(vf.width * 0.018, 28), 14)

            let hosting = NSHostingView(
                rootView: PS5TrophyBanner(
                    title: title,
                    tierName: tierName,
                    artworkName: artworkName,
                    cardWidth: cardW,
                    cardHeight: cardH
                )
            )
            hosting.frame = NSRect(x: 0, y: 0, width: canvasW, height: canvasH)

            p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: canvasW, height: canvasH),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.contentView = hosting
            let x = vf.maxX - canvasW - rightOffset
            let y = vf.maxY - canvasH - topOffset
            p.setFrame(NSRect(x: x, y: y, width: canvasW, height: canvasH), display: true)
            holdSeconds = 4.6
        } else {
            let targetPillWidth = min(max(vf.width * 0.25, 320), 400)
            let canvasW = targetPillWidth + 28
            let canvasH: CGFloat = 82
            let bottomOffset = max(min(vf.height * 0.05, 56), 28)

            let hosting = NSHostingView(
                rootView: XboxToastBanner(title: title, gamerscore: gamerscore, pillWidth: targetPillWidth)
            )
            hosting.frame = NSRect(x: 0, y: 0, width: canvasW, height: canvasH)

            p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: canvasW, height: canvasH),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.contentView = hosting
            let x = vf.midX - canvasW / 2
            let y = vf.minY + bottomOffset
            p.setFrame(NSRect(x: x, y: y, width: canvasW, height: canvasH), display: true)
            holdSeconds = 5.2
        }

        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .screenSaver
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.orderFrontRegardless()

        self.panel = p

        let work = DispatchWorkItem { [weak self, weak p] in
            guard let p else { return }
            p.orderOut(nil)
            if self?.panel === p {
                self?.panel = nil
            }
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSeconds, execute: work)
    }
}

/// Exact PS5 top-right trophy toast:
/// compact dark translucent bar, square achievement art on left,
/// small metallic trophy cup + title on line 1, "Trophy earned!" on line 2.
private struct PS5TrophyBanner: View {
    let title: String
    let tierName: String
    let artworkName: String?
    let cardWidth: CGFloat
    let cardHeight: CGFloat

    @State private var shown = false

    private let cardBG = Color(red: 0.11, green: 0.11, blue: 0.13) // #1C1C21

    private var trophyGradient: LinearGradient {
        switch tierName {
        case "Platinum":
            return LinearGradient(
                colors: [Color(red: 0.88, green: 0.94, blue: 1.0), Color(red: 0.56, green: 0.72, blue: 0.94)],
                startPoint: .top,
                endPoint: .bottom
            )
        case "Gold":
            return LinearGradient(
                colors: [Color(red: 1.0, green: 0.88, blue: 0.45), Color(red: 0.78, green: 0.55, blue: 0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
        case "Silver":
            return LinearGradient(
                colors: [Color(red: 0.93, green: 0.95, blue: 0.98), Color(red: 0.55, green: 0.59, blue: 0.65)],
                startPoint: .top,
                endPoint: .bottom
            )
        default: // Bronze
            return LinearGradient(
                colors: [Color(red: 0.90, green: 0.62, blue: 0.40), Color(red: 0.58, green: 0.32, blue: 0.16)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    var body: some View {
        HStack(spacing: 11) {
            // Left: square achievement artwork
            Group {
                if let img = AchievementArtwork.image(named: artworkName) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color(white: 0.18)
                        .overlay(
                            Image(systemName: "trophy.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(trophyGradient)
                        )
                }
            }
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
            )

            // Right of art: exact PS5 two-line layout
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(trophyGradient)
                    Text(title)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Text("Trophy earned!")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color(white: 0.72))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 10)
        .frame(width: cardWidth, height: cardHeight)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(cardBG.opacity(0.90))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.40), radius: 10, y: 4)
        .offset(x: shown ? 0 : 40)
        .opacity(shown ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.timingCurve(0.20, 1.0, 0.34, 1.0, duration: 0.32)) {
                shown = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.9) {
                withAnimation(.easeIn(duration: 0.26)) {
                    shown = false
                }
            }
        }
    }
}

/// Clean Xbox Series X|S style bottom-center morphing pill.
private struct XboxToastBanner: View {
    let title: String
    let gamerscore: Int
    let pillWidth: CGFloat

    @State private var appeared = false
    @State private var expanded = false
    @State private var showText = false
    @State private var dismissing = false

    private let xboxGreen = Color(red: 0.06, green: 0.49, blue: 0.06)       // #107C10
    private let xboxGreenTop = Color(red: 0.13, green: 0.63, blue: 0.15)
    private let pillBG = Color(red: 0.09, green: 0.09, blue: 0.10)          // #17171A

    private let pillHeight: CGFloat = 56

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(pillBG.opacity(0.94))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.42), radius: 12, y: 4)

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [xboxGreenTop, xboxGreen],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                        )
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 44, height: 44)
                .padding(.leading, expanded ? 6 : 0)

                if expanded {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("Achievement unlocked")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color(white: 0.68))
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            if gamerscore > 0 {
                                Text("G")
                                    .font(.system(size: 9.5, weight: .black, design: .rounded))
                                    .foregroundStyle(pillBG)
                                    .frame(width: 15, height: 15)
                                    .background(Circle().fill(.white))
                                Text("\(gamerscore)")
                                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                Text("–")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color(white: 0.50))
                            }
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.trailing, 18)
                    .opacity(showText ? 1 : 0)
                    .offset(x: showText ? 0 : -4)
                }
            }
            .frame(maxWidth: .infinity, alignment: expanded ? .leading : .center)
        }
        .frame(width: expanded ? pillWidth : pillHeight, height: pillHeight)
        .clipShape(Capsule(style: .continuous))
        .scaleEffect(appeared ? (dismissing ? 0.92 : 1.0) : 0.72)
        .opacity(appeared ? (dismissing ? 0 : 1) : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.easeOut(duration: 0.24)) {
                appeared = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.38)) {
                    expanded = true
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) {
                withAnimation(.easeOut(duration: 0.20)) {
                    showText = true
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.95) {
                withAnimation(.easeIn(duration: 0.14)) {
                    showText = false
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.10) {
                withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.32)) {
                    expanded = false
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.48) {
                withAnimation(.easeIn(duration: 0.22)) {
                    dismissing = true
                }
            }
        }
    }
}

/// Monitors `~/Library/Application Support/WinMac/fg_auto_state.json` written by `fg-triple.h`
/// and displays a small, click-through toast when auto FG transitions between 4x and 3x.
@MainActor
final class FGAutoToast {
    static let shared = FGAutoToast()

    private var timer: Timer?
    private var lastMtime: Date?
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?
    private let stateURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/WinMac/fg_auto_state.json")

    private init() {}

    func startMonitoring() {
        guard timer == nil else { return }
        // Ignore stale events written before this launch.
        if let attrs = try? FileManager.default.attributesOfItem(atPath: stateURL.path),
           let mtime = attrs[.modificationDate] as? Date {
            lastMtime = mtime
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkState()
            }
        }
    }

    private func checkState() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: stateURL.path),
              let mtime = attrs[.modificationDate] as? Date else {
            return
        }
        if let prev = lastMtime, mtime <= prev { return }
        lastMtime = mtime

        guard let data = try? Data(contentsOf: stateURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let to = (json["to"] as? NSNumber)?.intValue,
              let from = (json["from"] as? NSNumber)?.intValue else {
            return
        }
        let emaMs = (json["ema_ms"] as? NSNumber)?.doubleValue ?? 0
        let reason = (json["reason"] as? String) ?? "frame time spike"
        if to == 3 && from == 4 {
            show(
                message: "Silently swapping to 3× for some time due to detected \(reason) (\(Int(emaMs.rounded())) ms)",
                isDownshift: true
            )
        } else if to == 4 && from == 3 {
            show(
                message: "Back to 4× FG — frame times steady (\(Int(emaMs.rounded())) ms)",
                isDownshift: false
            )
        }
    }

    func show(message: String, isDownshift: Bool) {
        dismissWork?.cancel()
        panel?.orderOut(nil)
        panel = nil

        let screen = NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxW = min(max(vf.width * 0.34, 340), 500)
        let height: CGFloat = 36

        let hosting = NSHostingView(
            rootView: FGAutoToastPill(message: message, isDownshift: isDownshift, maxWidth: maxW)
        )
        hosting.frame = NSRect(x: 0, y: 0, width: maxW, height: height)

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: maxW, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .screenSaver
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = hosting

        let x = vf.midX - maxW / 2
        let y = vf.maxY - height - 20
        p.setFrame(NSRect(x: x, y: y, width: maxW, height: height), display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 1
        }

        self.panel = p

        let work = DispatchWorkItem { [weak self, weak p] in
            guard let p else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.30
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                p.animator().alphaValue = 0
            }, completionHandler: {
                Task { @MainActor in
                    p.orderOut(nil)
                    if self?.panel === p {
                        self?.panel = nil
                    }
                }
            })
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.4, execute: work)
    }
}

private struct FGAutoToastPill: View {
    let message: String
    let isDownshift: Bool
    let maxWidth: CGFloat

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(isDownshift ? Color.orange : Color.green)
                .frame(width: 6.5, height: 6.5)
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: maxWidth)
        .background(Capsule(style: .continuous).fill(Color(red: 0.09, green: 0.09, blue: 0.11).opacity(0.90)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: maxWidth)
    }
}
