import Foundation

struct PomodoroTimerState: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case idle
        case running(endDate: Date)
        case paused(remaining: TimeInterval)
    }

    private(set) var phase: PomodoroPhase = .idle
    private(set) var status: Status = .idle
    private(set) var completedWorkSessionsInCycle = 0
    private(set) var totalCompletedWorkSessions = 0
    private(set) var totalDuration: TimeInterval = 0

    var isActive: Bool { phase.isActive }

    var isRunning: Bool {
        if case .running = status { return true }
        return false
    }

    var isPaused: Bool {
        if case .paused = status { return true }
        return false
    }

    func remaining(at now: Date) -> TimeInterval {
        switch status {
        case .idle: 0
        case .running(let endDate): max(0, endDate.timeIntervalSince(now))
        case .paused(let remaining): max(0, remaining)
        }
    }

    func progress(at now: Date) -> Double {
        guard totalDuration > 0 else { return 0 }
        let elapsed = totalDuration - remaining(at: now)
        return min(max(elapsed / totalDuration, 0), 1)
    }

    func nextBreakPhase(configuration: PomodoroConfiguration) -> PomodoroPhase {
        completedWorkSessionsInCycle >= configuration.sessionsBeforeLongBreak
            ? .longBreak : .shortBreak
    }

    func nextPhase(configuration: PomodoroConfiguration) -> PomodoroPhase {
        switch phase {
        case .idle, .shortBreak, .longBreak: .work
        case .work:
            (completedWorkSessionsInCycle + 1) >= configuration.sessionsBeforeLongBreak
                ? .longBreak : .shortBreak
        }
    }

    func currentSessionNumber(configuration: PomodoroConfiguration) -> Int {
        let target = configuration.sessionsBeforeLongBreak
        switch phase {
        case .idle: return 0
        case .work: return min(completedWorkSessionsInCycle + 1, target)
        case .shortBreak, .longBreak: return min(max(completedWorkSessionsInCycle, 1), target)
        }
    }

    func completedDots(configuration: PomodoroConfiguration) -> Int {
        min(completedWorkSessionsInCycle, configuration.sessionsBeforeLongBreak)
    }

    func nextTickDelay(now: Date) -> TimeInterval? {
        guard case .running(let endDate) = status else { return nil }
        let rem = endDate.timeIntervalSince(now)
        guard rem > 0 else { return 0 }
        let fractional = rem.truncatingRemainder(dividingBy: 1)
        return fractional > 0.02 ? fractional : min(rem, 1)
    }

    mutating func startWork(configuration: PomodoroConfiguration, now: Date) {
        if phase == .longBreak { completedWorkSessionsInCycle = 0 }
        start(.work, configuration: configuration, now: now, autoStart: true)
    }

    mutating func startShortBreak(configuration: PomodoroConfiguration, now: Date) {
        start(.shortBreak, configuration: configuration, now: now, autoStart: true)
    }

    mutating func startLongBreak(configuration: PomodoroConfiguration, now: Date) {
        start(.longBreak, configuration: configuration, now: now, autoStart: true)
    }

    mutating func pause(now: Date) {
        guard isRunning else { return }
        status = .paused(remaining: remaining(at: now))
    }

    mutating func resume(now: Date) {
        guard case .paused(let rem) = status else { return }
        status = .running(endDate: now.addingTimeInterval(rem))
    }

    mutating func reset() {
        self = PomodoroTimerState()
    }

    @discardableResult
    mutating func skip(configuration: PomodoroConfiguration, now: Date) -> PomodoroTransition? {
        guard isActive else { return nil }
        return transitionToNextPhase(configuration: configuration, now: now, forceAutoStart: true)
    }

    @discardableResult
    mutating func advanceIfNeeded(
        configuration: PomodoroConfiguration, now: Date
    ) -> PomodoroTransition? {
        guard case .running(let endDate) = status, now >= endDate else { return nil }
        return transitionToNextPhase(configuration: configuration, now: now, forceAutoStart: false)
    }

    private mutating func transitionToNextPhase(
        configuration: PomodoroConfiguration, now: Date, forceAutoStart: Bool
    ) -> PomodoroTransition {
        if phase == .work {
            completedWorkSessionsInCycle += 1
            totalCompletedWorkSessions += 1
            let next = nextBreakPhase(configuration: configuration)
            let autoStart = forceAutoStart || configuration.autoStartBreaks
            start(next, configuration: configuration, now: now, autoStart: autoStart)
            return .workCompleted(
                nextPhase: next, autoStarted: autoStart, nextMinutes: configuration.minutes(for: next))
        }
        let wasLong = phase == .longBreak
        if wasLong { completedWorkSessionsInCycle = 0 }
        let autoStart = forceAutoStart || configuration.autoStartWork
        start(.work, configuration: configuration, now: now, autoStart: autoStart)
        return .breakCompleted(
            wasLongBreak: wasLong, autoStarted: autoStart, nextMinutes: configuration.workMinutes)
    }

    private mutating func start(
        _ phase: PomodoroPhase, configuration: PomodoroConfiguration, now: Date, autoStart: Bool
    ) {
        let duration = configuration.duration(for: phase)
        self.phase = phase
        totalDuration = duration
        status =
            autoStart
            ? .running(endDate: now.addingTimeInterval(duration))
            : .paused(remaining: duration)
    }
}
