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
    @ObservationIgnored private let confirmNextSession: @MainActor (PomodoroTransition) async -> Bool
    @ObservationIgnored private let dismissAlert: @MainActor () -> Void
    @ObservationIgnored private let isDialogBusy: @MainActor () -> Bool

    @ObservationIgnored private var menuBarController: (any PomodoroMenuBarControlling)?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var alertTask: Task<Void, Never>?
    @ObservationIgnored private var alertGeneration: UInt64 = 0
    @ObservationIgnored private var isShowingPersistentAlert = false
    @ObservationIgnored private var activityToken: NSObjectProtocol?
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
        showMessage: (@MainActor (String, DialogTone) -> Void)? = nil,
        confirmNextSession: (@MainActor (PomodoroTransition) async -> Bool)? = nil,
        dismissAlert: (@MainActor () -> Void)? = nil,
        isDialogBusy: (@MainActor () -> Bool)? = nil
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
        self.confirmNextSession = confirmNextSession ?? { [weak core] transition in
            guard let core else { return false }
            let tone: DialogTone = if case .workCompleted = transition { .success } else { .neutral }
            return await core.confirm(
                title: transition.alertTitle,
                message: transition.alertMessage,
                symbol: transition.alertSymbol,
                confirmTitle: transition.alertConfirmTitle,
                tone: tone,
                confirmRole: .standard,
                dismissTitle: String(localized: "Later"),
                dismissesOnResignKey: false)
        }
        self.dismissAlert = dismissAlert ?? { [weak core] in
            core?.dismissDialog()
        }
        self.isDialogBusy = isDialogBusy ?? { [weak core] in
            core?.isShowingDialog ?? false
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
        dismissPersistentAlert()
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
        dismissPersistentAlert()
        let now = clock()
        session.now = now
        session.state.startWork(configuration: configuration, now: now)
        syncTimerAndMenuBar()
    }

    func startShortBreak() {
        guard settings.pomodoroEnabled else { return }
        dismissPersistentAlert()
        let now = clock()
        session.now = now
        session.state.startShortBreak(configuration: configuration, now: now)
        syncTimerAndMenuBar()
    }

    func startLongBreak() {
        guard settings.pomodoroEnabled else { return }
        dismissPersistentAlert()
        let now = clock()
        session.now = now
        session.state.startLongBreak(configuration: configuration, now: now)
        syncTimerAndMenuBar()
    }

    func pause() {
        dismissPersistentAlert()
        guard session.state.isRunning else { return }
        let now = clock()
        session.now = now
        session.state.pause(now: now)
        syncTimerAndMenuBar()
    }

    func resume() {
        guard settings.pomodoroEnabled, session.state.isPaused else { return }
        dismissPersistentAlert()
        let now = clock()
        session.now = now
        session.state.resume(now: now)
        syncTimerAndMenuBar()
    }

    func skip() {
        guard settings.pomodoroEnabled, session.state.isActive else { return }
        dismissPersistentAlert()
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
        dismissPersistentAlert()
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
        dismissPersistentAlert()
        stopTicker()
        removeMenuBar()
    }

    func handleTick() {
        let now = clock()
        session.now = now
        if let transition = session.state.advanceIfNeeded(configuration: configuration, now: now) {
            if settings.pomodoroPlaysSounds { sound.playCompletion() }
            notifyTransition(transition)
        }
        syncTimerAndMenuBar()
    }

    private func notifyTransition(_ transition: PomodoroTransition) {
        if !transition.autoStarted, settings.pomodoroPersistentAlert, !isDialogBusy() {
            presentPersistentAlert(for: transition)
            return
        }
        let tone: DialogTone = if case .workCompleted = transition { .success } else { .neutral }
        showMessage(transition.message, tone)
    }

    private func presentPersistentAlert(for transition: PomodoroTransition) {
        dismissPersistentAlert()
        alertGeneration &+= 1
        let generation = alertGeneration
        let expectedPhase = transition.nextPhase
        isShowingPersistentAlert = true
        alertTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let shouldStart = await self.confirmNextSession(transition)
            guard !Task.isCancelled, self.alertGeneration == generation else { return }
            self.isShowingPersistentAlert = false
            self.alertTask = nil
            guard
                shouldStart,
                self.settings.pomodoroEnabled,
                self.session.state.isPaused,
                self.session.state.phase == expectedPhase
            else { return }
            self.resume()
        }
    }

    private func dismissPersistentAlert() {
        alertGeneration &+= 1
        alertTask?.cancel()
        alertTask = nil
        guard isShowingPersistentAlert else { return }
        isShowingPersistentAlert = false
        dismissAlert()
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
        if activityToken == nil {
            // Keep App Nap from deferring the completion chime and alert while running.
            activityToken = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Pomodoro timer running")
        }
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
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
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
