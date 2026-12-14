import Foundation

enum PomodoroFormat {
    static func countdown(_ remaining: TimeInterval) -> String {
        let totalSeconds = max(0, Int(ceil(remaining)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func sessionSummary(
        state: PomodoroTimerState, configuration: PomodoroConfiguration
    ) -> String {
        let current = state.currentSessionNumber(configuration: configuration)
        let total = configuration.sessionsBeforeLongBreak
        return String(localized: "Session \(current) of \(total)")
    }
}
