import Foundation

enum PomodoroTransition: Equatable, Sendable {
    case workCompleted(nextPhase: PomodoroPhase, autoStarted: Bool, nextMinutes: Int)
    case breakCompleted(wasLongBreak: Bool, autoStarted: Bool, nextMinutes: Int)

    var message: String {
        switch self {
        case .workCompleted(let nextPhase, let autoStarted, let minutes):
            if nextPhase == .longBreak {
                return autoStarted
                    ? String(localized: "Focus cycle complete — \(minutes) min long break started")
                    : String(localized: "Focus cycle complete — ready for a \(minutes) min long break")
            }
            return autoStarted
                ? String(localized: "Focus session complete — \(minutes) min break started")
                : String(localized: "Focus session complete — ready for a \(minutes) min break")
        case .breakCompleted(_, let autoStarted, let minutes):
            return autoStarted
                ? String(localized: "Break is over — \(minutes) min focus session started")
                : String(localized: "Break is over — ready for a \(minutes) min focus session")
        }
    }
}
