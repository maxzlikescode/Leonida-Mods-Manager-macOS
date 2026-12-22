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

            // Playback controls & volume bar
            HStack(spacing: 14) {
                Button { radio.previousTrack() } label: {
                    Image(systemName: "backward.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation == .off)

                Button { radio.togglePlayPause() } label: {
                    Image(systemName: radio.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(radio.activeStation.tint)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation == .off)

                Button { radio.nextTrack() } label: {
                    Image(systemName: "forward.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(radio.activeStation == .off)

                Divider().frame(height: 20)

                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { radio.volume },
                        set: { radio.setVolume($0) }
                    ),
                    in: 0...100
                )
                .frame(width: 150)
                .disabled(radio.activeStation != .spotify && radio.activeStation != .appleMusic)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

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
