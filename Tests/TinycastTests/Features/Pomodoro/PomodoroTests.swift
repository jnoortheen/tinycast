import Foundation
import Testing

@testable import Tinycast

struct PomodoroTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func configurationClampsValuesToValidRanges() {
        let low = PomodoroConfiguration(
            workMinutes: 0, shortBreakMinutes: -3, longBreakMinutes: 0,
            sessionsBeforeLongBreak: 0)
        #expect(low.workMinutes == 1)
        #expect(low.shortBreakMinutes == 1)
        #expect(low.longBreakMinutes == 1)
        #expect(low.sessionsBeforeLongBreak == 1)

        let high = PomodoroConfiguration(
            workMinutes: 500, shortBreakMinutes: 120, longBreakMinutes: 300,
            sessionsBeforeLongBreak: 50)
        #expect(high.workMinutes == 120)
        #expect(high.shortBreakMinutes == 60)
        #expect(high.longBreakMinutes == 90)
        #expect(high.sessionsBeforeLongBreak == 12)
    }

    @Test(arguments: [
        (0.0, "00:00"),
        (0.1, "00:01"),
        (59.0, "00:59"),
        (59.2, "01:00"),
        (60.0, "01:00"),
        (1500.0, "25:00"),
        (5400.0, "90:00")
    ])
    func countdownFormatsRemainingSeconds(_ seconds: TimeInterval, _ expected: String) {
        #expect(PomodoroFormat.countdown(seconds) == expected)
    }

    @Test func pauseAndResumePreserveExactRemainingTime() {
        let config = PomodoroConfiguration(workMinutes: 25)
        var state = PomodoroTimerState()
        state.startWork(configuration: config, now: Self.start)

        let afterFiveMinutes = Self.start.addingTimeInterval(300)
        #expect(state.remaining(at: afterFiveMinutes) == 1200)
        #expect(state.progress(at: afterFiveMinutes) == 0.2)

        state.pause(now: afterFiveMinutes)
        #expect(state.isPaused)
        #expect(!state.isRunning)

        let tenMinutesLater = afterFiveMinutes.addingTimeInterval(600)
        #expect(state.remaining(at: tenMinutesLater) == 1200)

        state.resume(now: tenMinutesLater)
        #expect(state.isRunning)
        #expect(state.remaining(at: tenMinutesLater) == 1200)
        #expect(state.remaining(at: tenMinutesLater.addingTimeInterval(1200)) == 0)
    }

    @Test func longBreakTriggersAfterCustomSessionCount() {
        let config = PomodoroConfiguration(
            workMinutes: 30, shortBreakMinutes: 5, longBreakMinutes: 20,
            sessionsBeforeLongBreak: 3, autoStartBreaks: true, autoStartWork: true)
        var state = PomodoroTimerState()
        var now = Self.start

        state.startWork(configuration: config, now: now)
        #expect(state.phase == .work)
        #expect(state.currentSessionNumber(configuration: config) == 1)

        // Session 1 -> Short Break
        now = now.addingTimeInterval(30 * 60)
        let t1 = state.advanceIfNeeded(configuration: config, now: now)
        #expect(t1 == .workCompleted(nextPhase: .shortBreak, autoStarted: true, nextMinutes: 5))
        #expect(state.phase == .shortBreak)
        #expect(state.completedWorkSessionsInCycle == 1)

        // Short Break -> Session 2
        now = now.addingTimeInterval(5 * 60)
        _ = state.advanceIfNeeded(configuration: config, now: now)
        #expect(state.phase == .work)
        #expect(state.currentSessionNumber(configuration: config) == 2)

        // Session 2 -> Short Break
        now = now.addingTimeInterval(30 * 60)
        let t2 = state.advanceIfNeeded(configuration: config, now: now)
        #expect(t2 == .workCompleted(nextPhase: .shortBreak, autoStarted: true, nextMinutes: 5))
        #expect(state.phase == .shortBreak)
        #expect(state.completedWorkSessionsInCycle == 2)

        // Short Break -> Session 3
        now = now.addingTimeInterval(5 * 60)
        _ = state.advanceIfNeeded(configuration: config, now: now)
        #expect(state.phase == .work)
        #expect(state.currentSessionNumber(configuration: config) == 3)

        // Session 3 -> Long Break
        now = now.addingTimeInterval(30 * 60)
        let t3 = state.advanceIfNeeded(configuration: config, now: now)
        #expect(t3 == .workCompleted(nextPhase: .longBreak, autoStarted: true, nextMinutes: 20))
        #expect(state.phase == .longBreak)
        #expect(state.completedWorkSessionsInCycle == 3)

        // Long Break -> resets cycle back to Session 1
        now = now.addingTimeInterval(20 * 60)
        let t4 = state.advanceIfNeeded(configuration: config, now: now)
        #expect(t4 == .breakCompleted(wasLongBreak: true, autoStarted: true, nextMinutes: 30))
        #expect(state.phase == .work)
        #expect(state.completedWorkSessionsInCycle == 0)
        #expect(state.currentSessionNumber(configuration: config) == 1)
        #expect(state.totalCompletedWorkSessions == 3)
    }

    @Test func singleSessionCycleGoesStraightToLongBreak() {
        let config = PomodoroConfiguration(
            workMinutes: 10, shortBreakMinutes: 2, longBreakMinutes: 15,
            sessionsBeforeLongBreak: 1, autoStartBreaks: false)
        var state = PomodoroTimerState()
        state.startWork(configuration: config, now: Self.start)

        let end = Self.start.addingTimeInterval(10 * 60)
        let transition = state.advanceIfNeeded(configuration: config, now: end)
        #expect(transition == .workCompleted(nextPhase: .longBreak, autoStarted: false, nextMinutes: 15))
        #expect(state.phase == .longBreak)
        #expect(state.isPaused)
        #expect(state.remaining(at: end) == 15 * 60)
    }

    @Test func resetClearsPhaseAndCycle() {
        let config = PomodoroConfiguration(workMinutes: 20, sessionsBeforeLongBreak: 2)
        var state = PomodoroTimerState()
        state.startWork(configuration: config, now: Self.start)
        _ = state.skip(configuration: config, now: Self.start)
        #expect(state.phase == .shortBreak)
        #expect(state.completedWorkSessionsInCycle == 1)

        state.reset()
        #expect(state == PomodoroTimerState())
        #expect(!state.isActive)
        #expect(state.remaining(at: Self.start) == 0)
    }

    @Test func transitionAlertCopyMatchesNextPhase() {
        let shortBreak = PomodoroTransition.workCompleted(
            nextPhase: .shortBreak, autoStarted: false, nextMinutes: 5)
        #expect(!shortBreak.autoStarted)
        #expect(shortBreak.nextPhase == .shortBreak)
        #expect(shortBreak.alertSymbol == "cup.and.saucer.fill")
        #expect(shortBreak.alertTitle == String(localized: "Focus session complete"))
        #expect(shortBreak.alertMessage == String(localized: "Ready to start a 5 min short break?"))
        #expect(shortBreak.alertConfirmTitle == String(localized: "Start Short Break"))

        let longBreak = PomodoroTransition.workCompleted(
            nextPhase: .longBreak, autoStarted: false, nextMinutes: 15)
        #expect(longBreak.nextPhase == .longBreak)
        #expect(longBreak.alertSymbol == "leaf.fill")
        #expect(longBreak.alertTitle == String(localized: "Focus cycle complete"))
        #expect(longBreak.alertMessage == String(localized: "Ready to start a 15 min long break?"))
        #expect(longBreak.alertConfirmTitle == String(localized: "Start Long Break"))

        let focus = PomodoroTransition.breakCompleted(
            wasLongBreak: false, autoStarted: true, nextMinutes: 25)
        #expect(focus.autoStarted)
        #expect(focus.nextPhase == .work)
        #expect(focus.alertSymbol == "timer")
        #expect(focus.alertTitle == String(localized: "Break is over"))
        #expect(focus.alertMessage == String(localized: "Ready to start a 25 min focus session?"))
        #expect(focus.alertConfirmTitle == String(localized: "Start Focus"))
    }
}
