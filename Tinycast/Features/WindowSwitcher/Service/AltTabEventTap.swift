import AppKit
import Carbon.HIToolbox
import Synchronization

private func altTabEventTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let session = Unmanaged<AltTabEventTap.Session>.fromOpaque(userInfo).takeUnretainedValue()
    return session.handle(type: type, event: event)
}

@MainActor
final class AltTabEventTap: HealthCheckable {
    struct TriggerConfig: Equatable, Sendable {
        var optionTabEnabled = false
        var replaceCommandTab = true
        var activeAppShortcutEnabled = true

        var hasAnyTrigger: Bool {
            optionTabEnabled || replaceCommandTab || activeAppShortcutEnabled
        }
    }

    enum ActiveKeyAction: Equatable, Sendable {
        case step(AltTabDirection)
        case confirm
        case cancel
        case action(AltTabActionKey)
    }

    struct Installer: Sendable {
        let create:
            @Sendable (
                CGEventTapLocation, CGEventTapPlacement, CGEventTapOptions, CGEventMask,
                CGEventTapCallBack, UnsafeMutableRawPointer?
            ) -> CFMachPort?
        let enable: @Sendable (CFMachPort, Bool) -> Void

        static let hid = Installer(
            create: {
                guard Permissions.isAccessibilityTrusted() else { return nil }
                return CGEvent.tapCreate(
                    tap: $0, place: $1, options: $2, eventsOfInterest: $3, callback: $4,
                    userInfo: $5)
            },
            enable: { CGEvent.tapEnable(tap: $0, enable: $1) })
    }

    weak var healthTicker: HealthTicker?
    var onInput: ((AltTabInput) -> Void)?

    private let installer: Installer
    private var config = TriggerConfig()
    private var isEnabled = false
    private var isPaused = false
    private var activeGeneration: UInt64 = 0
    private var session: Session?

    init(installer: Installer = .hid) {
        self.installer = installer
    }

    isolated deinit {
        stop()
    }

    func start(config: TriggerConfig) {
        self.config = config
        isEnabled = config.hasAnyTrigger
        syncTap()
    }

    func updateConfig(_ config: TriggerConfig) {
        self.config = config
        isEnabled = config.hasAnyTrigger
        session?.updateConfig(config)
        syncTap()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        session?.setPaused(paused)
    }

    func endSession() {
        session?.endSession(ifGeneration: activeGeneration)
    }

    func stop() {
        isEnabled = false
        healthTicker?.unsubscribe(self)
        session?.stop()
        session = nil
    }

    func healthCheck() {
        guard isEnabled, !isPaused, Permissions.isAccessibilityTrusted() else { return }
        if session?.isRunning != true {
            installSession()
        }
    }

    private func syncTap() {
        guard isEnabled else {
            healthTicker?.unsubscribe(self)
            session?.stop()
            session = nil
            return
        }
        healthTicker?.subscribe(self)
        if session?.isRunning != true {
            installSession()
        }
    }

    private func installSession() {
        session?.stop()
        activeGeneration = 0
        let session = Session(
            installer: installer,
            config: config,
            isPaused: isPaused
        ) { [weak self] input, generation in
            guard let self else { return }
            self.activeGeneration = generation
            self.onInput?(input)
        }
        self.session = session
        let thread = Thread { session.run() }
        thread.name = "com.tinycast.alttab"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    // MARK: - Pure Matchers

    private nonisolated static let relevantModifiers: CGEventFlags = [
        .maskCommand, .maskAlternate, .maskControl, .maskShift
    ]

    nonisolated static func matchTrigger(
        keyCode: Int64, flags: CGEventFlags, config: TriggerConfig
    ) -> (kind: AltTabTriggerKind, modifier: AltTabTriggerModifier, backwards: Bool)? {
        let mods = flags.intersection(relevantModifiers)
        let hasShift = mods.contains(.maskShift)
        let baseMods = mods.subtracting(.maskShift)

        if keyCode == Int64(kVK_Tab) {
            if baseMods == .maskAlternate, config.optionTabEnabled {
                return (.allWindows, .option, hasShift)
            }
            if baseMods == .maskCommand, config.replaceCommandTab {
                return (.allWindows, .command, hasShift)
            }
        }
        if keyCode == Int64(kVK_ANSI_Grave), baseMods == .maskAlternate, config.activeAppShortcutEnabled {
            return (.activeApp, .option, hasShift)
        }
        return nil
    }

    nonisolated static func matchActiveKey(
        keyCode: Int64, flags: CGEventFlags, triggerKind: AltTabTriggerKind
    ) -> ActiveKeyAction? {
        let hasShift = flags.contains(.maskShift)
        switch Int(keyCode) {
        case kVK_Tab:
            return .step(hasShift ? .previous : .next)
        case kVK_ANSI_Grave where triggerKind == .activeApp:
            return .step(hasShift ? .previous : .next)
        case kVK_LeftArrow:
            return .step(.left)
        case kVK_RightArrow:
            return .step(.right)
        case kVK_UpArrow:
            return .step(.up)
        case kVK_DownArrow:
            return .step(.down)
        case kVK_Escape:
            return .cancel
        case kVK_Return, kVK_ANSI_KeypadEnter:
            return .confirm
        case kVK_ANSI_W:
            return .action(.close)
        case kVK_ANSI_M:
            return .action(.minimize)
        case kVK_ANSI_H:
            return .action(.hide)
        case kVK_ANSI_Q:
            return .action(.quit)
        default:
            return nil
        }
    }

    nonisolated static func isModifierHeld(_ modifier: AltTabTriggerModifier, flags: CGEventFlags) -> Bool {
        switch modifier {
        case .option: flags.contains(.maskAlternate)
        case .command: flags.contains(.maskCommand)
        }
    }

    // MARK: - Background Tap Session

    fileprivate final class Session: Sendable {
        private struct Installation: @unchecked Sendable {
            let port: CFMachPort
            let runLoop: CFRunLoop
        }

        private struct State {
            var isRunning = true
            var isPaused: Bool
            var config: TriggerConfig
            var activeTrigger: AltTabTriggerKind?
            var activeModifier: AltTabTriggerModifier?
            var sessionGeneration: UInt64 = 0
            var installation: Installation?
        }

        private let state: Mutex<State>
        private let installer: Installer
        private let onInput: @MainActor @Sendable (AltTabInput, UInt64) -> Void

        init(
            installer: Installer,
            config: TriggerConfig,
            isPaused: Bool,
            onInput: @escaping @MainActor @Sendable (AltTabInput, UInt64) -> Void
        ) {
            self.installer = installer
            self.onInput = onInput
            self.state = Mutex(State(isPaused: isPaused, config: config))
        }

        var isRunning: Bool { state.withLock { $0.isRunning } }

        func updateConfig(_ config: TriggerConfig) {
            state.withLock { $0.config = config }
        }

        func setPaused(_ paused: Bool) {
            state.withLock { state in
                state.isPaused = paused
                if paused {
                    state.activeTrigger = nil
                    state.activeModifier = nil
                }
            }
        }

        func endSession(ifGeneration generation: UInt64) {
            state.withLock { state in
                guard state.sessionGeneration == generation else { return }
                state.activeTrigger = nil
                state.activeModifier = nil
            }
        }

        func stop() {
            state.withLock { state in
                state.isRunning = false
                state.activeTrigger = nil
                state.activeModifier = nil
                guard let runLoop = state.installation?.runLoop else { return }
                CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
                    CFRunLoopStop(CFRunLoopGetCurrent())
                }
                CFRunLoopWakeUp(runLoop)
            }
        }

        func run() {
            autoreleasepool {
                defer {
                    state.withLock {
                        $0.isRunning = false
                        $0.installation = nil
                    }
                }
                let mask: CGEventMask =
                    (1 << CGEventType.keyDown.rawValue)
                    | (1 << CGEventType.keyUp.rawValue)
                    | (1 << CGEventType.flagsChanged.rawValue)
                guard isRunning,
                    let port = installer.create(
                        .cghidEventTap, .headInsertEventTap, .defaultTap,
                        mask, altTabEventTapCallback, Unmanaged.passUnretained(self).toOpaque())
                else { return }
                defer {
                    installer.enable(port, false)
                    CFMachPortInvalidate(port)
                }
                guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0),
                    let runLoop = CFRunLoopGetCurrent()
                else { return }
                CFRunLoopAddSource(runLoop, source, .defaultMode)
                defer { CFRunLoopRemoveSource(runLoop, source, .defaultMode) }
                let shouldRun = state.withLock { state in
                    guard state.isRunning else { return false }
                    state.installation = Installation(port: port, runLoop: runLoop)
                    return true
                }
                guard shouldRun else { return }
                CFRunLoopRun()
            }
        }

        func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                let cancelledGeneration = state.withLock { state -> UInt64? in
                    if state.isRunning, let port = state.installation?.port {
                        installer.enable(port, true)
                    }
                    guard state.activeTrigger != nil else { return nil }
                    state.activeTrigger = nil
                    state.activeModifier = nil
                    return state.sessionGeneration
                }
                if let generation = cancelledGeneration { dispatch(.cancel, generation: generation) }
                return Unmanaged.passUnretained(event)
            }

            if IsSecureEventInputEnabled() {
                let cancelledGeneration = state.withLock { state -> UInt64? in
                    guard state.activeTrigger != nil else { return nil }
                    state.activeTrigger = nil
                    state.activeModifier = nil
                    return state.sessionGeneration
                }
                if let generation = cancelledGeneration { dispatch(.cancel, generation: generation) }
                return Unmanaged.passUnretained(event)
            }

            switch type {
            case .flagsChanged:
                let released = state.withLock { state -> (AltTabTriggerModifier, UInt64)? in
                    guard state.isRunning, !state.isPaused, let mod = state.activeModifier else {
                        return nil
                    }
                    guard !AltTabEventTap.isModifierHeld(mod, flags: event.flags) else { return nil }
                    state.activeTrigger = nil
                    state.activeModifier = nil
                    return (mod, state.sessionGeneration)
                }
                if let (modifier, generation) = released {
                    dispatch(.modifierReleased(modifier), generation: generation)
                }
                return Unmanaged.passUnretained(event)

            case .keyDown:
                return handleKeyDown(event)

            default:
                return Unmanaged.passUnretained(event)
            }
        }

        private func handleKeyDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags

            enum Decision {
                case pass
                case consume(AltTabInput?, generation: UInt64)
            }

            let decision = state.withLock { state -> Decision in
                guard state.isRunning, !state.isPaused else { return .pass }

                if let trigger = AltTabEventTap.matchTrigger(
                    keyCode: keyCode, flags: flags, config: state.config)
                {
                    if state.activeTrigger != trigger.kind {
                        state.sessionGeneration &+= 1
                    }
                    state.activeTrigger = trigger.kind
                    state.activeModifier = trigger.modifier
                    return .consume(
                        .triggerPressed(
                            kind: trigger.kind, modifier: trigger.modifier,
                            backwards: trigger.backwards),
                        generation: state.sessionGeneration)
                }

                guard let activeTrigger = state.activeTrigger else { return .pass }
                let generation = state.sessionGeneration
                guard let action = AltTabEventTap.matchActiveKey(
                    keyCode: keyCode, flags: flags, triggerKind: activeTrigger)
                else {
                    // Swallow stray keys while the switcher is held so they never reach the app behind.
                    return .consume(nil, generation: generation)
                }

                switch action {
                case .step(let direction):
                    return .consume(.step(direction), generation: generation)
                case .confirm:
                    state.activeTrigger = nil
                    state.activeModifier = nil
                    return .consume(.confirm, generation: generation)
                case .cancel:
                    state.activeTrigger = nil
                    state.activeModifier = nil
                    return .consume(.cancel, generation: generation)
                case .action(let key):
                    return .consume(.actionKey(key), generation: generation)
                }
            }

            switch decision {
            case .pass:
                return Unmanaged.passUnretained(event)
            case .consume(let input, let generation):
                if let input { dispatch(input, generation: generation) }
                return nil
            }
        }

        private func dispatch(_ input: AltTabInput, generation: UInt64) {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isRunning else { return }
                    self.onInput(input, generation)
                }
            }
        }
    }
}
