import Testing

@testable import Tinycast

struct AltTabStateMachineTests {
    @Test func quickSwitchCommitsBeforeDelayWithoutPresentingOverlay() {
        var machine = AltTabStateMachine()
        machine.showDelayMs = 120

        let startEffects = machine.handle(
            .triggerPressed(kind: .allWindows, modifier: .option, backwards: false))
        #expect(startEffects == [
            .startSession(sessionID: 1, kind: .allWindows, backwards: false, delayMs: 120)
        ])

        let loadEffects = machine.handle(.windowsLoaded(sessionID: 1, count: 4, backwards: false))
        #expect(loadEffects == [.updateSelection(1)])
        #expect(!machine.isVisible)

        let releaseEffects = machine.handle(.modifierReleased(.option))
        #expect(releaseEffects == [.commitSelection(1), .dismiss])
        #expect(!machine.isActive)
    }

    @Test func holdAndStepPresentsAfterDelayAndWrapsSelection() {
        var machine = AltTabStateMachine()
        machine.showDelayMs = 100
        machine.columns = 3

        _ = machine.handle(.triggerPressed(kind: .allWindows, modifier: .option, backwards: false))
        _ = machine.handle(.windowsLoaded(sessionID: 1, count: 3, backwards: false))

        let showEffects = machine.handle(.showDelayElapsed(sessionID: 1))
        #expect(showEffects == [.presentOverlay])
        #expect(machine.isVisible)

        let nextEffects = machine.handle(
            .triggerPressed(kind: .allWindows, modifier: .option, backwards: false))
        #expect(nextEffects == [.updateSelection(2)])

        let backEffects = machine.handle(
            .triggerPressed(kind: .allWindows, modifier: .option, backwards: true))
        #expect(backEffects == [.updateSelection(1)])

        let commitEffects = machine.handle(.modifierReleased(.option))
        #expect(commitEffects == [.commitSelection(1), .dismiss])
    }

    @Test func zeroDelayPresentsImmediatelyOnLoad() {
        var machine = AltTabStateMachine()
        machine.showDelayMs = 0

        _ = machine.handle(.triggerPressed(kind: .activeApp, modifier: .option, backwards: true))
        let loadEffects = machine.handle(.windowsLoaded(sessionID: 1, count: 3, backwards: true))
        #expect(loadEffects == [.updateSelection(2), .presentOverlay])
        #expect(machine.isVisible)
    }

    @Test func cancelDismissesWithoutCommitting() {
        var machine = AltTabStateMachine()
        _ = machine.handle(.triggerPressed(kind: .allWindows, modifier: .command, backwards: false))
        _ = machine.handle(.windowsLoaded(sessionID: 1, count: 2, backwards: false))
        _ = machine.handle(.showDelayElapsed(sessionID: 1))

        let effects = machine.handle(.cancel)
        #expect(effects == [.dismiss])
        #expect(!machine.isActive)
        #expect(machine.handle(.modifierReleased(.command)).isEmpty)
    }

    @Test func inlineActionsAndWindowRemovalClampOrDismiss() {
        var machine = AltTabStateMachine()
        _ = machine.handle(.triggerPressed(kind: .allWindows, modifier: .option, backwards: false))
        _ = machine.handle(.windowsLoaded(sessionID: 1, count: 3, backwards: false))

        #expect(machine.handle(.actionKey(.close)) == [.performAction(.close, index: 1)])
        #expect(machine.handle(.windowRemoved(at: 1, remainingCount: 2)) == [.updateSelection(1)])
        #expect(machine.handle(.windowRemoved(at: 1, remainingCount: 1)) == [.updateSelection(0)])
        #expect(machine.handle(.windowRemoved(at: 0, remainingCount: 0)) == [.dismiss])
        #expect(!machine.isActive)
    }

    @Test func staleSessionEventsAreIgnored() {
        var machine = AltTabStateMachine()
        _ = machine.handle(.triggerPressed(kind: .allWindows, modifier: .option, backwards: false))
        _ = machine.handle(.cancel)
        _ = machine.handle(.triggerPressed(kind: .allWindows, modifier: .option, backwards: false))

        #expect(machine.handle(.windowsLoaded(sessionID: 1, count: 5, backwards: false)).isEmpty)
        #expect(machine.handle(.showDelayElapsed(sessionID: 1)).isEmpty)
    }

    @Test func startsAtFirstWindowWhenFrontmostIsAbsent() {
        var machine = AltTabStateMachine()
        machine.showDelayMs = 0

        _ = machine.handle(.triggerPressed(kind: .allWindows, modifier: .command, backwards: false))
        let forwardEffects = machine.handle(
            .windowsLoaded(sessionID: 1, count: 3, backwards: false, frontmostIsFirst: false))
        #expect(forwardEffects == [.updateSelection(0), .presentOverlay])

        _ = machine.handle(.cancel)
        _ = machine.handle(.triggerPressed(kind: .allWindows, modifier: .command, backwards: true))
        let backwardEffects = machine.handle(
            .windowsLoaded(sessionID: 2, count: 3, backwards: true, frontmostIsFirst: false))
        #expect(backwardEffects == [.updateSelection(2), .presentOverlay])
    }
}
