import Foundation
import Testing

@testable import Tinycast

@Suite
struct CleanKeyboardTests {
    @Test(arguments: [
        ("30", 30.0),
        ("45s", 45.0),
        ("45 sec", 45.0),
        ("90 seconds", 90.0),
        ("2m", 120.0),
        ("1.5m", 90.0),
        ("2 minutes", 120.0),
        ("1m 30s", 90.0),
        ("1:30", 90.0),
        ("0:45", 45.0),
        ("1h", 3600.0),
        ("2s", CleanKeyboardDuration.minDuration),
        ("9999", CleanKeyboardDuration.maxDuration)
    ])
    func parsesDurationStrings(_ input: String, _ expected: TimeInterval) {
        #expect(CleanKeyboardDuration.parse(input) == expected)
    }

    @Test(arguments: ["", "   ", "0", "0s", "0:00", "abc", "-10s", "1:75"])
    func rejectsInvalidOrZeroDurations(_ input: String) {
        #expect(CleanKeyboardDuration.parse(input) == nil)
    }

    @Test func formatsCountdownWithCeilingSeconds() {
        #expect(CleanKeyboardDuration.countdown(0) == "0:00")
        #expect(CleanKeyboardDuration.countdown(0.2) == "0:01")
        #expect(CleanKeyboardDuration.countdown(30) == "0:30")
        #expect(CleanKeyboardDuration.countdown(90) == "1:30")
    }

    @Test func lockCountdownExtendAndExpire() {
        let start = Date(timeIntervalSinceReferenceDate: 10_000)
        var state = CleanKeyboardState()
        #expect(!state.isLocked)

        state.lock(for: 30, now: start)
        #expect(state.isLocked)
        #expect(state.remaining(at: start) == 30)
        #expect(state.remainingFraction(at: start) == 1)

        let halfway = start.addingTimeInterval(15)
        let refreshedHalfway = state.refresh(now: halfway)
        #expect(!refreshedHalfway)
        #expect(state.remaining(at: halfway) == 15)
        #expect(state.remainingFraction(at: halfway) == 0.5)

        let extended = state.extend(by: 15, now: halfway)
        #expect(extended)
        #expect(state.remaining(at: halfway) == 30)

        let end = halfway.addingTimeInterval(30)
        let refreshedEnd = state.refresh(now: end)
        #expect(refreshedEnd)
        #expect(!state.isLocked)
        #expect(state.remaining(at: end) == 0)
    }

    @Test func unlockClearsActiveState() {
        let start = Date(timeIntervalSinceReferenceDate: 20_000)
        var state = CleanKeyboardState()
        state.lock(for: 60, now: start)
        state.unlock()
        #expect(!state.isLocked)
        #expect(state.remaining(at: start) == 0)
    }
}
