import NotesCore
import AVFoundation
import Observation

/// Plays one recording at a time, straight from memory. Nothing decrypted is written to disk.
@MainActor @Observable
final class VoicePlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var current: Archive.MemoVersion?
    private(set) var isPlaying = false
    private(set) var isLoading = false
    /// Set if this Mac cannot play the current one.
    private(set) var isUnplayable = false
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(_ v: Archive.MemoVersion, _ media: MediaReader?) async {
        if current?.sha256 == v.sha256, let player {
            if player.isPlaying { player.pause(); isPlaying = false } else { isPlaying = player.play() }
            return
        }
        stop()
        guard let sha = v.sha256 else { return }
        (current, isLoading) = (v, true)
        let data = await media?.audio(sha, size: v.size)
        guard current == v else { return }
        isLoading = false
        guard let data, let p = try? AVAudioPlayer(data: data) else { isUnplayable = true; return }
        p.delegate = self
        player = p
        isPlaying = p.play()
    }

    func isCurrent(_ v: Archive.MemoVersion) -> Bool { current != nil && current?.sha256 == v.sha256 }
    var length: Double { player?.duration ?? 0 }
    var position: Double {
        get { player?.currentTime ?? 0 }
        set { player?.currentTime = min(max(newValue, 0), length) }
    }

    func stop() {
        player?.stop()
        (player, current, isPlaying, isLoading, isUnplayable) = (nil, nil, false, false, false)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { Task { @MainActor in self.isPlaying = false } }
}
