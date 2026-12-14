import AppKit
import Carbon.HIToolbox
@preconcurrency import IOKit.hidsystem
import Synchronization

private func keyboardLockTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<KeyboardLockTap.Session>.fromOpaque(userInfo).takeUnretainedValue()
        .handle(type, event)
}

@MainActor
final class KeyboardLockTap {
    /// Marker on synthetic modifier releases so this tap never swallows its own cleanup event.
    nonisolated static let syntheticTag: Int64 = 0x5459_434B

    struct Installer: Sendable {
        let create:
            @Sendable (
                CGEventTapLocation, CGEventTapPlacement, CGEventTapOptions, CGEventMask,
                CGEventTapCallBack, UnsafeMutableRawPointer?
            ) -> CFMachPort?
        let enable: @Sendable (CFMachPort, Bool) -> Void
        let postModifierRelease: @Sendable () -> Void

        static let hid = Installer(
            create: {
                CGEvent.tapCreate(
                    tap: $0, place: $1, options: $2, eventsOfInterest: $3, callback: $4,
                    userInfo: $5)
            },
            enable: { CGEvent.tapEnable(tap: $0, enable: $1) },
            postModifierRelease: { KeyboardLockTap.postModifierRelease() })
    }

    private let installer: Installer
    private var session: Session?

    init(installer: Installer = .hid) {
        self.installer = installer
    }

    isolated deinit {
        stop()
    }

    var isInstalled: Bool { session != nil }

    @discardableResult
    func install() -> Bool {
        guard session == nil else { return true }
        guard let session = Session(installer: installer) else { return false }
        self.session = session
        installer.postModifierRelease()
        return true
    }

    func stop() {
        session?.stop()
        session = nil
    }

    nonisolated static func shouldSuppressSystemDefined(_ event: CGEvent) -> Bool {
        NSEvent(cgEvent: event)?.subtype.rawValue == Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS)
    }

    nonisolated static func postModifierRelease() {
        guard let event = CGEvent(source: nil) else { return }
        event.type = .flagsChanged
        event.flags = []
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(kVK_Command))
        event.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
        event.post(tap: .cghidEventTap)
    }

    fileprivate final class Session: Sendable {
        // Core Foundation allows cross-thread port and run-loop calls; only the worker runs the loop.
        private struct Installation: @unchecked Sendable {
            let port: CFMachPort
            var runLoop: CFRunLoop?
        }

        private struct State {
            var isActive = true
            var installation: Installation?
        }

        private let state = Mutex(State())
        private let installer: Installer

        init?(installer: Installer) {
            self.installer = installer
            let mask: CGEventMask =
                (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.keyUp.rawValue)
                | (1 << CGEventType.flagsChanged.rawValue)
                | (1 << UInt64(NX_SYSDEFINED))
            guard
                let port = installer.create(
                    .cghidEventTap, .headInsertEventTap, .defaultTap, mask,
                    keyboardLockTapCallback, Unmanaged.passUnretained(self).toOpaque())
            else { return nil }
            state.withLock { $0.installation = Installation(port: port) }
            let thread = Thread { [self] in run() }
            thread.name = "com.tinycast.clean-keyboard"
            thread.qualityOfService = .userInteractive
            thread.start()
        }

        func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
            let unchanged = Unmanaged.passUnretained(event)
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                state.withLock { state in
                    guard state.isActive, let port = state.installation?.port else { return }
                    installer.enable(port, true)
                }
                return unchanged
            }
            if event.getIntegerValueField(.eventSourceUserData) == KeyboardLockTap.syntheticTag {
                return unchanged
            }
            if type.rawValue == UInt32(NX_SYSDEFINED) {
                return KeyboardLockTap.shouldSuppressSystemDefined(event) ? nil : unchanged
            }
            return nil
        }

        func stop() {
            state.withLock { state in
                state.isActive = false
                guard let runLoop = state.installation?.runLoop else { return }
                CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
                    CFRunLoopStop(CFRunLoopGetCurrent())
                }
                CFRunLoopWakeUp(runLoop)
            }
        }

        private func run() {
            autoreleasepool {
                guard let port = state.withLock({ $0.installation?.port }) else { return }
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
                    guard state.isActive else { return false }
                    state.installation?.runLoop = runLoop
                    return true
                }
                guard shouldRun else { return }
                CFRunLoopRun()
            }
        }
    }
}
