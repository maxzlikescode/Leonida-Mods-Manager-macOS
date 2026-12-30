import SwiftUI

struct GameRadioWheel: View {
    @ObservedObject var radio: RadioController
    var compact: Bool = false

    @State private var hoveredStation: RadioStation?

    private var wheelSize: CGFloat { compact ? 250 : 320 }
    private var innerRadius: CGFloat { wheelSize * 0.27 }
    private var outerRadius: CGFloat { wheelSize * 0.48 }
    private let stations = RadioStation.allCases

    var body: some View {
        ZStack {
            // Subtle dark radial vignette ring
            Circle()
                .fill(Color.black.opacity(0.68))
                .frame(width: wheelSize + 18, height: wheelSize + 18)
                .shadow(color: .black.opacity(0.45), radius: 18)

            // Radial station slices
            ForEach(Array(stations.enumerated()), id: \.element.id) { idx, station in
                let sliceAngle = 360.0 / Double(stations.count)
                let startDeg = -90.0 - sliceAngle / 2.0 + Double(idx) * sliceAngle
                let endDeg = startDeg + sliceAngle
                let isSelected = radio.activeStation == station
                let isHovered = hoveredStation == station
                let midRad = ((startDeg + endDeg) / 2.0) * .pi / 180.0
                let labelR = (innerRadius + outerRadius) / 2.0

                WheelSliceShape(
                    startAngle: .degrees(startDeg + 2.5),
                    endAngle: .degrees(endDeg - 2.5),
                    innerRadius: innerRadius,
                    outerRadius: isSelected ? outerRadius + 6 : (isHovered ? outerRadius + 3 : outerRadius)
                )
                .fill(
                    isSelected
                        ? station.tint.opacity(0.92)
                        : (isHovered ? station.tint.opacity(0.48) : Color.white.opacity(0.10))
                )
                .overlay(
                    WheelSliceShape(
                        startAngle: .degrees(startDeg + 2.5),
                        endAngle: .degrees(endDeg - 2.5),
                        innerRadius: innerRadius,
                        outerRadius: isSelected ? outerRadius + 6 : (isHovered ? outerRadius + 3 : outerRadius)
                    )
                    .stroke(isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.18), lineWidth: isSelected ? 2 : 1)
                )
                .contentShape(
                    WheelSliceShape(
                        startAngle: .degrees(startDeg + 2.5),
                        endAngle: .degrees(endDeg - 2.5),
                        innerRadius: innerRadius,
                        outerRadius: outerRadius + 8
                    )
                )
                .onHover { hovering in
                    hoveredStation = hovering ? station : (hoveredStation == station ? nil : hoveredStation)
                }
                .onTapGesture {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                        radio.selectStation(station)
                    }
                }

                // Icon + label on slice
                VStack(spacing: compact ? 3 : 5) {
                    Image(systemName: station.icon)
                        .font(.system(size: compact ? 20 : 24, weight: .semibold))
                    Text(station.shortName)
                        .font(.system(size: compact ? 10 : 12, weight: .bold))
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 3)
                .position(
                    x: (wheelSize + 18) / 2 + CGFloat(cos(midRad)) * labelR,
                    y: (wheelSize + 18) / 2 + CGFloat(sin(midRad)) * labelR
                )
                .allowsHitTesting(false)
            }

            // Center hub (Current station / track readout)
            Circle()
                .fill(Color(red: 0.07, green: 0.08, blue: 0.11).opacity(0.96))
                .frame(width: innerRadius * 1.92, height: innerRadius * 1.92)
                .overlay(
                    Circle().stroke(radio.activeStation.tint.opacity(0.85), lineWidth: 2.5)
                )

            VStack(spacing: compact ? 3 : 5) {
                let shown = hoveredStation ?? radio.activeStation
                Text(shown.rawValue.uppercased())
                    .font(.system(size: compact ? 9 : 10, weight: .heavy))
                    .foregroundStyle(shown.tint)
                    .tracking(0.8)
                Text(radio.trackTitle)
                    .font(.system(size: compact ? 11 : 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: innerRadius * 1.55)
                Text(radio.artistName)
                    .font(.system(size: compact ? 9 : 10))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .frame(maxWidth: innerRadius * 1.45)

                Button {
                    radio.togglePlayPause()
                } label: {
                    Image(systemName: radio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: compact ? 12 : 14, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(Circle().fill(radio.activeStation.tint.opacity(0.9)))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .frame(width: wheelSize + 18, height: wheelSize + 18)
    }
}

struct WheelSliceShape: Shape {
    var startAngle: Angle
    var endAngle: Angle
    var innerRadius: CGFloat
    var outerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.addArc(center: center, radius: outerRadius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        p.addArc(center: center, radius: innerRadius, startAngle: endAngle, endAngle: startAngle, clockwise: true)
        p.closeSubpath()
        return p
    }
}

enum RadioPageMode: String, CaseIterable, Identifiable {
    case wheel = "Wheel"
    case youtubeMusic = "YouTube Music"
    case spotify = "Spotify"
    var id: String { rawValue }
}

struct RadioPageView: View {
    @ObservedObject var radio: RadioController
    var onPopOut: (() -> Void)? = nil

    @State private var mode: RadioPageMode = .wheel
    @StateObject private var ytWeb = RadioWebModel()
    @StateObject private var spWeb = RadioWebModel()

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Custom Radio")
                        .font(.title2.weight(.semibold))
                    Text("Radio wheel + embedded YouTube Music & Spotify browsers.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $mode) {
                    ForEach(RadioPageMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)

                if let onPopOut {
                    Button {
                        onPopOut()
                    } label: {
                        Label("Pop Out", systemImage: "macwindow.on.rectangle")
                    }
                    .controlSize(.small)
                }
            }

            // Keep web views mounted in a ZStack so music playback does not stop when switching modes.
            ZStack {
                wheelContent
                    .opacity(mode == .wheel ? 1 : 0)
                    .allowsHitTesting(mode == .wheel)

                RadioBrowserContainer(
                    webModel: ytWeb,
                    serviceName: "YouTube Music",
                    homeURL: "https://music.youtube.com",
                    tint: RadioStation.youtubeMusic.tint
                )
                .opacity(mode == .youtubeMusic ? 1 : 0)
                .allowsHitTesting(mode == .youtubeMusic)

                RadioBrowserContainer(
                    webModel: spWeb,
                    serviceName: "Spotify",
                    homeURL: "https://open.spotify.com",
                    tint: RadioStation.spotify.tint,
                    drmNote: "Browsing & playlists work here directly. Spotify Web Player uses Widevine DRM which macOS WKWebView does not bundle — for playback, use the Spotify desktop app controlled by the Wheel."
                )
                .opacity(mode == .spotify ? 1 : 0)
                .allowsHitTesting(mode == .spotify)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
        .onAppear { radio.startPolling() }
    }

    private var wheelContent: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 4)

            GameRadioWheel(radio: radio, compact: false)

            // Playback controls & volume bar (WaveStar / GTA6-Custom-Radio parity)
            HStack(spacing: 12) {
                Button { radio.previousSource() } label: {
                    Image(systemName: "backward.end.alt.fill").font(.callout)
                }
                .buttonStyle(.plain)
                .help("Previous source (,)")

                Button { radio.seekBackward() } label: {
                    Image(systemName: "gobackward.5").font(.callout)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation == .off)
                .help("Rewind \(Int(radio.scrubStepSeconds))s (U / L2 / LT)")

                Button { radio.previousTrack() } label: {
                    Image(systemName: "backward.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation == .off)
                .help("Previous song (- / View / Create)")

                Button { radio.togglePlayPause() } label: {
                    Image(systemName: radio.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(radio.activeStation.tint)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation == .off)
                .help("Play / Pause (P / Hold R3)")

                Button { radio.nextTrack() } label: {
                    Image(systemName: "forward.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation == .off)
                .help("Next song (= / Menu / Options)")

                Button { radio.seekForward() } label: {
                    Image(systemName: "goforward.5").font(.callout)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation == .off)
                .help("Fast-forward \(Int(radio.scrubStepSeconds))s (O / R2 / RT)")

                Button { radio.nextSource() } label: {
                    Image(systemName: "forward.end.alt.fill").font(.callout)
                }
                .buttonStyle(.plain)
                .help("Next source (.)")

                Divider().frame(height: 20)

                Button { radio.toggleRepeat() } label: {
                    Image(systemName: radio.repeatEnabled ? "repeat.1.circle.fill" : "repeat")
                        .foregroundStyle(radio.repeatEnabled ? radio.activeStation.tint : .secondary)
                }
                .buttonStyle(.plain)
                .help("Repeat song ([ / Hold X / Square)")

                Button { radio.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .foregroundStyle(radio.shuffleEnabled ? radio.activeStation.tint : .secondary)
                }
                .buttonStyle(.plain)
                .help("Shuffle")

                Divider().frame(height: 20)

                Button { radio.volumeDown() } label: {
                    Image(systemName: "speaker.minus.fill").font(.caption)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation != .spotify && radio.activeStation != .appleMusic)
                .help("Volume Down (9 / B / Circle)")

                Slider(
                    value: Binding(
                        get: { radio.volume },
                        set: { radio.setVolume($0) }
                    ),
                    in: 0...100
                )
                .frame(width: 110)
                .disabled(radio.activeStation != .spotify && radio.activeStation != .appleMusic)

                Button { radio.volumeUp() } label: {
                    Image(systemName: "speaker.plus.fill").font(.caption)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation != .spotify && radio.activeStation != .appleMusic)
                .help("Volume Up (0 / Y / Triangle)")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

            // Controls preset & shortcut legend (mirrors GTA6-Custom-Radio layout)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Controls Preset")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { radio.controlsPreset },
                        set: { radio.setControlsPreset($0) }
                    )) {
                        ForEach(RadioControlsPreset.allCases) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 310)
                }

                HStack(spacing: 12) {
                    controlChip("Songs", hint: chipHint(xbox: "Tap Menu/View", ps: "Tap Opt/Create", kb: "= / -"))
                    controlChip("Source", hint: chipHint(xbox: "Hold Menu/View \(Int(radio.sourceHoldSeconds))s", ps: "Hold Opt/Create \(Int(radio.sourceHoldSeconds))s", kb: ". / ,"))
                    controlChip("Play/Pause", hint: chipHint(xbox: "Hold RS \(Int(radio.pauseHoldSeconds))s", ps: "Hold R3 \(Int(radio.pauseHoldSeconds))s", kb: "P"))
                    controlChip("Repeat", hint: chipHint(xbox: "Hold X \(Int(radio.repeatHoldSeconds))s", ps: "Hold □ \(Int(radio.repeatHoldSeconds))s", kb: "["))
                    controlChip("Volume", hint: chipHint(xbox: "Y / B", ps: "△ / ○", kb: "0 / 9"))
                    controlChip("Seek ±\(Int(radio.scrubStepSeconds))s", hint: chipHint(xbox: "RT / LT", ps: "R2 / L2", kb: "O / U"))
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

            HStack(spacing: 10) {
                Button("Browse YouTube Music") { mode = .youtubeMusic }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Browse Spotify") { mode = .spotify }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.blue)
                Text("Tip: Turn Radio Volume to 0 in the game’s audio settings. YouTube Music plays straight inside the embedded browser above; Spotify desktop syncs through the Wheel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private func chipHint(xbox: String, ps: String, kb: String) -> String {
        switch radio.controlsPreset {
        case .xbox: return xbox
        case .dualsense: return ps
        case .keyboard: return kb
        case .auto, .custom: return "\(kb) · \(xbox)"
        }
    }

    private func controlChip(_ title: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
            Text(hint)
                .font(.system(size: 10, design: .monospaced).weight(.semibold))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.045)))
    }
}

struct FloatingRadioWheelView: View {
    @ObservedObject var radio: RadioController

    var body: some View {
        VStack(spacing: 10) {
            GameRadioWheel(radio: radio, compact: true)
            HStack(spacing: 16) {
                Button { radio.previousTrack() } label: {
                    Image(systemName: "backward.fill")
                }
                .buttonStyle(.plain)
                Button { radio.togglePlayPause() } label: {
                    Image(systemName: radio.isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.plain)
                Button { radio.nextTrack() } label: {
                    Image(systemName: "forward.fill")
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.black.opacity(0.75)))
        }
        .padding(14)
        .background(Color(red: 0.05, green: 0.06, blue: 0.09))
        .onAppear { radio.startPolling() }
    }
}
