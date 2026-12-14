import AppKit

@MainActor
protocol PomodoroMenuBarControlling {
    func remove()
}

@MainActor
@Observable
final class PomodoroCoordinator {
    let session: PomodoroSession
    let settings: AppSettings
    private let appIndex: AppIndex
    private let paletteCoordinator: PaletteCoordinator
    private unowned let core: AppCore
    @ObservationIgnored private let sound: PomodoroSoundRunner
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let makeMenuBar:
        @MainActor (PomodoroCoordinator) -> (any PomodoroMenuBarControlling)?
    @ObservationIgnored private let showMessage: @MainActor (String, DialogTone) -> Void

    @ObservationIgnored private var menuBarController: (any PomodoroMenuBarControlling)?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var wakeToken: NotificationToken?

    init(
        session: PomodoroSession,
        settings: AppSettings,
        appIndex: AppIndex,
        paletteCoordinator: PaletteCoordinator,
        core: AppCore,
        sound: PomodoroSoundRunner = PomodoroSoundRunner(),
        clock: @escaping @MainActor () -> Date = { Date() },
        makeMenuBar: @escaping @MainActor (PomodoroCoordinator) -> (any PomodoroMenuBarControlling)? = {
            PomodoroMenuBarController(coordinator: $0)
        },
        showMessage: (@MainActor (String, DialogTone) -> Void)? = nil
    ) {
        self.session = session
        self.settings = settings
        self.appIndex = appIndex
        self.paletteCoordinator = paletteCoordinator
        self.core = core
        self.sound = sound
        self.clock = clock
        self.makeMenuBar = makeMenuBar
        self.showMessage = showMessage ?? { [weak core] message, tone in
            core?.showMessage(message, tone: tone)
        }
    }

    var configuration: PomodoroConfiguration { settings.pomodoroConfiguration }

    func applyEnabled() {
        let commands = Set(SettingsTab.pomodoro.ownedCommands)
        appIndex.setCommandsVisible(commands, settings.pomodoroEnabled)
        if !settings.pomodoroEnabled {
            reset(silent: true)
        }
    }

    func show() {
        guard settings.pomodoroEnabled else { return }
        paletteCoordinator.togglePalette(mode: .pomodoro)
    }

    func toggleStartPause() {
        guard settings.pomodoroEnabled else { return }
        if !session.state.isActive {
            startWork()
            if !paletteCoordinator.isVisible {
                showMessage(
                    String(localized: "Focus session started (\(configuration.workMinutes) min)"),
                    .success)
            }
        } else if session.state.isRunning {
            pause()
            if !paletteCoordinator.isVisible {
                showMessage(String(localized: "Pomodoro paused"), .neutral)
            }
        } else {
            resume()
            if !paletteCoordinator.isVisible {
                showMessage(String(localized: "Pomodoro resumed"), .success)
            }
        }
    }

    func startWork() {
        guard settings.pomodoroEnabled else { return }
        let now = clock()
        session.now = now
        session.state.startWork(configuration: configuration, now: now)
        syncTimerAndMenuBar()
    }

    func startShortBreak() {
        guard settings.pomodoroEnabled else { return }
        let now = clock()
        session.now = now
        session.state.startShortBreak(configuration: configuration, now: now)
        syncTimerAndMenuBar()
    }

    func startLongBreak() {
        guard settings.pomodoroEnabled else { return }
        let now = clock()
        session.now = now
        session.state.startLongBreak(configuration: configuration, now: now)
        syncTimerAndMenuBar()
    }

    func pause() {
        guard session.state.isRunning else { return }
        let now = clock()
        session.now = now
        session.state.pause(now: now)
        syncTimerAndMenuBar()
    }

    func resume() {
        guard settings.pomodoroEnabled, session.state.isPaused else { return }
        let now = clock()
        session.now = now
        session.state.resume(now: now)
        syncTimerAndMenuBar()
    }

    func skip() {
        guard settings.pomodoroEnabled, session.state.isActive else { return }
        let now = clock()
        session.now = now
        guard let transition = session.state.skip(configuration: configuration, now: now) else { return }
        syncTimerAndMenuBar()
        if !paletteCoordinator.isVisible {
            let tone: DialogTone = if case .workCompleted = transition { .success } else { .neutral }
            showMessage(transition.message, tone)
        }
    }

    func reset(silent: Bool = false) {
        let wasActive = session.state.isActive
        session.now = clock()
        session.state.reset()
        syncTimerAndMenuBar()
        if !silent, wasActive, !paletteCoordinator.isVisible {
            showMessage(String(localized: "Pomodoro timer reset"), .neutral)
        }
    }

    func openSettings() {
        if paletteCoordinator.isVisible {
            paletteCoordinator.hidePalette(restoreFocus: false)
        }
        core.settingsCoordinator.showSettings(tab: .pomodoro)
    }

    func prepareForTermination() {
        stopTicker()
        removeMenuBar()
    }

    func handleTick() {
        let now = clock()
        session.now = now
        if let transition = session.state.advanceIfNeeded(configuration: configuration, now: now) {
            if settings.pomodoroPlaysSounds { sound.playCompletion() }
            let tone: DialogTone = if case .workCompleted = transition { .success } else { .neutral }
            showMessage(transition.message, tone)
        }
        syncTimerAndMenuBar()
    }

    private func syncTimerAndMenuBar() {
        syncMenuBar()
        syncTicker()
    }

    private func syncMenuBar() {
        let shouldShow = settings.pomodoroEnabled && session.state.isActive
        if shouldShow, menuBarController == nil {
            menuBarController = makeMenuBar(self)
            installWakeObserver()
        } else if !shouldShow, menuBarController != nil {
            removeMenuBar()
        }
    }

    private func removeMenuBar() {
        wakeToken = nil
        menuBarController?.remove()
        menuBarController = nil
    }

    private func syncTicker() {
        guard settings.pomodoroEnabled, session.state.isRunning else {
            stopTicker()
            return
        }
        guard tickTask == nil else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let delay = self.session.state.nextTickDelay(now: self.clock()) ?? 1
                try? await Task.sleep(for: .seconds(max(delay, 0.05)))
                guard !Task.isCancelled else { return }
                self.handleTick()
            }
        }
    }

    private func stopTicker() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func installWakeObserver() {
        guard wakeToken == nil else { return }
        let token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleTick() }
        }
        wakeToken = NotificationToken(token, center: NSWorkspace.shared.notificationCenter)
    }
}
