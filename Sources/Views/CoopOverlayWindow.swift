import AppKit
import Combine
import SwiftUI

/// Native macOS floating overlay for Same Screen co-op (`4PlayersCoop` / `shvi_core.dll`).
/// Because `4PlayersCoop`'s own `F8` menu uses a Windows D3D12 ImGui overlay that cannot
/// attach on WinMac's native Metal backend, this panel floats over the game window,
/// shows live status from `shvi.log`, and sends keyboard commands directly to the game.
@MainActor
final class CoopOverlayController: ObservableObject {
    static let shared = CoopOverlayController()

    @Published var isVisible: Bool = false
    @Published var isExpanded: Bool = true
    @Published var shviLoaded: Bool = false
    @Published var sharedInputReady: Bool = false
    @Published var p2Ready: Bool = false
    @Published var probeStatus: String = ""
    @Published var detectedPads: String = "Waiting for game…"
    @Published var lastAction: String = ""
    @Published var screenModeLabel: String = "Shared Screen"
    @Published var p1Label: String = "Jason · KB+M"
    @Published var p2Label: String = "Lucia · Controller 1"

    private var window: NSPanel?
    private var pollTimer: Timer?

    private var shviLogURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Leonida Mod Loader/coop-runtime/shvi/shvi.log")
    }

    private var probeStatusURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Leonida Mod Loader/coop-runtime/shvi/probe_status.txt")
    }

    func show(modeLabel: String? = nil, p1: String? = nil, p2: String? = nil) {
        if let modeLabel { screenModeLabel = modeLabel }
        if let p1 { p1Label = p1 }
        if let p2 { p2Label = p2 }

        if window == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 24, y: 80, width: 292, height: 340),
                styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel, .hudWindow],
                backing: .buffered,
                defer: false
            )
            panel.title = "Same Screen Co-op"
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false
            panel.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.12, alpha: 0.94)
            panel.contentView = NSHostingView(rootView: CoopOverlayView(controller: self))
            panel.center()
            if let screen = NSScreen.main {
                let frame = screen.visibleFrame
                panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - 312, y: frame.maxY - 60))
            }
            window = panel
        }

        window?.orderFrontRegardless()
        isVisible = true
        startPolling()
    }

    func hide() {
        window?.orderOut(nil)
        isVisible = false
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollLog()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollLog()
            }
        }
    }

    private func pollLog() {
        guard let data = try? Data(contentsOf: shviLogURL),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            shviLoaded = false
            sharedInputReady = false
            p2Ready = false
            detectedPads = "Launch game to connect…"
            return
        }
        shviLoaded = text.contains("story_probe:")
        sharedInputReady = text.contains("shared LARP input ready")
        p2Ready = text.contains("P2 READY")
        if let rawStatus = try? String(contentsOf: probeStatusURL, encoding: .utf8) {
            probeStatus = rawStatus.trimmingCharacters(in: .whitespacesAndNewlines)
            if probeStatus.contains("P2:") && !probeStatus.contains("P2: Not created") {
                p2Ready = true
            }
        }

        if let line = text.split(separator: "\n").last(where: { $0.contains("WinMM pads detected=") }) {
            let s = String(line)
            if let range = s.range(of: "WinMM pads detected=") {
                detectedPads = String(s[range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else if let line = text.split(separator: "\n").last(where: { $0.contains("XInput ready") }) {
            detectedPads = String(line.suffix(36))
        }
    }

    private func focusGame() -> Bool {
        let apps = NSWorkspace.shared.runningApplications
        if let game = apps.first(where: { app in
            let n = (app.localizedName ?? "").lowercased()
            return n.contains("wine") || n.contains("winmac") || n.contains("gta") || n.contains("scarlett")
        }) {
            game.activate()
            return true
        }
        lastAction = "Game window not running yet."
        return false
    }

    func sendKey(keyCode: CGKeyCode, label: String, flags: CGEventFlags = []) {
        guard focusGame() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            Self.postKey(keyCode: keyCode, flags: flags)
            self.lastAction = "Sent \(label)"
        }
    }

    /// Sends F8 -> Down -> Enter -> Enter to navigate the hidden 4PlayersCoop menu to Create P2.
    func triggerCreateP2() {
        guard focusGame() else { return }
        lastAction = "Opening F8 → P2 → Create P2…"
        let steps: [(TimeInterval, CGKeyCode)] = [
            (0.15, 0x64), // F8 (open menu)
            (0.55, 0x7D), // Down arrow (P2 row)
            (0.85, 0x24), // Return (enter P2 submenu)
            (1.15, 0x24), // Return (Create P2)
        ]
        for (delay, code) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                Self.postKey(keyCode: code, flags: [])
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            self.pollLog()
            self.lastAction = self.p2Ready ? "P2 spawned and ready!" : "Sent Create P2 macro — check status above."
        }
    }

    private static func postKey(keyCode: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(35_000)
        up.post(tap: .cghidEventTap)
    }
}

private struct CoopOverlayView: View {
    @ObservedObject var controller: CoopOverlayController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Same Screen Co-op")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(controller.screenModeLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Circle()
                    .fill(controller.p2Ready ? Color.green : (controller.sharedInputReady ? Color.orange : Color.red))
                    .frame(width: 9, height: 9)
                Text(controller.p2Ready ? "P2 Live" : (controller.sharedInputReady ? "Ready" : "Waiting"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }

            Divider().opacity(0.25)

            VStack(alignment: .leading, spacing: 4) {
                statusRow("4PlayersCoop", ok: controller.shviLoaded)
                statusRow("Input Split Page", ok: controller.sharedInputReady)
                statusRow("Player 2 Spawned", ok: controller.p2Ready)
                if !controller.probeStatus.isEmpty {
                    Text(controller.probeStatus)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.cyan.opacity(0.9))
                        .lineLimit(2)
                }
                Text(controller.detectedPads)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Divider().opacity(0.25)

            HStack(spacing: 6) {
                badge(controller.p1Label, color: .cyan)
                badge(controller.p2Label, color: .pink)
            }

            Button {
                controller.triggerCreateP2()
            } label: {
                Label("Create P2 (Auto Macro)", systemImage: "person.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.pink)
            .controlSize(.small)

            HStack(spacing: 6) {
                Button("Menu (F8)") {
                    controller.sendKey(keyCode: 0x64, label: "F8")
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity)

                Button("Cam (F6)") {
                    controller.sendKey(keyCode: 0x62, label: "F6")
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity)
            }

            // Compact D-pad for navigating the hidden 4PlayersCoop menu.
            HStack(spacing: 6) {
                Button("▲") { controller.sendKey(keyCode: 0x7E, label: "Up") }
                Button("▼") { controller.sendKey(keyCode: 0x7D, label: "Down") }
                Button("◀") { controller.sendKey(keyCode: 0x7B, label: "Left") }
                Button("▶") { controller.sendKey(keyCode: 0x7C, label: "Right") }
                Button("OK") { controller.sendKey(keyCode: 0x24, label: "Enter") }
                Button("Back") { controller.sendKey(keyCode: 0x33, label: "Backspace") }
            }
            .controlSize(.mini)
            .buttonStyle(.bordered)

            if !controller.lastAction.isEmpty {
                Text(controller.lastAction)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(width: 292)
    }

    private func statusRow(_ label: String, ok: Bool) -> some View {
        HStack {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(ok ? "OK" : "Pending")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(ok ? .green : .orange)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.25)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(0.5), lineWidth: 0.75))
    }
}
