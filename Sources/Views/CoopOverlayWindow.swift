import AppKit
import Combine
import CoreGraphics
import Foundation
import SwiftUI

/// Native Metal Same Screen co-op menu for `4PlayersCoop` (`story_probe.asi`).
///
/// Because `4PlayersCoop`'s Windows D3D12 overlay does not attach on native Metal,
/// this renders a clean, lightweight RGBA8 menu directly inside WinMac's Metal
/// present pass (`coop-overlay.h`, SDR/HDR10/FG/Split-Screen compatible) and
/// drives `4PlayersCoop`'s REAL direct hotkeys (`Ctrl+1..9`, `Ctrl+0`, `Ctrl+Q/E/R`)
/// — no F8 menu macros, no focus stealing, and no WebKit RAM overhead.
///
/// Navigation inside the game window:
///   - `F9`: Toggle arrow-key navigation mode
///   - `↑↓←→`: Move focus across buttons
///   - `Return` / `Space`: Trigger focused button
///   - `Esc` / `Backspace`: Exit navigation mode (returns arrows to game)
///   - Mouse click: Click any button directly inside the game frame
@MainActor
final class CoopOverlayController: ObservableObject {
    static let shared = CoopOverlayController()

    @Published var isVisible: Bool = false
    @Published var isExpanded: Bool = true
    @Published var navActive: Bool = false
    @Published var focusedIndex: Int = 0
    @Published var shviLoaded: Bool = false
    @Published var sharedInputReady: Bool = false
    @Published var p2Ready: Bool = false
    @Published var probeStatus: String = ""
    @Published var detectedPads: String = "Waiting for game…"
    @Published var lastAction: String = ""
    @Published var screenModeLabel: String = "Shared Screen"
    @Published var p1Label: String = "Jason · KB+M"
    @Published var p2Label: String = "Lucia · Controller 1"

    private var pollTimer: Timer?
    private var cmdTimer: Timer?
    private var lastHandledCmd: String = ""
    private var lastRenderKey: String = ""

    static var runtimeRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Leonida Mod Loader/coop-runtime", isDirectory: true)
    }

    static var overlayFileURL: URL {
        runtimeRoot.appendingPathComponent("coop_overlay.raw")
    }

    static var cmdFileURL: URL {
        runtimeRoot.appendingPathComponent("coop_overlay_cmd.txt")
    }

    static var actionFileURL: URL {
        runtimeRoot.appendingPathComponent("coop_action.txt")
    }

    private var shviLogURL: URL {
        Self.runtimeRoot.appendingPathComponent("shvi/shvi.log")
    }

    private var probeStatusURL: URL {
        Self.runtimeRoot.appendingPathComponent("shvi/probe_status.txt")
    }

    private struct HitRect {
        let x: UInt32
        let y: UInt32
        let w: UInt32
        let h: UInt32
        let action: String
    }

    // Real 4PlayersCoop menu rows (maps directly to story_probe.cpp g_hotkeys[]).
    private static let navRows: [[String]] = [
        ["spawn", "bring", "remove"],      // Row 0: Clone lifecycle (Ctrl+1/2/3)
        ["cam", "target"],                 // Row 1: Camera & Main Input (Ctrl+6/0)
        ["dev1", "dev2", "dev3"],          // Row 2: Assign Input Devices (Ctrl+7/8/9)
        ["skin1", "skin2", "skin3"],       // Row 3: Borrow Appearance (Ctrl+Q/E/R)
    ]

    private static let flatNavActions: [String] = navRows.flatMap { $0 }

    func show(modeLabel: String? = nil, p1: String? = nil, p2: String? = nil) {
        if let modeLabel { screenModeLabel = modeLabel }
        if let p1 { p1Label = p1 }
        if let p2 { p2Label = p2 }

        isVisible = true
        try? FileManager.default.createDirectory(at: Self.runtimeRoot, withIntermediateDirectories: true)
        renderAndWriteOverlay(force: true)
        startPolling()
    }

    func hide() {
        isVisible = false
        navActive = false
        pollTimer?.invalidate()
        pollTimer = nil
        cmdTimer?.invalidate()
        cmdTimer = nil
        writeHiddenHeader()
    }

    func toggleExpanded() {
        isExpanded.toggle()
        renderAndWriteOverlay(force: true)
    }

    private func startPolling() {
        pollTimer?.invalidate()
        cmdTimer?.invalidate()
        pollLog()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollLog()
            }
        }
        cmdTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollCommandFile()
            }
        }
    }

    private func pollLog() {
        let prevKey = renderKey()
        guard let data = try? Data(contentsOf: shviLogURL),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            shviLoaded = false
            sharedInputReady = false
            p2Ready = false
            detectedPads = "Launch game to connect…"
            if renderKey() != prevKey { renderAndWriteOverlay(force: false) }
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

        if renderKey() != prevKey {
            renderAndWriteOverlay(force: false)
        }
    }

    private func pollCommandFile() {
        guard isVisible,
              let raw = try? String(contentsOf: Self.cmdFileURL, encoding: .utf8) else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != lastHandledCmd else { return }
        lastHandledCmd = trimmed
        let action = trimmed.split(separator: " ").first.map(String.init) ?? ""
        handleOverlayAction(action)
    }

    private func rowCol(for index: Int) -> (Int, Int) {
        var idx = max(0, min(index, Self.flatNavActions.count - 1))
        for (r, row) in Self.navRows.enumerated() {
            if idx < row.count { return (r, idx) }
            idx -= row.count
        }
        return (0, 0)
    }

    private func indexFor(row: Int, col: Int) -> Int {
        let rr = max(0, min(row, Self.navRows.count - 1))
        let cc = max(0, min(col, Self.navRows[rr].count - 1))
        var base = 0
        for r in 0..<rr { base += Self.navRows[r].count }
        return base + cc
    }

    private func handleOverlayAction(_ action: String) {
        switch action {
        case "nav_on":
            navActive = true
            isExpanded = true
            renderAndWriteOverlay(force: true)
        case "nav_off":
            navActive = false
            renderAndWriteOverlay(force: true)
        case "nav_up":
            navActive = true
            let (r, c) = rowCol(for: focusedIndex)
            focusedIndex = indexFor(row: max(0, r - 1), col: c)
            renderAndWriteOverlay(force: true)
        case "nav_down":
            navActive = true
            let (r, c) = rowCol(for: focusedIndex)
            focusedIndex = indexFor(row: min(Self.navRows.count - 1, r + 1), col: c)
            renderAndWriteOverlay(force: true)
        case "nav_left":
            navActive = true
            let (r, c) = rowCol(for: focusedIndex)
            focusedIndex = indexFor(row: r, col: max(0, c - 1))
            renderAndWriteOverlay(force: true)
        case "nav_right":
            navActive = true
            let (r, c) = rowCol(for: focusedIndex)
            focusedIndex = indexFor(row: r, col: min(Self.navRows[r].count - 1, c + 1))
            renderAndWriteOverlay(force: true)
        case "nav_ok":
            let target = Self.flatNavActions[max(0, min(focusedIndex, Self.flatNavActions.count - 1))]
            handleOverlayAction(target)
        case "toggle":
            toggleExpanded()
        case "hide":
            hide()
        // Direct 4PlayersCoop actions sent via in-process Win32 keybd_event in scripthook_host.rs
        // (zero macOS Accessibility permission required, no F8 macros!).
        case "spawn":
            sendAction("spawn", label: "Spawn P2 (Ctrl+1)")
        case "bring":
            sendAction("bring", label: "Bring Clones (Ctrl+2)")
        case "remove":
            sendAction("remove", label: "Remove Clone (Ctrl+3)")
        case "cam":
            sendAction("cam", label: "Co-op Cam (Ctrl+6)")
        case "target":
            sendAction("target", label: "Control Target (Ctrl+0)")
        case "dev1":
            sendAction("dev1", label: "P2 Input (Ctrl+7)")
        case "dev2":
            sendAction("dev2", label: "P3 Input (Ctrl+8)")
        case "dev3":
            sendAction("dev3", label: "P4 Input (Ctrl+9)")
        case "skin1":
            sendAction("skin1", label: "P2 Skin (Ctrl+Q)")
        case "skin2":
            sendAction("skin2", label: "P3 Skin (Ctrl+E)")
        case "skin3":
            sendAction("skin3", label: "P4 Skin (Ctrl+R)")
        default:
            break
        }
    }

    /// Writes the action to `coop_action.txt`, which `scripthook_host.rs` inside `winmac.exe`
    /// picks up and fires as a real Win32 `keybd_event(Ctrl+<key>)` directly inside Wine.
    private func sendAction(_ action: String, label: String) {
        let stamp = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let data = Data("\(action) \(stamp)\n".utf8)
        atomicWrite(data, to: Self.actionFileURL)
        lastAction = "Sent \(label)"
        renderAndWriteOverlay(force: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            self.pollLog()
        }
    }

    // MARK: - Native Metal RGBA8 Menu Renderer (`LMLO` v1)

    private func renderKey() -> String {
        "\(isVisible)|\(isExpanded)|\(navActive)|\(focusedIndex)|\(shviLoaded)|\(sharedInputReady)|\(p2Ready)|\(probeStatus)|\(detectedPads)|\(lastAction)|\(screenModeLabel)|\(p1Label)|\(p2Label)"
    }

    private func writeHiddenHeader() {
        var header = [UInt8](repeating: 0, count: 32 + 16 * 32)
        writeU32(&header, at: 0, 0x4F4C4D4C)
        writeU32(&header, at: 4, 1)
        writeU32(&header, at: 8, 0)
        writeU32(&header, at: 12, 0)
        writeU32(&header, at: 16, 0)
        atomicWrite(Data(header), to: Self.overlayFileURL)
        lastRenderKey = ""
    }

    private func renderAndWriteOverlay(force: Bool) {
        guard isVisible else {
            writeHiddenHeader()
            return
        }
        let key = renderKey()
        if !force && key == lastRenderKey { return }
        lastRenderKey = key

        let width = 312
        let height = isExpanded ? 316 : 44
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        var hitRects: [HitRect] = []

        // Dark translucent glass card
        let cardRect = CGRect(x: 0, y: 0, width: width, height: height)
        let cardPath = CGPath(roundedRect: cardRect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.setFillColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 0.90)
        ctx.addPath(cardPath)
        ctx.fillPath()
        ctx.setStrokeColor(red: 1.0, green: 1.0, blue: 1.0, alpha: navActive ? 0.35 : 0.16)
        ctx.setLineWidth(navActive ? 1.5 : 1.0)
        ctx.addPath(cardPath)
        ctx.strokePath()

        // Status dot
        let dotColor: NSColor = p2Ready ? .systemGreen : (sharedInputReady ? .systemOrange : .systemRed)
        ctx.setFillColor(dotColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: 14, y: 16, width: 9, height: 9))

        drawText("4PlayersCoop Menu", in: CGRect(x: 30, y: 9, width: 170, height: 18),
                 font: .systemFont(ofSize: 12.5, weight: .bold), color: .white, ctx: ctx)
        let badgeText = p2Ready ? "P2 Live" : (sharedInputReady ? "Ready" : "Waiting")
        drawText(badgeText, in: CGRect(x: 198, y: 12, width: 56, height: 15),
                 font: .systemFont(ofSize: 10, weight: .semibold), color: dotColor, align: .right, ctx: ctx)

        let toggleRect = CGRect(x: width - 50, y: 10, width: 22, height: 22)
        drawButton(isExpanded ? "−" : "+", rect: toggleRect, fill: NSColor.white.withAlphaComponent(0.10),
                   stroke: NSColor.white.withAlphaComponent(0.18), textColor: .white, fontSize: 13, ctx: ctx)
        hitRects.append(HitRect(x: UInt32(toggleRect.minX), y: UInt32(toggleRect.minY),
                                w: UInt32(toggleRect.width), h: UInt32(toggleRect.height), action: "toggle"))

        let closeRect = CGRect(x: width - 26, y: 10, width: 18, height: 22)
        drawButton("×", rect: closeRect, fill: NSColor.white.withAlphaComponent(0.06),
                   stroke: NSColor.white.withAlphaComponent(0.14), textColor: .white.withAlphaComponent(0.8), fontSize: 13, ctx: ctx)
        hitRects.append(HitRect(x: UInt32(closeRect.minX), y: UInt32(closeRect.minY),
                                w: UInt32(closeRect.width), h: UInt32(closeRect.height), action: "hide"))

        if isExpanded {
            drawText(screenModeLabel, in: CGRect(x: 30, y: 26, width: 210, height: 14),
                     font: .systemFont(ofSize: 10, weight: .medium), color: .white.withAlphaComponent(0.55), ctx: ctx)

            drawDivider(y: 46, width: width, ctx: ctx)

            drawStatusRow("story_probe.asi", ok: shviLoaded, y: 54, width: width, ctx: ctx)
            drawStatusRow("Input Split Page", ok: sharedInputReady, y: 71, width: width, ctx: ctx)
            drawStatusRow("Player 2 Active", ok: p2Ready, y: 88, width: width, ctx: ctx)

            var curY: CGFloat = 107
            if !probeStatus.isEmpty {
                drawText(probeStatus, in: CGRect(x: 14, y: curY, width: CGFloat(width - 28), height: 15),
                         font: .monospacedSystemFont(ofSize: 9.2, weight: .regular),
                         color: NSColor(calibratedRed: 0.35, green: 0.88, blue: 0.98, alpha: 0.92), ctx: ctx)
                curY += 15
            }
            drawText(detectedPads, in: CGRect(x: 14, y: curY, width: CGFloat(width - 28), height: 14),
                     font: .monospacedSystemFont(ofSize: 9.2, weight: .regular),
                     color: .white.withAlphaComponent(0.60), ctx: ctx)

            drawDivider(y: 142, width: width, ctx: ctx)

            // Row 0: Spawn / Bring / Remove (indices 0, 1, 2)
            drawButtonRow([
                ("Spawn P2", "spawn", NSColor.systemPink.withAlphaComponent(0.82), NSColor.systemPink),
                ("Bring", "bring", NSColor.white.withAlphaComponent(0.11), NSColor.white.withAlphaComponent(0.20)),
                ("Remove", "remove", NSColor.white.withAlphaComponent(0.11), NSColor.white.withAlphaComponent(0.20)),
            ], y: 152, height: 26, startIndex: 0, width: width, hitRects: &hitRects, ctx: ctx)

            // Row 1: Co-op Cam / Main Control Target (indices 3, 4)
            drawButtonRow([
                ("Co-op Cam (Ctrl+6)", "cam", NSColor.white.withAlphaComponent(0.11), NSColor.white.withAlphaComponent(0.20)),
                ("Control Target (Ctrl+0)", "target", NSColor.white.withAlphaComponent(0.11), NSColor.white.withAlphaComponent(0.20)),
            ], y: 186, height: 24, startIndex: 3, width: width, hitRects: &hitRects, ctx: ctx)

            // Row 2: Cycle Input Devices (indices 5, 6, 7)
            drawButtonRow([
                ("P2 Input", "dev1", NSColor.systemCyan.withAlphaComponent(0.22), NSColor.systemCyan.withAlphaComponent(0.55)),
                ("P3 Input", "dev2", NSColor.systemCyan.withAlphaComponent(0.16), NSColor.systemCyan.withAlphaComponent(0.45)),
                ("P4 Input", "dev3", NSColor.systemCyan.withAlphaComponent(0.16), NSColor.systemCyan.withAlphaComponent(0.45)),
            ], y: 218, height: 24, startIndex: 5, width: width, hitRects: &hitRects, ctx: ctx)

            // Row 3: Borrow NPC Skin (indices 8, 9, 10)
            drawButtonRow([
                ("P2 Skin", "skin1", NSColor.white.withAlphaComponent(0.09), NSColor.white.withAlphaComponent(0.16)),
                ("P3 Skin", "skin2", NSColor.white.withAlphaComponent(0.09), NSColor.white.withAlphaComponent(0.16)),
                ("P4 Skin", "skin3", NSColor.white.withAlphaComponent(0.09), NSColor.white.withAlphaComponent(0.16)),
            ], y: 250, height: 24, startIndex: 8, width: width, hitRects: &hitRects, ctx: ctx)

            let footerText = navActive
                ? "↑↓←→ Move · ⏎ Select · Esc Done"
                : (lastAction.isEmpty ? "F9: Arrow-key nav · Direct 4PlayersCoop hotkeys" : lastAction)
            let footerColor: NSColor = navActive
                ? NSColor(calibratedRed: 0.35, green: 0.88, blue: 0.98, alpha: 0.95)
                : .white.withAlphaComponent(0.72)
            drawText(footerText, in: CGRect(x: 14, y: 286, width: CGFloat(width - 28), height: 18),
                     font: .systemFont(ofSize: 9.2, weight: navActive ? .semibold : .regular),
                     color: footerColor, align: .center, ctx: ctx)
        }

        // Convert premultiplied RGBA8 to straight-alpha RGBA8 for Metal's overlay_fragment.
        var i = 0
        while i < pixels.count {
            let a = pixels[i + 3]
            if a > 0 && a < 255 {
                pixels[i]     = UInt8(min(255, (Int(pixels[i])     * 255 + Int(a) / 2) / Int(a)))
                pixels[i + 1] = UInt8(min(255, (Int(pixels[i + 1]) * 255 + Int(a) / 2) / Int(a)))
                pixels[i + 2] = UInt8(min(255, (Int(pixels[i + 2]) * 255 + Int(a) / 2) / Int(a)))
            }
            i += 4
        }

        var header = [UInt8](repeating: 0, count: 32 + 16 * 32)
        writeU32(&header, at: 0, 0x4F4C4D4C)
        writeU32(&header, at: 4, 1)
        writeU32(&header, at: 8, UInt32(width))
        writeU32(&header, at: 12, UInt32(height))
        writeU32(&header, at: 16, 1)
        writeU32(&header, at: 20, 20)
        writeU32(&header, at: 24, 54)
        let rc = min(hitRects.count, 16)
        writeU32(&header, at: 28, UInt32(rc))
        for idx in 0..<rc {
            let hr = hitRects[idx]
            let base = 32 + idx * 32
            writeU32(&header, at: base, hr.x)
            writeU32(&header, at: base + 4, hr.y)
            writeU32(&header, at: base + 8, hr.w)
            writeU32(&header, at: base + 12, hr.h)
            let bytes = Array(hr.action.utf8.prefix(15))
            for (j, b) in bytes.enumerated() {
                header[base + 16 + j] = b
            }
        }

        var payload = Data(capacity: header.count + pixels.count)
        payload.append(contentsOf: header)
        payload.append(contentsOf: pixels)
        atomicWrite(payload, to: Self.overlayFileURL)
    }

    private func drawButtonRow(_ items: [(String, String, NSColor, NSColor)],
                               y: CGFloat, height: CGFloat, startIndex: Int, width: Int,
                               hitRects: inout [HitRect], ctx: CGContext) {
        let pad: CGFloat = 14
        let gap: CGFloat = 6
        let count = CGFloat(items.count)
        let bw = (CGFloat(width) - pad * 2 - gap * (count - 1)) / count
        for (i, item) in items.enumerated() {
            let r = CGRect(x: pad + CGFloat(i) * (bw + gap), y: y, width: bw, height: height)
            drawButton(item.0, rect: r, fill: item.2, stroke: item.3, textColor: .white, fontSize: 10,
                       focused: navActive && focusedIndex == (startIndex + i), ctx: ctx)
            hitRects.append(HitRect(x: UInt32(r.minX), y: UInt32(r.minY),
                                    w: UInt32(r.width), h: UInt32(r.height), action: item.1))
        }
    }

    private func writeU32(_ buf: inout [UInt8], at offset: Int, _ value: UInt32) {
        buf[offset]     = UInt8(value & 0xFF)
        buf[offset + 1] = UInt8((value >> 8) & 0xFF)
        buf[offset + 2] = UInt8((value >> 16) & 0xFF)
        buf[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    private func atomicWrite(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.appendingPathExtension("tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            _ = rename(tmp.path, url.path)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    private func drawDivider(y: CGFloat, width: Int, ctx: CGContext) {
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.14)
        ctx.fill(CGRect(x: 14, y: y, width: CGFloat(width - 28), height: 0.75))
    }

    private func drawStatusRow(_ label: String, ok: Bool, y: CGFloat, width: Int, ctx: CGContext) {
        drawText(label, in: CGRect(x: 14, y: y, width: 170, height: 15),
                 font: .systemFont(ofSize: 10.2, weight: .regular), color: .white.withAlphaComponent(0.86), ctx: ctx)
        drawText(ok ? "OK" : "Pending", in: CGRect(x: CGFloat(width) - 84, y: y, width: 70, height: 15),
                 font: .systemFont(ofSize: 10.2, weight: .semibold), color: ok ? .systemGreen : .systemOrange,
                 align: .right, ctx: ctx)
    }

    private func drawButton(_ title: String, rect: CGRect, fill: NSColor, stroke: NSColor,
                            textColor: NSColor, fontSize: CGFloat, focused: Bool = false, ctx: CGContext) {
        let p = CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.setFillColor(fill.cgColor)
        ctx.addPath(p)
        ctx.fillPath()
        ctx.setStrokeColor((focused ? NSColor(calibratedRed: 0.30, green: 0.90, blue: 1.0, alpha: 1.0) : stroke).cgColor)
        ctx.setLineWidth(focused ? 2.0 : 0.75)
        ctx.addPath(p)
        ctx.strokePath()
        let textY = rect.minY + (rect.height - (fontSize + 4)) * 0.5
        drawText(title, in: CGRect(x: rect.minX + 2, y: textY, width: rect.width - 4, height: fontSize + 5),
                 font: .systemFont(ofSize: fontSize, weight: .semibold), color: textColor, align: .center, ctx: ctx)
    }

    private func drawText(_ text: String, in rect: CGRect, font: NSFont, color: NSColor,
                          align: NSTextAlignment = .left, ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style,
        ]
        (text as NSString).draw(in: rect, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }
}
