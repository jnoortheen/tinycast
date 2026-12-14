import Foundation

struct PomodoroConfiguration: Equatable, Sendable {
    static let defaultWorkMinutes = 25
    static let defaultShortBreakMinutes = 5
    static let defaultLongBreakMinutes = 15
    static let defaultSessionsBeforeLongBreak = 4

    static let workMinutesRange = 1...120
    static let shortBreakMinutesRange = 1...60
    static let longBreakMinutesRange = 1...90
    static let sessionsBeforeLongBreakRange = 1...12

    var workMinutes: Int
    var shortBreakMinutes: Int
    var longBreakMinutes: Int
    var sessionsBeforeLongBreak: Int
    var autoStartBreaks: Bool
    var autoStartWork: Bool

    init(
        workMinutes: Int = defaultWorkMinutes,
        shortBreakMinutes: Int = defaultShortBreakMinutes,
        longBreakMinutes: Int = defaultLongBreakMinutes,
        sessionsBeforeLongBreak: Int = defaultSessionsBeforeLongBreak,
        autoStartBreaks: Bool = true,
        autoStartWork: Bool = false
    ) {
        self.workMinutes = Self.clamp(workMinutes, to: Self.workMinutesRange)
        self.shortBreakMinutes = Self.clamp(shortBreakMinutes, to: Self.shortBreakMinutesRange)
        self.longBreakMinutes = Self.clamp(longBreakMinutes, to: Self.longBreakMinutesRange)
        self.sessionsBeforeLongBreak = Self.clamp(
            sessionsBeforeLongBreak, to: Self.sessionsBeforeLongBreakRange)
        self.autoStartBreaks = autoStartBreaks
        self.autoStartWork = autoStartWork
    }

    func duration(for phase: PomodoroPhase) -> TimeInterval {
        TimeInterval(minutes(for: phase) * 60)
    }

    func minutes(for phase: PomodoroPhase) -> Int {
        switch phase {
        case .idle, .work: workMinutes
        case .shortBreak: shortBreakMinutes
        case .longBreak: longBreakMinutes
        }
    }

    static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
