import Foundation
import Testing

@testable import Tinycast

@MainActor
struct PomodoroCoordinatorTests {
    private final class StubMenuBar: PomodoroMenuBarControlling {
        var isRemoved = false
        func remove() { isRemoved = true }
    }

    private final class Recorder {
        var menuBars: [StubMenuBar] = []
        var messages: [(String, DialogTone)] = []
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

    private func makeCoordinator() -> PomodoroCoordinator {
        let palette = PaletteState()
        let windowController = PaletteWindowController(core: AppCore.shared)
        let paletteCoordinator = PaletteCoordinator(
            palette: palette, settings: settings, appIndex: appIndex,
            fileSearch: FileSearchSession(searchOperation: { _, _ in [] }),
            menuSearch: MenuSearchSession(), windowSwitch: WindowSwitchSession(),
            windowController: windowController)
        let sound = PomodoroSoundRunner(play: {})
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
}
