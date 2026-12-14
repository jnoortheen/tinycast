import Foundation

enum PomodoroTransition: Equatable, Sendable {
    case workCompleted(nextPhase: PomodoroPhase, autoStarted: Bool, nextMinutes: Int)
    case breakCompleted(wasLongBreak: Bool, autoStarted: Bool, nextMinutes: Int)

    var autoStarted: Bool {
        switch self {
        case .workCompleted(_, let autoStarted, _), .breakCompleted(_, let autoStarted, _):
            autoStarted
        }
    }

    var nextPhase: PomodoroPhase {
        switch self {
        case .workCompleted(let nextPhase, _, _): nextPhase
        case .breakCompleted: .work
        }
    }

    var alertSymbol: String { nextPhase.symbol }

    var alertTitle: String {
        switch self {
        case .workCompleted(let nextPhase, _, _):
            if nextPhase == .longBreak { return String(localized: "Focus cycle complete") }
            return String(localized: "Focus session complete")
        case .breakCompleted:
            return String(localized: "Break is over")
        }
    }

    var alertMessage: String {
        switch self {
        case .workCompleted(let nextPhase, _, let minutes):
            if nextPhase == .longBreak {
                return String(localized: "Ready to start a \(minutes) min long break?")
            }
            return String(localized: "Ready to start a \(minutes) min short break?")
        case .breakCompleted(_, _, let minutes):
            return String(localized: "Ready to start a \(minutes) min focus session?")
        }
    }

    var alertConfirmTitle: String {
        switch self {
        case .workCompleted(let nextPhase, _, _):
            if nextPhase == .longBreak { return String(localized: "Start Long Break") }
            return String(localized: "Start Short Break")
        case .breakCompleted:
            return String(localized: "Start Focus")
        }
    }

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
