import AppKit
import SwiftUI

/// Renders a clean, understated Xbox-style achievement toast above all windows
/// without stealing focus or mouse clicks. Scales cleanly on every display resolution.
@MainActor
final class AchievementToast {
    static let shared = AchievementToast()

    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?

    private init() {}

    func show(title: String, gamerscore: Int, tierColor: Color = Color(red: 0.06, green: 0.49, blue: 0.06)) {
        dismissWork?.cancel()
        panel?.orderOut(nil)
        panel = nil

        NSSound(named: "Glass")?.play()

        let screen = NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetPillWidth = min(max(vf.width * 0.25, 320), 400)
        let canvasW = targetPillWidth + 28
        let canvasH: CGFloat = 82
        let bottomOffset = max(min(vf.height * 0.05, 56), 28)

        let hosting = NSHostingView(
            rootView: XboxToastBanner(title: title, gamerscore: gamerscore, pillWidth: targetPillWidth)
        )
        hosting.frame = NSRect(x: 0, y: 0, width: canvasW, height: canvasH)

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: canvasW, height: canvasH),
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

        let x = vf.midX - canvasW / 2
        let y = vf.minY + bottomOffset
        p.setFrame(NSRect(x: x, y: y, width: canvasW, height: canvasH), display: true)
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.2, execute: work)
    }
}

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
