import AppKit
import SwiftUI

struct MultiplayerView: View {
    enum TabMode: String, CaseIterable, Identifiable {
        case network = "LAN / Internet"
        case splitScreen = "Same Screen"
        var id: String { rawValue }
    }

    @ObservedObject var store: ModStore
    @ObservedObject var session: LocalMultiplayerSession
    @ObservedObject var splitScreen: SplitScreenSession

    @State private var activeTab: TabMode = .network
    @State private var joinCodeInput = ""
    @State private var chatDraft = ""
    @State private var nameDraft = ""
    @State private var showFirstLoadPicker = false
    @State private var copiedLabel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                "Multiplayer",
                subtitle: activeTab == .splitScreen
                    ? "Local co-op on one Mac — choose Shared Screen or Split-Screen (Side-by-Side / Top-Bottom)."
                    : "2-player local self-hosted sessions over localhost or LAN. No relay or external server."
            ) {
                HStack(spacing: 8) {
                    if activeTab == .splitScreen {
                        StatusBadge(
                            text: splitScreen.isActive ? "Split-Screen Active" : "\(splitScreen.connectedControllers.count) Controller\(splitScreen.connectedControllers.count == 1 ? "" : "s")",
                            color: splitScreen.isActive ? .green : .secondary
                        )
                        if splitScreen.isActive {
                            StatusBadge(text: "Swap Locked", color: .orange)
                        }
                    } else {
                        StatusBadge(
                            text: "\(session.playerCount) / \(LocalMultiplayerSession.maxPlayers) Players",
                            color: session.isInSession ? .green : .secondary
                        )
                        if session.isCharacterSwapLocked {
                            StatusBadge(text: "Swap Locked", color: .orange)
                        }
                    }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("", selection: $activeTab) {
                        ForEach(TabMode.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 340)

                    if activeTab == .splitScreen {
                        splitScreenPanel
                    } else {
                        characterBar

                        modeCard

                        if session.isInSession {
                            activeSessionCard
                            chatAndVoiceCard
                        } else {
                            hostJoinGrid
                        }

                        if !session.statusMessage.isEmpty {
                            InlineStatusText(message: session.statusMessage)
                        }

                        if !session.errorMessage.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(session.errorMessage)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
                        }

                        Text("Multiplayer uses an isolated save folder (`MultiplayerSaves/`) so normal Story saves are never overwritten. Full live 2-player world sync (remote player ped, vehicles, robberies, and protagonist-only quests across two separate game instances) requires an engine-level C++/ASI co-op sync mod — the launcher provides the lobby, Bonjour/UPnP transport, isolated save slots, voice/text chat, character selection, and the in-game swap lock.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(24)
            }
        }
        .onAppear {
            nameDraft = session.playerName
            session.attachStore(store)
            splitScreen.attachStore(store)
            splitScreen.refreshControllers()
            if !session.hasPickedCharacterOnce {
                showFirstLoadPicker = true
            }
        }
        .onChange(of: store.modsDir) {
            session.attachStore(store)
            splitScreen.attachStore(store)
        }
        .sheet(isPresented: $showFirstLoadPicker) {
            CharacterSelectionModal(
                selected: session.selectedProtagonist,
                onSelect: { choice in
                    session.selectProtagonist(choice, markPickerSeen: true)
                    showFirstLoadPicker = false
                }
            )
            .interactiveDismissDisabled(!session.hasPickedCharacterOnce)
        }
        .alert(item: $session.rejectionPrompt) { prompt in
            if prompt.isDuplicateProtagonist, let conflict = prompt.conflictingProtagonist {
                return Alert(
                    title: Text(prompt.title),
                    message: Text(prompt.message),
                    primaryButton: .default(Text("Switch to \(conflict.other.displayName)")) {
                        session.selectProtagonist(conflict.other)
                        session.errorMessage = ""
                    },
                    secondaryButton: .cancel(Text("OK"))
                )
            } else {
                return Alert(
                    title: Text(prompt.title),
                    message: Text(prompt.message),
                    dismissButton: .default(Text("OK"))
                )
            }
        }
    }

    // MARK: - Split-Screen Panel (Same Mac, 2 Protagonists, Device Selection)

    private var splitScreenPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                Text("**Live Metal Split-Screen Compositor + 4PlayersCoop Host:** Splits the presented frame into two viewports (Side-by-Side or Top/Bottom) with a 2 px divider via `split-screen.h` and boots `shvi_core.dll` (`4PlayersCoop` GPL-3.0 by vyksav) for local 2-player co-op entities & controls.")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))

            SectionSurface(padding: 16) {
                HStack {
                    Label("Screen Mode", systemImage: splitScreen.layout.icon)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { splitScreen.layout },
                        set: { splitScreen.setLayout($0) }
                    )) {
                        ForEach(SplitScreenLayout.allCases) { option in
                            Label(option.label, systemImage: option.icon).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 340)

                    Button {
                        splitScreen.refreshControllers()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            splitModeCard

            HStack(alignment: .top, spacing: 14) {
                splitPlayerCard(
                    playerNumber: 1,
                    protagonist: splitScreen.p1Protagonist,
                    device: splitScreen.p1Device
                )
                splitPlayerCard(
                    playerNumber: 2,
                    protagonist: splitScreen.p2Protagonist,
                    device: splitScreen.p2Device
                )
            }

            if let error = splitScreen.validationError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
            }

            SectionSurface(padding: 16) {
                HStack {
                    splitViewportPreview
                    Spacer()
                    if splitScreen.isActive {
                        Button {
                            CoopOverlayController.shared.show(
                                modeLabel: splitScreen.layout.label,
                                p1: "\(splitScreen.p1Protagonist.displayName) · \(splitScreen.p1Device.isKeyboardMouse ? "KB+M" : "Pad")",
                                p2: "\(splitScreen.p2Protagonist.displayName) · \(splitScreen.p2Device.isKeyboardMouse ? "KB+M" : "Pad")"
                            )
                            store.launchGameWithMods(.story, allowSplitScreen: true)
                        } label: {
                            Label("Launch Game", systemImage: "gamecontroller.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        Button {
                            CoopOverlayController.shared.show(
                                modeLabel: splitScreen.layout.label,
                                p1: "\(splitScreen.p1Protagonist.displayName) · \(splitScreen.p1Device.isKeyboardMouse ? "KB+M" : "Pad")",
                                p2: "\(splitScreen.p2Protagonist.displayName) · \(splitScreen.p2Device.isKeyboardMouse ? "KB+M" : "Pad")"
                            )
                        } label: {
                            Label("Overlay", systemImage: "macwindow.on.rectangle")
                        }
                        .buttonStyle(.bordered)
                        Button(role: .destructive) {
                            CoopOverlayController.shared.hide()
                            splitScreen.stopSession()
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    } else {
                        Button {
                            splitScreen.startSession()
                        } label: {
                            Label("Start Split-Screen", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .disabled(!splitScreen.canStart)
                    }
                }
            }

            if !splitScreen.statusMessage.isEmpty {
                InlineStatusText(message: splitScreen.statusMessage)
            }

            Text("Same rules as LAN apply on this Mac: Jason & Lucia cannot be duplicated, in-game character swapping and partner-only calls/texts are locked while active, and **two Keyboard & Mouse players are blocked** because macOS provides a single cursor. Connect at least one controller (DualSense, Xbox, or MFi) for Player 2.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var splitModeCard: some View {
        SectionSurface(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Session Mode", systemImage: "folder.badge.person.crop")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    StatusBadge(text: "SP Save Backed Up", color: .green)
                }

                HStack(spacing: 8) {
                    ForEach(MultiplayerMode.allCases) { option in
                        let selected = splitScreen.mode == option
                        let title = option == .storyHostSave ? "Start Story from Current Save" : option.title
                        let summary: String = {
                            switch option {
                            case .storyStart: return "Fresh isolated split-screen Story save."
                            case .storyHostSave: return "Copies your current Story save (original backed up)."
                            case .freeRoam: return "Disables story & spawns at last safehouse."
                            }
                        }()
                        Button {
                            splitScreen.setMode(option)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title)
                                    .font(.caption.weight(selected ? .bold : .semibold))
                                    .foregroundStyle(selected ? Theme.accent : .primary)
                                Text(summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? Theme.accent.opacity(0.14) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(splitScreen.isActive)
                        .opacity(splitScreen.isActive && !selected ? 0.5 : 1)
                    }
                }

                if !splitScreen.saveStatus.isEmpty {
                    Text(splitScreen.saveStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func splitPlayerCard(playerNumber: Int, protagonist: Protagonist, device: SplitInputDevice) -> some View {
        SectionSurface(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ProtagonistPortrait(protagonist: protagonist, size: 50)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Player \(playerNumber)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(protagonist.displayName)
                            .font(.headline)
                    }
                    Spacer()
                    StatusBadge(
                        text: device.isKeyboardMouse ? "KB+M" : "Controller",
                        color: device.isKeyboardMouse ? Theme.accent : .green
                    )
                }

                Divider().opacity(0.6)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Protagonist")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(Protagonist.allCases) { char in
                            let selected = protagonist == char
                            Button {
                                splitScreen.setProtagonist(char, forPlayer: playerNumber)
                            } label: {
                                HStack(spacing: 5) {
                                    ProtagonistPortrait(protagonist: char, size: 20)
                                    Text(char.displayName)
                                        .font(.caption.weight(selected ? .semibold : .medium))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? char.accent.opacity(0.18) : Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(selected ? char.accent.opacity(0.6) : Theme.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(splitScreen.isActive)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Input Device")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { device },
                        set: { splitScreen.setDevice($0, forPlayer: playerNumber) }
                    )) {
                        ForEach(splitScreen.availableDevices) { dev in
                            Text(dev.label).tag(dev)
                        }
                    }
                    .labelsHidden()
                    .disabled(splitScreen.isActive)
                }
            }
        }
    }

    private var splitViewportPreview: some View {
        let p1Color = splitScreen.p1Protagonist.accent.opacity(0.28)
        let p2Color = splitScreen.p2Protagonist.accent.opacity(0.28)
        return Group {
            if splitScreen.layout == .sharedScreen {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [p1Color, p2Color], startPoint: .leading, endPoint: .trailing))
                    .overlay(Text("P1 \(splitScreen.p1Protagonist.displayName) + P2 \(splitScreen.p2Protagonist.displayName) · Shared").font(.system(size: 9, weight: .bold)))
            } else if splitScreen.layout == .topBottom {
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 4).fill(p1Color)
                        .overlay(Text("P1 · \(splitScreen.p1Protagonist.displayName)").font(.system(size: 9, weight: .bold)))
                    RoundedRectangle(cornerRadius: 4).fill(p2Color)
                        .overlay(Text("P2 · \(splitScreen.p2Protagonist.displayName)").font(.system(size: 9, weight: .bold)))
                }
            } else {
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 4).fill(p1Color)
                        .overlay(Text("P1 · \(splitScreen.p1Protagonist.displayName)").font(.system(size: 9, weight: .bold)))
                    RoundedRectangle(cornerRadius: 4).fill(p2Color)
                        .overlay(Text("P2 · \(splitScreen.p2Protagonist.displayName)").font(.system(size: 9, weight: .bold)))
                }
            }
        }
        .frame(width: 190, height: 64)
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    // MARK: - Mode Picker & Separated Save Card

    private var modeCard: some View {
        SectionSurface(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Session Mode", systemImage: "folder.badge.person.crop")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    StatusBadge(text: "Saves Isolated", color: .green)
                }

                HStack(spacing: 8) {
                    ForEach(MultiplayerMode.allCases) { option in
                        let selected = session.mode == option
                        Button {
                            session.setMode(option)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.title)
                                    .font(.caption.weight(selected ? .bold : .semibold))
                                    .foregroundStyle(selected ? Theme.accent : .primary)
                                Text(option.summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? Theme.accent.opacity(0.14) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(session.role == .guest)
                        .opacity(session.role == .guest && !selected ? 0.5 : 1)
                    }
                }

                if !session.separatedSaveStatus.isEmpty {
                    Text(session.separatedSaveStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Text & Voice Chat (E2E AES-256-GCM encrypted)

    private var chatAndVoiceCard: some View {
        SectionSurface(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label("Chat & Voice", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.subheadline.weight(.semibold))
                    if session.isEncrypted {
                        StatusBadge(text: "E2E AES-256-GCM", color: .green)
                    } else if session.playerCount >= 2 {
                        StatusBadge(text: "Securing...", color: .orange)
                    }
                    Spacer()
                    if session.voiceEnabled {
                        Button {
                            session.micMuted.toggle()
                        } label: {
                            Label(session.micMuted ? "Unmute" : "Mute", systemImage: session.micMuted ? "mic.slash.fill" : "mic.fill")
                        }
                        .buttonStyle(.bordered)
                        .tint(session.micMuted ? .orange : .green)
                        .controlSize(.small)
                    }
                    Button {
                        session.toggleVoiceChat()
                    } label: {
                        Label(
                            session.voiceEnabled ? "Leave Voice" : "Join Voice",
                            systemImage: session.voiceEnabled ? "phone.down.fill" : "phone.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(session.voiceEnabled ? .red : Theme.accent)
                    .controlSize(.small)
                    .disabled(session.playerCount < 2 || !session.isEncrypted)
                }

                // Live voice indicator bar (local mic RMS + remote speaking badge)
                if session.voiceEnabled {
                    HStack(spacing: 12) {
                        HStack(spacing: 6) {
                            Image(systemName: session.micMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.caption)
                                .foregroundStyle(session.micMuted ? .orange : .green)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(session.micMuted ? Color.orange.opacity(0.4) : Color.green)
                                        .frame(width: max(2, geo.size.width * CGFloat(session.localMicLevel)))
                                        .animation(.linear(duration: 0.06), value: session.localMicLevel)
                                }
                            }
                            .frame(width: 110, height: 6)
                        }

                        Divider().frame(height: 14)

                        HStack(spacing: 6) {
                            Circle()
                                .fill(session.remoteSpeaking ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 8, height: 8)
                            Text(session.remoteSpeaking ? "\(session.remoteName.isEmpty ? "Partner" : session.remoteName) speaking..." : "Listening")
                                .font(.caption2)
                                .foregroundStyle(session.remoteSpeaking ? .green : .secondary)
                        }

                        Spacer()
                        if !session.voiceStatus.isEmpty {
                            Text(session.voiceStatus)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.035)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                } else if !session.voiceStatus.isEmpty {
                    Text(session.voiceStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if session.chatMessages.isEmpty {
                                Text("Messages and voice are end-to-end encrypted with X25519 + AES-256-GCM. Say hi to your partner!")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .multilineTextAlignment(.center)
                                    .padding(.vertical, 18)
                                    .padding(.horizontal, 12)
                            } else {
                                ForEach(session.chatMessages) { msg in
                                    HStack(alignment: .bottom, spacing: 8) {
                                        if msg.isSelf { Spacer(minLength: 40) }
                                        if !msg.isSelf {
                                            ProtagonistPortrait(protagonist: msg.protagonist, size: 26)
                                        }
                                        VStack(alignment: msg.isSelf ? .trailing : .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(msg.isSelf ? "You" : msg.sender)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(msg.protagonist.accent)
                                                Text(msg.timestamp, style: .time)
                                                    .font(.caption2)
                                                    .foregroundStyle(.tertiary)
                                            }
                                            Text(msg.text)
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                                .textSelection(.enabled)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 7)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .fill(msg.isSelf ? msg.protagonist.accent.opacity(0.2) : Color.primary.opacity(0.07))
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .strokeBorder(msg.isSelf ? msg.protagonist.accent.opacity(0.35) : Theme.border, lineWidth: 0.75)
                                                )
                                        }
                                        if msg.isSelf {
                                            ProtagonistPortrait(protagonist: msg.protagonist, size: 26)
                                        }
                                        if !msg.isSelf { Spacer(minLength: 40) }
                                    }
                                    .id(msg.id)
                                }
                            }
                        }
                        .padding(10)
                    }
                    .frame(height: 170)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.03)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                    .onChange(of: session.chatMessages.count) {
                        if let last = session.chatMessages.last {
                            withAnimation(.easeOut(duration: 0.16)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField(
                        session.playerCount < 2 ? "Waiting for 2nd player to join..." : "Type an encrypted message...",
                        text: $chatDraft
                    )
                    .textFieldStyle(.roundedBorder)
                    .disabled(session.playerCount < 2 || !session.isEncrypted)
                    .onSubmit(sendCurrentChat)

                    Button("Send", action: sendCurrentChat)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(session.playerCount < 2 || !session.isEncrypted || chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func sendCurrentChat() {
        let msg = chatDraft
        chatDraft = ""
        session.sendChat(msg)
    }

    // MARK: - Character Bar

    private var characterBar: some View {
        SectionSurface(padding: 16) {
            HStack(spacing: 14) {
                ProtagonistPortrait(protagonist: session.selectedProtagonist, size: 52)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Your Character")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if session.isCharacterSwapLocked {
                            Label("Swapping disabled in session", systemImage: "lock.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    HStack(spacing: 8) {
                        Text(session.selectedProtagonist.displayName)
                            .font(.headline)
                        TextField("Player name", text: $nameDraft)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                            .disabled(session.isInSession)
                            .onSubmit { session.updatePlayerName(nameDraft) }
                            .onChange(of: nameDraft) { session.updatePlayerName(nameDraft) }
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    ForEach(Protagonist.allCases) { char in
                        let selected = session.selectedProtagonist == char
                        Button {
                            session.selectProtagonist(char)
                        } label: {
                            HStack(spacing: 6) {
                                ProtagonistPortrait(protagonist: char, size: 22)
                                Text(char.displayName)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? char.accent.opacity(0.18) : Color.primary.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(selected ? char.accent.opacity(0.6) : Theme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(session.isCharacterSwapLocked)
                        .opacity(session.isCharacterSwapLocked && !selected ? 0.45 : 1)
                    }
                }
            }
        }
    }

    // MARK: - Idle Host / Join Grid

    private var hostJoinGrid: some View {
        HStack(alignment: .top, spacing: 14) {
            SectionSurface(padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Host Local Session", systemImage: "laptopcomputer")
                            .font(.headline)
                        Spacer()
                        StatusBadge(text: "Max 2 Players", color: Theme.accent)
                    }

                    Text("Starts a local room on this Mac with a 6-letter code. Share it with 1 guest on the same Mac or Wi-Fi — no server or IP needed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                        Text("Zero servers · no raw IP shown")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("Auto port forward (UPnP) for internet", isOn: Binding(
                        get: { session.autoUPnP },
                        set: { session.setAutoUPnP($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)

                    Spacer(minLength: 4)

                    Button {
                        session.updatePlayerName(nameDraft)
                        session.startHosting()
                    } label: {
                        Label("Start Local Host", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }

            SectionSurface(padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Join With Code", systemImage: "link")
                            .font(.headline)
                        Spacer()
                        StatusBadge(text: "Direct Connect", color: .secondary)
                    }

                    Text("Enter a 6-letter room code (same Mac / Wi-Fi) or an LML-... internet code from the host. The host checks that you picked the other protagonist.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    TextField("K7P2QX or LML-...", text: $joinCodeInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .onChange(of: joinCodeInput) {
                            let up = joinCodeInput.uppercased()
                            if up != joinCodeInput { joinCodeInput = up }
                        }

                    Button {
                        session.updatePlayerName(nameDraft)
                        session.joinSession(codeInput: joinCodeInput)
                    } label: {
                        Label("Join Local Session", systemImage: "arrow.right.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(joinCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    // MARK: - Active Lobby / Play View

    private var activeSessionCard: some View {
        SectionSurface(padding: 18) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(session.phase == .activePlay ? "Active Session" : "Local Lobby")
                                .font(.headline)
                            StatusBadge(
                                text: session.role == .host ? "Host" : "Guest",
                                color: Theme.accent
                            )
                            StatusBadge(
                                text: session.phase == .activePlay ? "Active Play" : "Lobby",
                                color: session.phase == .activePlay ? .green : .orange
                            )
                        }
                        Text("Character swapping is disabled while in the lobby and during active play.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if session.role == .host && (session.phase == .lobby || session.phase == .activePlay) {
                        Button {
                            session.setActivePlay(session.phase != .activePlay)
                        } label: {
                            Label(
                                session.phase == .activePlay ? "Back to Lobby" : "Start Active Play",
                                systemImage: session.phase == .activePlay ? "pause.fill" : "flag.checkered"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(session.phase == .activePlay ? .secondary : .green)
                        .controlSize(.small)
                    }

                    Button(role: .destructive) {
                        session.stopSession()
                    } label: {
                        Label(session.role == .host ? "Stop Host" : "Leave", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // 2-player slots (Host + Guest)
                HStack(spacing: 14) {
                    if session.role == .host {
                        slotCard(
                            slotLabel: "Slot 1 · Host",
                            name: "\(session.playerName) (You)",
                            protagonist: session.selectedProtagonist,
                            connected: true
                        )
                        slotCard(
                            slotLabel: "Slot 2 · Guest",
                            name: session.remoteProtagonist != nil ? session.remoteName : "Waiting for guest...",
                            protagonist: session.remoteProtagonist,
                            connected: session.remoteProtagonist != nil
                        )
                    } else {
                        slotCard(
                            slotLabel: "Slot 1 · Host",
                            name: session.remoteProtagonist != nil ? session.remoteName : "Connecting...",
                            protagonist: session.remoteProtagonist,
                            connected: session.remoteProtagonist != nil
                        )
                        slotCard(
                            slotLabel: "Slot 2 · Guest",
                            name: "\(session.playerName) (You)",
                            protagonist: session.selectedProtagonist,
                            connected: session.phase == .lobby || session.phase == .activePlay
                        )
                    }
                }

                if session.role == .host && !session.roomCode.isEmpty {
                    Divider().opacity(0.6)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Room Codes (share with your guest)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            upnpBadge
                        }

                        codeRow(title: "Same Mac / Wi-Fi (Bonjour · no IP)", code: session.roomCode, id: "room", large: true)

                        if !session.internetJoinCode.isEmpty {
                            codeRow(title: "Internet (Auto UPnP · masked)", code: session.internetJoinCode, id: "inet", large: false)
                        } else if case let .unavailable(reason) = session.upnpState {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }

                        Toggle("Auto port forward (UPnP) for internet", isOn: Binding(
                            get: { session.autoUPnP },
                            set: { session.setAutoUPnP($0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private func slotCard(slotLabel: String, name: String, protagonist: Protagonist?, connected: Bool) -> some View {
        HStack(spacing: 12) {
            if let protagonist {
                ProtagonistPortrait(protagonist: protagonist, size: 52)
            } else {
                Image(systemName: "person.fill.questionmark")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(slotLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let protagonist {
                    StatusBadge(text: protagonist.displayName, color: protagonist.accent)
                } else {
                    StatusBadge(text: "Open", color: .secondary)
                }
            }

            Spacer()

            Circle()
                .fill(connected ? Color.green : Color.orange.opacity(0.7))
                .frame(width: 9, height: 9)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(protagonist?.accent.opacity(0.45) ?? Theme.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var upnpBadge: some View {
        switch session.upnpState {
        case .off:
            StatusBadge(text: "LAN Only", color: .secondary)
        case .mapping:
            StatusBadge(text: "Opening Port...", color: .orange)
        case .ready:
            StatusBadge(text: "Internet Ready (UPnP)", color: .green)
        case .unavailable:
            StatusBadge(text: "UPnP Unavailable", color: .orange)
        }
    }

    private func codeRow(title: String, code: String, id: String, large: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(code)
                    .font(large ? .system(.title2, design: .monospaced).weight(.bold) : .system(.callout, design: .monospaced).weight(.semibold))
                    .kerning(large ? 3 : 1)
                    .textSelection(.enabled)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                copiedLabel = id
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if copiedLabel == id { copiedLabel = "" }
                }
            } label: {
                Label(copiedLabel == id ? "Copied" : "Copy", systemImage: copiedLabel == id ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }
}

// MARK: - First-Load Character Selection Modal

private struct CharacterSelectionModal: View {
    let selected: Protagonist
    let onSelect: (Protagonist) -> Void

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text("Choose Your Protagonist")
                    .font(.title2.weight(.bold))
                Text("Pick Jason or Lucia for local 2-player multiplayer. Each player in a session must use a different character.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: 18) {
                ForEach(Protagonist.allCases) { char in
                    let isCurrent = selected == char
                    Button {
                        onSelect(char)
                    } label: {
                        VStack(spacing: 12) {
                            ProtagonistPortrait(protagonist: char, size: 170)
                            Text(char.displayName)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(isCurrent ? "Current pick" : "Select \(char.displayName)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(char.accent)
                        }
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(char.accent.opacity(isCurrent ? 0.14 : 0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(char.accent.opacity(isCurrent ? 0.8 : 0.35), lineWidth: isCurrent ? 2 : 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(28)
        .frame(width: 520)
    }
}

// MARK: - Shared Portrait Loader (reuses Resources/rpc/assets/jason.png & lucia.png)

struct ProtagonistPortrait: View {
    let protagonist: Protagonist
    let size: CGFloat

    var body: some View {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("rpc/assets/\(protagonist.assetName).png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(protagonist.accent.opacity(0.55), lineWidth: size >= 100 ? 2 : 1.5)
                )
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: size * 0.44))
                .foregroundStyle(protagonist.accent)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .fill(protagonist.accent.opacity(0.16))
                )
        }
    }
}
