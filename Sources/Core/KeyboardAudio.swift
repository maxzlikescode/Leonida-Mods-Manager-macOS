import AppKit
import AVFoundation
import Foundation

/// Preloaded pool of mechanical click WAV samples sliced from the user's recording.
/// Plays immediately with slight round-robin variation and caps overlapping voices
/// so fast clicking stays crisp instead of muddy.
@MainActor
final class KeyboardAudioPlayer {
    static let shared = KeyboardAudioPlayer()

    private var players: [AVAudioPlayer] = []
    private var nextIndex = 0
    private var lastPlayedAt: TimeInterval = 0
    private var isMuted = false

    private init() {
        loadSamples()
    }

    private func loadSamples() {
        guard let resURL = Bundle.main.resourceURL else { return }
        let dir = resURL.appendingPathComponent("keyboard/audio", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        let wavs = files
            .filter { $0.pathExtension.lowercased() == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for url in wavs {
            if let player = try? AVAudioPlayer(contentsOf: url) {
                player.prepareToPlay()
                player.volume = 0.85
                players.append(player)
            }
        }
    }

    func playClick() {
        guard !isMuted else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Prevent harsh audio stacking on ultra-fast spam
        guard now - lastPlayedAt >= 0.025 else { return }
        lastPlayedAt = now

        guard !players.isEmpty else {
            // Graceful fallback when bundled samples are missing
            NSSound.beep()
            return
        }
        let player = players[nextIndex % players.count]
        nextIndex = (nextIndex + 1) % players.count
        if player.isPlaying {
            player.stop()
        }
        player.currentTime = 0
        player.volume = Float.random(in: 0.62...0.80)
        player.enableRate = true
        player.rate = Float.random(in: 0.96...1.04)
        player.play()
    }
}
