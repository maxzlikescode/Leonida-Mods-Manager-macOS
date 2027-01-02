import AppKit
import CoreGraphics
import Darwin
import Foundation

/// Crash-proof controller navigation for Leonida Mod Loader via Padbridge UDP (127.0.0.1:47800).
/// Uses 1-byte read-only pings (never hijacks a game's UDP address) and posts standard macOS
/// CGEvent pointer/click/scroll events — NEVER touches SwiftUI's NSHostingView, @State, or NSScrollView.
///
/// Active ONLY while Leonida Mod Loader is the frontmost app:
///   - Left Stick: Move the macOS cursor
///   - A: Left click (works on every sidebar tab, inner tab, chip, button, toggle, slider)
///   - B: Escape (close sheets / popovers)
///   - Right Stick Y: Smooth scroll wheel
@MainActor
final class ControllerUINavigator: ObservableObject {
    static let shared = ControllerUINavigator()

    @Published private(set) var connected = false

    private var fd: Int32 = -1
    private var addr = sockaddr_in()
    private var timer: Timer?
    private var lastReply = Date.distantPast
    private var prevButtons: UInt16 = 0
    private var seeded = false
    private let eventSource = CGEventSource(stateID: .hidSystemState)

    private init() {}

    func start() {
        guard timer == nil else { return }
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        if fd >= 0 {
            addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = UInt16(47800).bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self, self.timer == nil else { return }
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.poll() }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if fd >= 0 {
            close(fd)
            fd = -1
        }
    }

    private func poll() {
        guard fd >= 0 else { return }
        // Only run while Leonida is frontmost so gameplay is never affected.
        guard NSApp.isActive else {
            seeded = false
            return
        }

        // 1-byte read-only ping (0 = no buzz).
        var ping: UInt8 = 0
        _ = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                sendto(fd, &ping, 1, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        var buf = [UInt8](repeating: 0, count: 12)
        var got = false
        while recv(fd, &buf, 12, MSG_DONTWAIT) == 12 {
            lastReply = Date()
            got = true
        }

        let isLive = Date().timeIntervalSince(lastReply) < 1.0
        if isLive != connected { connected = isLive }
        guard isLive, got else { return }

        let buttons = UInt16(buf[0]) | (UInt16(buf[1]) << 8)
        let lx = Double(Int16(bitPattern: UInt16(buf[4]) | (UInt16(buf[5]) << 8))) / 32768.0
        let ly = Double(Int16(bitPattern: UInt16(buf[6]) | (UInt16(buf[7]) << 8))) / 32768.0
        let ry = Double(Int16(bitPattern: UInt16(buf[10]) | (UInt16(buf[11]) << 8))) / 32768.0

        if !seeded {
            prevButtons = buttons
            seeded = true
            return
        }

        let pressed = buttons & ~prevButtons
        prevButtons = buttons

        // Left Stick moves the real macOS cursor smoothly (clamped to screen bounds).
        let dz = 0.20
        let mx = abs(lx) > dz ? lx : 0
        let my = abs(ly) > dz ? ly : 0
        if mx != 0 || my != 0 {
            let loc = CGEvent(source: nil)?.location ?? .zero
            let screenH = NSScreen.main?.frame.height ?? 1080
            let screenW = NSScreen.main?.frame.width ?? 1920
            let nx = min(max(0, loc.x + mx * 14.0), screenW - 1)
            let ny = min(max(0, loc.y - my * 14.0), screenH - 1)
            let pt = CGPoint(x: nx, y: ny)
            CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }

        // A = left click at current cursor position.
        if (pressed & 0x1000) != 0 {
            let pt = CGEvent(source: nil)?.location ?? .zero
            CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }

        // B = Escape key.
        if (pressed & 0x2000) != 0 {
            CGEvent(keyboardEventSource: eventSource, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: eventSource, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
        }

        // Right Stick Y = smooth scroll wheel.
        if abs(ry) > 0.30 {
            let wheel = Int32(ry * 12.0)
            if wheel != 0 {
                CGEvent(scrollWheelEvent2Source: eventSource, units: .pixel, wheelCount: 1, wheel1: wheel, wheel2: 0, wheel3: 0)?
                    .post(tap: .cghidEventTap)
            }
        }
    }
}
