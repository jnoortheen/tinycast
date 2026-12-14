import AppKit

@MainActor
final class PomodoroSoundRunner {
    private let playSound: @MainActor () -> Void

    init(
        soundName: NSSound.Name = "Glass",
        load: (NSSound.Name) -> NSSound? = { NSSound(named: $0) }
    ) {
        let sound = load(soundName)
        playSound = {
            sound?.stop()
            sound?.play()
        }
    }

    init(play: @escaping @MainActor () -> Void) {
        playSound = play
    }

    func playCompletion() {
        playSound()
    }
}
