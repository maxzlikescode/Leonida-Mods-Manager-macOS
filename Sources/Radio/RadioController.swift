import AppKit
import Foundation
import SwiftUI

enum RadioControlsPreset: String, CaseIterable, Identifiable {
    case auto = "auto"
    case xbox = "xbox"
    case dualsense = "dualsense"
    case keyboard = "keyboard"
    case custom = "custom"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Auto"
        case .xbox: return "Xbox"
        case .dualsense: return "DualSense"
        case .keyboard: return "Keyboard"
        case .custom: return "Custom"
        }
    }
}

enum RadioStation: String, CaseIterable, Identifiable {
    case spotify = "Spotify"
    case youtubeMusic = "YouTube Music"
    case appleMusic = "Apple Music"
    case off = "Radio Off"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .spotify: return "Spotify"
        case .youtubeMusic: return "YT Music"
        case .appleMusic: return "Music"
        case .off: return "Off"
        }
    }

    var tagline: String {
        switch self {
        case .spotify: return "Desktop App · Live Sync"
        case .youtubeMusic: return "Browser Tab · Web Radio"
        case .appleMusic: return "Apple Music · Live Sync"
        case .off: return "Silence All Radio"
        }
    }

    var icon: String {
        switch self {
        case .spotify: return "dot.radiowaves.left.and.right"
        case .youtubeMusic: return "play.circle.fill"
        case .appleMusic: return "music.note"
        case .off: return "speaker.slash.fill"
        }
    }

    var tint: Color {
        switch self {
        case .spotify: return Color(red: 0.12, green: 0.84, blue: 0.38)
        case .youtubeMusic: return Color(red: 1.00, green: 0.22, blue: 0.24)
        case .appleMusic: return Color(red: 0.98, green: 0.26, blue: 0.45)
        case .off: return Color(red: 0.45, green: 0.48, blue: 0.56)
        }
    }
}

private struct NowPlayingSnapshot: Sendable {
    var station: RadioStation?
    var track: String = ""
    var artist: String = ""
    var isPlaying: Bool = false
    var volume: Double = 70
}

@MainActor
final class RadioController: ObservableObject {
    @Published var activeStation: RadioStation = .off
    @Published var trackTitle: String = "Nothing Playing"
    @Published var artistName: String = "Pick a station on the wheel"
    @Published var isPlaying: Bool = false
    @Published var volume: Double = 70
    @Published var statusNote: String = ""
    @Published var spotifyInstalled: Bool = false
    @Published var musicInstalled: Bool = false

    // GTA6-Custom-Radio style controls preset & playback modifiers
    @Published var controlsPreset: RadioControlsPreset = .auto
    @Published var repeatEnabled: Bool = false
    @Published var shuffleEnabled: Bool = true
    @Published var scrubStepSeconds: Double = 5
    @Published var volumeStep: Double = 5
    @Published var pauseHoldSeconds: Double = 2
    @Published var repeatHoldSeconds: Double = 2
    @Published var sourceHoldSeconds: Double = 4

    private var timer: Timer?
    private var isPolling = false

    init() {
        spotifyInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
        musicInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") != nil
        if let raw = UserDefaults.standard.string(forKey: "radioControlsPreset"),
           let preset = RadioControlsPreset(rawValue: raw) {
            controlsPreset = preset
        }
        if UserDefaults.standard.object(forKey: "radioScrubStep") != nil {
            scrubStepSeconds = max(1, min(20, UserDefaults.standard.double(forKey: "radioScrubStep")))
        }
        if UserDefaults.standard.object(forKey: "radioVolumeStep") != nil {
            volumeStep = max(1, min(10, UserDefaults.standard.double(forKey: "radioVolumeStep")))
        }
    }

    func setControlsPreset(_ preset: RadioControlsPreset) {
        controlsPreset = preset
        UserDefaults.standard.set(preset.rawValue, forKey: "radioControlsPreset")
        statusNote = "Controls preset set to \(preset.label)."
    }

    func nextSource() {
        let all = RadioStation.allCases
        guard let idx = all.firstIndex(of: activeStation) else {
            selectStation(.spotify)
            return
        }
        selectStation(all[(idx + 1) % all.count])
    }

    func previousSource() {
        let all = RadioStation.allCases
        guard let idx = all.firstIndex(of: activeStation) else {
            selectStation(.spotify)
            return
        }
        selectStation(all[(idx - 1 + all.count) % all.count])
    }

    func toggleRepeat() {
        repeatEnabled.toggle()
        let on = repeatEnabled
        let station = activeStation
        statusNote = on ? "Repeat song: ON" : "Repeat song: OFF"
        Task.detached(priority: .userInitiated) {
            switch station {
            case .spotify:
                _ = Self.runAppleScript("if application \"Spotify\" is running then tell application \"Spotify\" to set repeating to \(on)")
            case .appleMusic:
                let mode = on ? "one" : "off"
                _ = Self.runAppleScript("if application \"Music\" is running then tell application \"Music\" to set song repeat to \(mode)")
            default:
                break
            }
        }
    }

    func toggleShuffle() {
        shuffleEnabled.toggle()
        let on = shuffleEnabled
        let station = activeStation
        statusNote = on ? "Shuffle: ON" : "Shuffle: OFF"
        Task.detached(priority: .userInitiated) {
            switch station {
            case .spotify:
                _ = Self.runAppleScript("if application \"Spotify\" is running then tell application \"Spotify\" to set shuffling to \(on)")
            case .appleMusic:
                _ = Self.runAppleScript("if application \"Music\" is running then tell application \"Music\" to set shuffle enabled to \(on)")
            default:
                break
            }
        }
    }

    func seek(by seconds: Double) {
        let delta = seconds
        let station = activeStation
        statusNote = delta >= 0 ? "Seek +\(Int(delta))s" : "Seek \(Int(delta))s"
        Task.detached(priority: .userInitiated) {
            switch station {
            case .spotify:
                _ = Self.runAppleScript("""
                    if application "Spotify" is running then
                        tell application "Spotify"
                            set p to player position + (\(delta))
                            if p < 0 then set p to 0
                            set player position to p
                        end tell
                    end if
                """)
            case .appleMusic:
                _ = Self.runAppleScript("""
                    if application "Music" is running then
                        tell application "Music"
                            set p to player position + (\(delta))
                            if p < 0 then set p to 0
                            set player position to p
                        end tell
                    end if
                """)
            default:
                break
            }
        }
    }

    func seekForward() { seek(by: scrubStepSeconds) }
    func seekBackward() { seek(by: -scrubStepSeconds) }
    func volumeUp() { setVolume(volume + volumeStep) }
    func volumeDown() { setVolume(volume - volumeStep) }

    /// Handles the GTA6-Custom-Radio keyboard preset bindings (`=`, `-`, `.`, `,`, `P`, `[`, `0`, `9`, `O`, `U`).
    func handleKeyCommand(_ key: String) -> Bool {
        guard controlsPreset == .keyboard || controlsPreset == .auto || controlsPreset == .custom else {
            return false
        }
        switch key.lowercased() {
        case "=": nextTrack(); return true
        case "-": previousTrack(); return true
        case ".": nextSource(); return true
        case ",": previousSource(); return true
        case "p": togglePlayPause(); return true
        case "[": toggleRepeat(); return true
        case "0": volumeUp(); return true
        case "9": volumeDown(); return true
        case "o": seekForward(); return true
        case "u": seekBackward(); return true
        default: return false
        }
    }

    func startPolling() {
        guard timer == nil else { return }
        pollNowPlaying()
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollNowPlaying()
            }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func selectStation(_ station: RadioStation) {
        let previous = activeStation
        activeStation = station

        Task.detached(priority: .userInitiated) {
            if previous != station {
                if previous == .spotify {
                    _ = Self.runAppleScript("if application \"Spotify\" is running then tell application \"Spotify\" to pause")
                } else if previous == .appleMusic {
                    _ = Self.runAppleScript("if application \"Music\" is running then tell application \"Music\" to pause")
                }
            }

            switch station {
            case .off:
                _ = Self.runAppleScript("if application \"Spotify\" is running then tell application \"Spotify\" to pause")
                _ = Self.runAppleScript("if application \"Music\" is running then tell application \"Music\" to pause")
                await MainActor.run {
                    self.isPlaying = false
                    self.trackTitle = "Radio Off"
                    self.artistName = "Default silence"
                    self.statusNote = "Paused Spotify & Apple Music."
                }

            case .spotify:
                let ok = Self.runAppleScript("""
                    if application "Spotify" is running then
                        tell application "Spotify" to play
                        return "ok"
                    else
                        return "closed"
                    end if
                """)
                if ok == "closed" {
                    await MainActor.run {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") {
                            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                            self.statusNote = "Launching Spotify…"
                        } else {
                            self.statusNote = "Spotify app not found — install Spotify desktop or open open.spotify.com."
                            if let web = URL(string: "https://open.spotify.com") {
                                NSWorkspace.shared.open(web)
                            }
                        }
                    }
                } else {
                    await MainActor.run { self.statusNote = "Switched radio to Spotify." }
                }

            case .appleMusic:
                let ok = Self.runAppleScript("""
                    if application "Music" is running then
                        tell application "Music" to play
                        return "ok"
                    else
                        return "closed"
                    end if
                """)
                if ok == "closed" {
                    await MainActor.run {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
                            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                            self.statusNote = "Launching Apple Music…"
                        }
                    }
                } else {
                    await MainActor.run { self.statusNote = "Switched radio to Apple Music." }
                }

            case .youtubeMusic:
                let found = Self.focusYouTubeMusicTab()
                if !found {
                    await MainActor.run {
                        if let url = URL(string: "https://music.youtube.com") {
                            NSWorkspace.shared.open(url)
                        }
                        self.statusNote = "Opened YouTube Music in your browser."
                    }
                } else {
                    await MainActor.run {
                        self.statusNote = "Switched to your YouTube Music tab."
                    }
                }
            }
            await MainActor.run { self.pollNowPlaying() }
        }
    }

    func togglePlayPause() {
        let station = activeStation
        Task.detached(priority: .userInitiated) {
            switch station {
            case .spotify:
                _ = Self.runAppleScript("if application \"Spotify\" is running then tell application \"Spotify\" to playpause")
            case .appleMusic:
                _ = Self.runAppleScript("if application \"Music\" is running then tell application \"Music\" to playpause")
            case .youtubeMusic:
                _ = Self.runAppleScript("if application \"Google Chrome\" is running then tell application \"Google Chrome\" to activate")
                await MainActor.run {
                    self.statusNote = "Use media Play/Pause key or Space in YouTube Music."
                }
            case .off:
                break
            }
            await MainActor.run { self.pollNowPlaying() }
        }
    }

    func nextTrack() {
        let station = activeStation
        Task.detached(priority: .userInitiated) {
            switch station {
            case .spotify:
                _ = Self.runAppleScript("if application \"Spotify\" is running then tell application \"Spotify\" to next track")
            case .appleMusic:
                _ = Self.runAppleScript("if application \"Music\" is running then tell application \"Music\" to next track")
            case .youtubeMusic:
                await MainActor.run { self.statusNote = "Use your Mac’s Next media key (F9/▶▶) for YouTube Music." }
            case .off:
                break
            }
            await MainActor.run { self.pollNowPlaying() }
        }
    }

    func previousTrack() {
        let station = activeStation
        Task.detached(priority: .userInitiated) {
            switch station {
            case .spotify:
                _ = Self.runAppleScript("if application \"Spotify\" is running then tell application \"Spotify\" to previous track")
            case .appleMusic:
                _ = Self.runAppleScript("if application \"Music\" is running then tell application \"Music\" to previous track")
            case .youtubeMusic:
                await MainActor.run { self.statusNote = "Use your Mac’s Prev media key (F7/◀◀) for YouTube Music." }
            case .off:
                break
            }
            await MainActor.run { self.pollNowPlaying() }
        }
    }

    func setVolume(_ value: Double) {
        let clamped = Int(max(0, min(100, value.rounded())))
        volume = Double(clamped)
        let station = activeStation
        Task.detached(priority: .userInitiated) {
            switch station {
            case .spotify:
                _ = Self.runAppleScript("if application \"Spotify\" is running then tell application \"Spotify\" to set sound volume to \(clamped)")
            case .appleMusic:
                _ = Self.runAppleScript("if application \"Music\" is running then tell application \"Music\" to set sound volume to \(clamped)")
            default:
                break
            }
        }
    }

    func pollNowPlaying() {
        guard !isPolling else { return }
        isPolling = true
        let preferred = activeStation
        Task.detached(priority: .utility) {
            let snap = Self.fetchSnapshot(preferred: preferred)
            await MainActor.run {
                self.isPolling = false
                if let st = snap.station {
                    self.activeStation = st
                    self.trackTitle = snap.track.isEmpty ? st.rawValue : snap.track
                    self.artistName = snap.artist.isEmpty ? st.tagline : snap.artist
                    self.isPlaying = snap.isPlaying
                    if st == .spotify || st == .appleMusic {
                        self.volume = snap.volume
                    }
                } else if self.activeStation == .off {
                    self.trackTitle = "Radio Off"
                    self.artistName = "Pick a station on the wheel"
                    self.isPlaying = false
                }
            }
        }
    }

    private nonisolated static func fetchSnapshot(preferred: RadioStation) -> NowPlayingSnapshot {
        // 1. Check Spotify
        if let line = runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify"
                    set st to player state as string
                    set v to sound volume as string
                    if st is "playing" or st is "paused" then
                        return st & "|||" & (name of current track) & "|||" & (artist of current track) & "|||" & v
                    end if
                end tell
            end if
            return ""
        """), !line.isEmpty {
            let parts = line.components(separatedBy: "|||")
            if parts.count >= 4 {
                let playing = parts[0] == "playing"
                if playing || preferred == .spotify {
                    return NowPlayingSnapshot(
                        station: .spotify,
                        track: parts[1],
                        artist: parts[2],
                        isPlaying: playing,
                        volume: Double(parts[3]) ?? 70
                    )
                }
            }
        }

        // 2. Check Apple Music
        if let line = runAppleScript("""
            if application "Music" is running then
                tell application "Music"
                    set st to player state as string
                    set v to sound volume as string
                    if st is "playing" or st is "paused" then
                        return st & "|||" & (name of current track) & "|||" & (artist of current track) & "|||" & v
                    end if
                end tell
            end if
            return ""
        """), !line.isEmpty {
            let parts = line.components(separatedBy: "|||")
            if parts.count >= 4 {
                let playing = parts[0] == "playing"
                if playing || preferred == .appleMusic {
                    return NowPlayingSnapshot(
                        station: .appleMusic,
                        track: parts[1],
                        artist: parts[2],
                        isPlaying: playing,
                        volume: Double(parts[3]) ?? 70
                    )
                }
            }
        }

        // 3. Check YouTube Music browser tab
        if let ytTitle = findYouTubeMusicTitle(), !ytTitle.isEmpty {
            if preferred == .youtubeMusic || ytTitle != "YouTube Music" {
                let cleaned = ytTitle.replacingOccurrences(of: " - YouTube Music", with: "")
                return NowPlayingSnapshot(
                    station: .youtubeMusic,
                    track: cleaned,
                    artist: "YouTube Music Tab",
                    isPlaying: true,
                    volume: 70
                )
            }
        }

        return NowPlayingSnapshot(station: nil)
    }

    private nonisolated static func focusYouTubeMusicTab() -> Bool {
        for appName in ["Google Chrome", "Brave Browser", "Arc"] {
            let res = runAppleScript("""
                if application "\(appName)" is running then
                    tell application "\(appName)"
                        set winIdx to 1
                        repeat with w in windows
                            set tabIdx to 1
                            repeat with t in tabs of w
                                if URL of t contains "music.youtube.com" then
                                    set active tab index of w to tabIdx
                                    set index of w to 1
                                    activate
                                    return "found"
                                end if
                                set tabIdx to tabIdx + 1
                            end repeat
                            set winIdx to winIdx + 1
                        end repeat
                    end tell
                end if
                return ""
            """)
            if res == "found" { return true }
        }
        return false
    }

    private nonisolated static func findYouTubeMusicTitle() -> String? {
        for appName in ["Google Chrome", "Brave Browser", "Arc"] {
            if let title = runAppleScript("""
                if application "\(appName)" is running then
                    tell application "\(appName)"
                        repeat with w in windows
                            repeat with t in tabs of w
                                if URL of t contains "music.youtube.com" then
                                    return title of t
                                end if
                            end repeat
                        end repeat
                    end tell
                end if
                return ""
            """), !title.isEmpty {
                return title
            }
        }
        return nil
    }

    private nonisolated static func runAppleScript(_ script: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}
