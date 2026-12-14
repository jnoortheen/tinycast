import AppKit
import AVFoundation

@MainActor
final class PomodoroSoundRunner {
    @MainActor protocol Player: AnyObject {
        @discardableResult func prepareToPlay() -> Bool
        @discardableResult func play() -> Bool
        func stop()
    }

    static let defaultSoundURL = URL(filePath: "/System/Library/Sounds/Glass.aiff")

    private let makePlayer: @MainActor () -> (any Player)?
    private let fallbackPlay: @MainActor () -> Void
    private var activePlayer: (any Player)?

    init(
        soundURL: URL = defaultSoundURL,
        soundName: NSSound.Name = "Glass"
    ) {
        var activeFallbackSound: NSSound?
        makePlayer = { try? AVAudioPlayer(contentsOf: soundURL) }
        fallbackPlay = {
            activeFallbackSound?.stop()
            let sound = NSSound(contentsOf: soundURL, byReference: false) ?? NSSound(named: soundName)
            activeFallbackSound = sound
            if sound?.play() != true {
                NSSound.beep()
            }
        }
    }

    init(
        makePlayer: @escaping @MainActor () -> (any Player)?,
        fallbackPlay: @escaping @MainActor () -> Void = {}
    ) {
        self.makePlayer = makePlayer
        self.fallbackPlay = fallbackPlay
    }

    init(play: @escaping @MainActor () -> Void) {
        makePlayer = { nil }
        fallbackPlay = play
    }

    func playCompletion() {
        activePlayer?.stop()
        activePlayer = nil
        // Fresh player per chime so audio output device changes never leave a stale sink.
        if let player = makePlayer() {
            player.prepareToPlay()
            if player.play() {
                activePlayer = player
                return
            }
        }
        fallbackPlay()
    }
}

extension AVAudioPlayer: PomodoroSoundRunner.Player {}
