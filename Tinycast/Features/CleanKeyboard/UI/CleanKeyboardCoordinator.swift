import AppKit

@MainActor
@Observable
final class CleanKeyboardCoordinator {
    let session: CleanKeyboardSession
    private let settings: AppSettings
    private let paletteCoordinator: PaletteCoordinator
    private unowned let core: AppCore
    @ObservationIgnored private let makeTap: @MainActor () -> KeyboardLockTap
    @ObservationIgnored private let hud: any CleanKeyboardHUDControlling
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let showMessage: @MainActor (String, DialogTone) -> Void
    @ObservationIgnored private let hasAccessibility: @MainActor () -> Bool
    @ObservationIgnored private let requestAccessibility: @MainActor () -> Bool
    @ObservationIgnored private let openAccessibilitySettings: @MainActor () -> Void

    @ObservationIgnored private var activeTap: KeyboardLockTap?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var wakeToken: NotificationToken?

    init(
        session: CleanKeyboardSession,
        settings: AppSettings,
        paletteCoordinator: PaletteCoordinator,
        core: AppCore,
        makeTap: @escaping @MainActor () -> KeyboardLockTap = { KeyboardLockTap() },
        hud: (any CleanKeyboardHUDControlling)? = nil,
        clock: @escaping @MainActor () -> Date = { Date() },
        showMessage: (@MainActor (String, DialogTone) -> Void)? = nil,
        hasAccessibility: @escaping @MainActor () -> Bool = Permissions.isAccessibilityTrusted,
        requestAccessibility: @escaping @MainActor () -> Bool = Permissions.ensureAccessibility,
        openAccessibilitySettings: @escaping @MainActor () -> Void = Permissions
            .openAccessibilitySettings
    ) {
        self.session = session
        self.settings = settings
        self.paletteCoordinator = paletteCoordinator
        self.core = core
        self.makeTap = makeTap
        self.hud = hud ?? CleanKeyboardHUDController(settings: settings)
        self.clock = clock
        self.showMessage = showMessage ?? { [weak core] message, tone in
            core?.showMessage(message, tone: tone)
        }
        self.hasAccessibility = hasAccessibility
        self.requestAccessibility = requestAccessibility
        self.openAccessibilitySettings = openAccessibilitySettings
    }

    func show() {
        paletteCoordinator.togglePalette(mode: .cleanKeyboard)
    }

    @discardableResult
    func lock(for duration: TimeInterval) -> Bool {
        if !hasAccessibility() {
            _ = requestAccessibility()
            if !hasAccessibility() {
                if paletteCoordinator.isVisible { paletteCoordinator.hidePalette(restoreFocus: false) }
                Task { await presentAccessibilityRequired() }
                return false
            }
        }

        let tap: KeyboardLockTap
        if let existing = activeTap, existing.isInstalled {
            tap = existing
        } else {
            tap = makeTap()
            guard tap.install() else {
                if paletteCoordinator.isVisible { paletteCoordinator.hidePalette(restoreFocus: false) }
                Task { await presentAccessibilityRequired() }
                return false
            }
            activeTap = tap
        }

        let clamped = CleanKeyboardDuration.clamped(duration)
        let now = clock()
        session.now = now
        session.lastDuration = clamped
        session.state.lock(for: clamped, now: now)

        if paletteCoordinator.isVisible {
            paletteCoordinator.hidePalette(restoreFocus: true)
        }

        scheduleTimerAndObserveWake()
        hud.show(
            session: session,
            onExtend: { [weak self] in self?.extend() },
            onUnlock: { [weak self] in self?.unlock() })
        return true
    }

    func extend(by extra: TimeInterval = CleanKeyboardDuration.extensionStep) {
        let now = clock()
        session.now = now
        guard session.state.extend(by: extra, now: now) else { return }
        scheduleTimerAndObserveWake()
    }

    func unlock(announced: Bool = true) {
        let wasLocked = session.state.isLocked
        tickTask?.cancel()
        tickTask = nil
        wakeToken = nil
        activeTap?.stop()
        activeTap = nil
        session.now = clock()
        session.state.unlock()
        hud.dismiss()
        if announced, wasLocked {
            showMessage(String(localized: "Keyboard unlocked"), .success)
        }
    }

    func prepareForTermination() {
        unlock(announced: false)
    }

    func advance(to now: Date) {
        session.now = now
        guard session.state.refresh(now: now) else { return }
        tickTask?.cancel()
        tickTask = nil
        wakeToken = nil
        activeTap?.stop()
        activeTap = nil
        hud.dismiss()
        showMessage(String(localized: "Keyboard unlocked"), .success)
    }

    private func scheduleTimerAndObserveWake() {
        if wakeToken == nil {
            let center = NSWorkspace.shared.notificationCenter
            let token = center.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    advance(to: clock())
                }
            }
            wakeToken = NotificationToken(token, center: center)
        }
        startTickLoop()
    }

    private func startTickLoop() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let now = clock()
                if session.state.refresh(now: now) {
                    advance(to: now)
                    return
                }
                guard let delay = session.state.nextTickDelay(now: now) else { return }
                let sleepSeconds = max(delay, 0.05)
                try? await Task.sleep(for: .seconds(sleepSeconds))
                guard !Task.isCancelled else { return }
                advance(to: clock())
                if !session.state.isLocked { return }
            }
        }
    }

    private func presentAccessibilityRequired() async {
        let openSettings = await core.reportFailure(
            title: String(localized: "Tinycast Needs Accessibility Access"),
            message: String(localized: "Locking the keyboard blocks key presses while you clean it."),
            symbol: CommandID.cleanKeyboard.sfSymbol,
            recovery: String(localized: "Open Settings"))
        if openSettings { openAccessibilitySettings() }
    }
}
