import Foundation

@MainActor
@Observable
final class PomodoroSession {
    var state = PomodoroTimerState()
    var now = Date()

    var remaining: TimeInterval { state.remaining(at: now) }

    var formattedRemaining: String { PomodoroFormat.countdown(remaining) }

    var progress: Double { state.progress(at: now) }
}
