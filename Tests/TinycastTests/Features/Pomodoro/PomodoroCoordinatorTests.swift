import Foundation
import Testing

@testable import Tinycast

@MainActor
struct PomodoroCoordinatorTests {
    private final class StubMenuBar: PomodoroMenuBarControlling {
        var isRemoved = false
        func remove() { isRemoved = true }
    }

    @MainActor
    private final class StubPlayer: PomodoroSoundRunner.Player {
        var prepareCount = 0
        var playCount = 0
        var stopCount = 0
        var shouldPlay = true

        @discardableResult func prepareToPlay() -> Bool {
            prepareCount += 1
            return true
        }

        @discardableResult func play() -> Bool {
            playCount += 1
            return shouldPlay
        }

        func stop() {
            stopCount += 1
        }
    }

    private final class Recorder {
        var menuBars: [StubMenuBar] = []
        var messages: [(String, DialogTone)] = []
        var soundPlays = 0
        var confirmRequests: [PomodoroTransition] = []
        var confirmResponses: [Bool] = []
        var dismissCount = 0
        var isDialogBusy = false
        var pendingConfirm: CheckedContinuation<Bool, Never>?
    }

    private final class ClockBox {
        var now = Date(timeIntervalSinceReferenceDate: 2_000_000)
    }

    private let defaults: ScratchDefaults
    private let scratchDir: ScratchDirectory
    private let settings: AppSettings
    private let session: PomodoroSession
    private let appIndex: AppIndex
    private let clockBox = ClockBox()
    private let recorder = Recorder()

    init() throws {
        defaults = try ScratchDefaults("pomodoro")
        scratchDir = try ScratchDirectory("pomodoro")
        settings = AppSettings(defaults: defaults.defaults, domain: defaults.name)
        session = PomodoroSession()
        let ranking = LauncherRankingStore(
            fileURL: scratchDir.url.appendingPathComponent("ranking.json"))
        appIndex = AppIndex(ranking: ranking, aliases: AliasStore())
    }

    private func makeCoordinator(usePendingConfirm: Bool = false) -> PomodoroCoordinator {
        let palette = PaletteState()
        let windowController = PaletteWindowController(core: AppCore.shared)
        let paletteCoordinator = PaletteCoordinator(
            palette: palette, settings: settings, appIndex: appIndex,
            fileSearch: FileSearchSession(searchOperation: { _, _ in [] }),
            menuSearch: MenuSearchSession(), windowSwitch: WindowSwitchSession(),
            windowController: windowController)
        let sound = PomodoroSoundRunner(play: { [recorder] in recorder.soundPlays += 1 })
        return PomodoroCoordinator(
            session: session,
            settings: settings,
            appIndex: appIndex,
            paletteCoordinator: paletteCoordinator,
            core: AppCore.shared,
            sound: sound,
            clock: { [clockBox] in clockBox.now },
            makeMenuBar: { [recorder] _ in
                let bar = StubMenuBar()
                recorder.menuBars.append(bar)
                return bar
            },
            showMessage: { [recorder] message, tone in
                recorder.messages.append((message, tone))
            },
            confirmNextSession: { [recorder] transition in
                recorder.confirmRequests.append(transition)
                if usePendingConfirm {
                    return await withCheckedContinuation { continuation in
                        recorder.pendingConfirm = continuation
                    }
                }
                return recorder.confirmResponses.isEmpty ? false : recorder.confirmResponses.removeFirst()
            },
            dismissAlert: { [recorder] in
                recorder.dismissCount += 1
            },
            isDialogBusy: { [recorder] in
                recorder.isDialogBusy
            })
    }

    @Test func menuBarAppearsOnlyWhileTimerIsActive() {
        let coordinator = makeCoordinator()
        #expect(recorder.menuBars.isEmpty)

        coordinator.startWork()
        #expect(recorder.menuBars.count == 1)
        #expect(recorder.menuBars[0].isRemoved == false)

        coordinator.pause()
        #expect(recorder.menuBars.count == 1)
        #expect(recorder.menuBars[0].isRemoved == false)

        coordinator.reset()
        #expect(recorder.menuBars[0].isRemoved == true)
    }

    @Test func configurableDurationsAndLongBreakCycleDriveTransitions() {
        settings.pomodoroWorkMinutes = 40
        settings.pomodoroShortBreakMinutes = 8
        settings.pomodoroLongBreakMinutes = 25
        settings.pomodoroSessionsBeforeLongBreak = 2
        settings.pomodoroAutoStartBreaks = true
        settings.pomodoroAutoStartWork = false

        let coordinator = makeCoordinator()
        coordinator.startWork()
        #expect(session.remaining == 40 * 60)

        clockBox.now = clockBox.now.addingTimeInterval(40 * 60)
        coordinator.handleTick()
        #expect(session.state.phase == .shortBreak)
        #expect(session.remaining == 8 * 60)
        #expect(session.state.isRunning)

        clockBox.now = clockBox.now.addingTimeInterval(8 * 60)
        coordinator.handleTick()
        #expect(session.state.phase == .work)
        #expect(session.remaining == 40 * 60)
        #expect(session.state.isPaused)

        coordinator.resume()
        clockBox.now = clockBox.now.addingTimeInterval(40 * 60)
        coordinator.handleTick()
        #expect(session.state.phase == .longBreak)
        #expect(session.remaining == 25 * 60)
        #expect(recorder.menuBars.count == 1)
        #expect(!recorder.messages.isEmpty)
    }

    @Test func disablingFeatureResetsActiveTimerAndRemovesMenuBar() {
        let coordinator = makeCoordinator()
        coordinator.applyEnabled()
        #expect(appIndex.isCommandEnabled(.pomodoro))

        coordinator.startWork()
        #expect(session.state.isActive)
        #expect(recorder.menuBars.count == 1)
        #expect(!recorder.menuBars[0].isRemoved)

        settings.pomodoroEnabled = false
        coordinator.applyEnabled()
        #expect(!appIndex.isCommandEnabled(.pomodoro))
        #expect(!session.state.isActive)
        #expect(recorder.menuBars[0].isRemoved)
    }

    @Test func soundRunnerCreatesFreshPlayerPerCompletionAndFallsBackOnFailure() {
        @MainActor
        final class SoundBox {
            var createdPlayers: [StubPlayer] = []
            var nextShouldPlay = true
            var returnsNilPlayer = false
            var fallbackCount = 0
        }

        let box = SoundBox()
        let runner = PomodoroSoundRunner(
            makePlayer: {
                guard !box.returnsNilPlayer else { return nil }
                let player = StubPlayer()
                player.shouldPlay = box.nextShouldPlay
                box.createdPlayers.append(player)
                return player
            },
            fallbackPlay: { box.fallbackCount += 1 })

        runner.playCompletion()
        #expect(box.createdPlayers.count == 1)
        #expect(box.createdPlayers[0].prepareCount == 1)
        #expect(box.createdPlayers[0].playCount == 1)
        #expect(box.createdPlayers[0].stopCount == 0)
        #expect(box.fallbackCount == 0)

        runner.playCompletion()
        #expect(box.createdPlayers.count == 2)
        #expect(box.createdPlayers[0].stopCount == 1)
        #expect(box.createdPlayers[1].playCount == 1)
        #expect(box.fallbackCount == 0)

        box.nextShouldPlay = false
        runner.playCompletion()
        #expect(box.createdPlayers.count == 3)
        #expect(box.createdPlayers[1].stopCount == 1)
        #expect(box.fallbackCount == 1)

        box.returnsNilPlayer = true
        runner.playCompletion()
        #expect(box.createdPlayers.count == 3)
        #expect(box.fallbackCount == 2)
    }

    @Test func completionRespectsSoundToggle() {
        settings.pomodoroWorkMinutes = 5
        let coordinator = makeCoordinator()

        settings.pomodoroPlaysSounds = true
        coordinator.startWork()
        clockBox.now = clockBox.now.addingTimeInterval(5 * 60)
        coordinator.handleTick()
        #expect(recorder.soundPlays == 1)

        settings.pomodoroPlaysSounds = false
        coordinator.startWork()
        clockBox.now = clockBox.now.addingTimeInterval(5 * 60)
        coordinator.handleTick()
        #expect(recorder.soundPlays == 1)
    }

    @Test func persistentAlertResumesNextSessionWhenConfirmed() async {
        settings.pomodoroWorkMinutes = 10
        settings.pomodoroShortBreakMinutes = 5
        settings.pomodoroAutoStartBreaks = false
        settings.pomodoroPersistentAlert = true
        recorder.confirmResponses = [true]

        let coordinator = makeCoordinator()
        coordinator.startWork()
        clockBox.now = clockBox.now.addingTimeInterval(10 * 60)
        coordinator.handleTick()
        #expect(session.state.phase == .shortBreak)
        #expect(session.state.isPaused)

        await Task.yield()
        await Task.yield()

        #expect(recorder.confirmRequests == [
            .workCompleted(nextPhase: .shortBreak, autoStarted: false, nextMinutes: 5)
        ])
        #expect(recorder.messages.isEmpty)
        #expect(session.state.phase == .shortBreak)
        #expect(session.state.isRunning)
    }

    @Test func persistentAlertLeavesSessionPausedWhenDeferred() async {
        settings.pomodoroWorkMinutes = 10
        settings.pomodoroShortBreakMinutes = 5
        settings.pomodoroAutoStartBreaks = false
        settings.pomodoroPersistentAlert = true
        recorder.confirmResponses = [false]

        let coordinator = makeCoordinator()
        coordinator.startWork()
        clockBox.now = clockBox.now.addingTimeInterval(10 * 60)
        coordinator.handleTick()
        await Task.yield()
        await Task.yield()

        #expect(recorder.confirmRequests.count == 1)
        #expect(session.state.phase == .shortBreak)
        #expect(session.state.isPaused)
    }

    @Test func persistentAlertUsesToastWhenAutoStartedOrDialogBusy() {
        settings.pomodoroWorkMinutes = 10
        settings.pomodoroShortBreakMinutes = 5
        settings.pomodoroAutoStartBreaks = true
        settings.pomodoroPersistentAlert = true

        let coordinator = makeCoordinator()
        coordinator.startWork()
        clockBox.now = clockBox.now.addingTimeInterval(10 * 60)
        coordinator.handleTick()
        #expect(recorder.confirmRequests.isEmpty)
        #expect(recorder.messages.count == 1)

        settings.pomodoroAutoStartBreaks = false
        recorder.isDialogBusy = true
        coordinator.startWork()
        clockBox.now = clockBox.now.addingTimeInterval(10 * 60)
        coordinator.handleTick()
        #expect(recorder.confirmRequests.isEmpty)
        #expect(recorder.messages.count == 2)
    }

    @Test func manualActionDismissesPersistentAlertAndIgnoresStaleConfirmation() async {
        settings.pomodoroWorkMinutes = 10
        settings.pomodoroShortBreakMinutes = 5
        settings.pomodoroAutoStartBreaks = false
        settings.pomodoroPersistentAlert = true

        let coordinator = makeCoordinator(usePendingConfirm: true)
        coordinator.startWork()
        clockBox.now = clockBox.now.addingTimeInterval(10 * 60)
        coordinator.handleTick()

        await Task.yield()
        #expect(recorder.pendingConfirm != nil)

        coordinator.reset(silent: true)
        #expect(recorder.dismissCount == 1)
        #expect(!session.state.isActive)

        recorder.pendingConfirm?.resume(returning: true)
        recorder.pendingConfirm = nil
        await Task.yield()
        await Task.yield()

        #expect(!session.state.isActive)
        #expect(session.state.phase == .idle)
    }
}
