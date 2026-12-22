import AppKit
import SwiftUI

struct SixMUIView: View {
    @ObservedObject var monitor: SixMUIMonitor
    var onPopOut: (() -> Void)? = nil
    @State private var customKey: String = ""

    var body: some View {
        VStack(spacing: 12) {
            serverCard
            remoteBar
            HStack(spacing: 12) {
                panelCanvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                keybindSidebar
                    .frame(width: 260)
                    .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(16)
    }

    private var statusColor: Color {
        guard monitor.isFresh else { return .secondary }
        switch monitor.serverState {
        case "Connected": return .green
        case "Connecting…": return .orange
        default: return .blue
        }
    }

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.22))
                        .frame(width: 26, height: 26)
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(monitor.serverState)
                            .font(.headline)
                        if let pid = monitor.playerId {
                            pill(pid, tint: .green)
                        }
                        if let count = monitor.playerCount {
                            pill("\(count) online", tint: .blue)
                        }
                        if let age = monitor.heartbeatAgeSec {
                            pill(monitor.isFresh ? String(format: "Live · %.1fs", age) : "Stale", tint: monitor.isFresh ? .green : .secondary)
                        }
                        if monitor.isOverlayHiddenLive {
                            pill("Hidden in Game", tint: .orange)
                        }
                    }
                    Text(monitor.serverHost ?? monitor.serverDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if monitor.isFresh {
                    Button {
                        monitor.focusGameWindow()
                    } label: {
                        Label("Focus Game", systemImage: "macwindow.badge.plus")
                    }
                    .controlSize(.small)
                }

                if let onPopOut {
                    Button {
                        onPopOut()
                    } label: {
                        Label("Pop Out", systemImage: "macwindow.on.rectangle")
                    }
                    .controlSize(.small)
                }

                Button {
                    monitor.refreshAll()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .controlSize(.small)
                .help("Refresh SixM UI & status")
            }

            if !monitor.resources.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(monitor.resources, id: \.self) { name in
                            Text(name)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
    }

    private var remoteBar: some View {
        HStack(spacing: 8) {
            Button {
                monitor.sendKey("f8", label: "F8 (Menu)")
            } label: {
                Label("Menu (F8)", systemImage: "list.bullet.rectangle")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!monitor.isFresh)

            Button {
                monitor.sendKey("f9", label: "F9 (Console)")
            } label: {
                Label("Console (F9)", systemImage: "terminal")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!monitor.isFresh)

            Button {
                monitor.sendKey("release", label: "Ctrl+Shift+F8")
            } label: {
                Label("Release Input", systemImage: "hand.raised")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!monitor.isFresh)
            .help("Returns keyboard/mouse control to the game")

            Button {
                monitor.toggleOverlayHidden()
            } label: {
                Label(
                    monitor.isOverlayHiddenLive ? "Show in Game" : "Hide in Game",
                    systemImage: monitor.isOverlayHiddenLive ? "eye" : "eye.slash"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!monitor.isFresh)
            .help("Toggle stubborn server HUDs on the game screen")

            Spacer()

            HStack(spacing: 4) {
                keyChip("Esc", "esc")
                keyChip("↑", "up")
                keyChip("↓", "down")
                keyChip("←", "left")
                keyChip("→", "right")
                keyChip("Enter", "enter")
                keyChip("Tab", "tab")
            }
        }
    }

    private func keyChip(_ label: String, _ spec: String) -> some View {
        Button(label) {
            monitor.sendKey(spec, label: label)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!monitor.isFresh)
    }

    private var panelCanvas: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(red: 0.06, green: 0.07, blue: 0.10))

            if let image = monitor.panelImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        monitor.sendKey("enter", label: "Enter (Panel Click)")
                    }
                    .help("Live SixM UI mirror — use the buttons below or focus the game to navigate")
            } else {
                VStack(spacing: 10) {
                    Image(systemName: monitor.isFresh ? "rectangle.dashed" : "wifi.slash")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary.opacity(0.8))
                    Text(monitor.isFresh ? "SixM Menu is hidden" : "Game is Offline")
                        .font(.headline)
                        .foregroundStyle(.primary.opacity(0.85))
                    Text(monitor.isFresh
                         ? "Press Fn+F8 in-game or click Menu (F8) above to open and mirror it here."
                         : "Launch the game from the sidebar. This view updates automatically once SixM loads.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            }

            if monitor.isFresh, let s = monitor.status, s.visible {
                Text("\(s.width)×\(s.height) · \(s.panelCount) panel\(s.panelCount == 1 ? "" : "s")")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .padding(10)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }

    private var keybindSidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keybinds")
                .font(.headline)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(monitor.keybinds) { kb in
                        HStack(spacing: 8) {
                            Button(kb.keyLabel) {
                                monitor.sendKey(kb.commandSpec, label: kb.keyLabel)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .font(.caption2.monospaced().weight(.semibold))
                            .disabled(!monitor.isFresh)

                            Text(kb.description)
                                .font(.caption)
                                .foregroundStyle(kb.isServerDetected ? .primary : .secondary)
                                .lineLimit(2)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    }
                }
            }
            .frame(maxHeight: .infinity)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Custom Key")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    TextField("m, f5, 0x47…", text: $customKey)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .onSubmit(sendCustomKey)
                    Button("Send", action: sendCustomKey)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!monitor.isFresh || customKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
    }

    private func pill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.16)))
            .foregroundStyle(tint)
    }

    private func sendCustomKey() {
        let trimmed = customKey.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        monitor.sendKey(trimmed, label: trimmed.uppercased())
        customKey = ""
    }
}
