import AppKit
import Foundation
import Synchronization
import Testing

@testable import Tinycast

@MainActor
@Suite
struct CleanKeyboardCoordinatorTests {
    private final class StubHUD: CleanKeyboardHUDControlling {
        var showCount = 0
        var dismissCount = 0
        var lastUnlock: (() -> Void)?
        var lastExtend: (() -> Void)?

        func show(
            session: CleanKeyboardSession,
            onExtend: @escaping () -> Void,
            onUnlock: @escaping () -> Void
        ) {
            showCount += 1
            lastExtend = onExtend
            lastUnlock = onUnlock
        }

        func dismiss() {
            dismissCount += 1
        }
    }

    private final class ClockBox {
        var now = Date(timeIntervalSinceReferenceDate: 50_000)
    }

    private final class TapBox: Sendable {
        private struct State {
            var refused = false
            var createdCount = 0
        }

        private let state = Mutex(State())

        var refusesNext: Bool {
            get { state.withLock { $0.refused } }
            set { state.withLock { $0.refused = newValue } }
        }

        var createdCount: Int { state.withLock { $0.createdCount } }

        @MainActor func makeTap() -> KeyboardLockTap {
            KeyboardLockTap(
                installer: KeyboardLockTap.Installer(
                    create: { [self] _, _, _, _, _, _ in
                        let shouldRefuse = state.withLock { state in
                            if state.refused {
                                state.refused = false
                                return true
                            }
                            state.createdCount += 1
                            return false
                        }
                        guard !shouldRefuse else { return nil }
                        var context = CFMachPortContext()
                        return CFMachPortCreate(
                            kCFAllocatorDefault, { _, _, _, _ in }, &context, nil)
                    },
                    enable: { _, _ in },
                    postModifierRelease: {}))
        }
    }

    private let defaults: ScratchDefaults
    private let scratchDir: ScratchDirectory
    private let settings: AppSettings
    private let session = CleanKeyboardSession()
    private let clockBox = ClockBox()
    private let tapBox = TapBox()
    private let hud = StubHUD()

    init() throws {
        defaults = try ScratchDefaults("clean-keyboard")
        scratchDir = try ScratchDirectory("clean-keyboard")
        settings = AppSettings(defaults: defaults.defaults, domain: defaults.name)
    }

    private func makeCoordinator(
        hasAccessibility: @escaping @MainActor () -> Bool = { true },
        requestAccessibility: @escaping @MainActor () -> Bool = { true },
        messages: @escaping @MainActor (String, DialogTone) -> Void = { _, _ in }
    ) -> CleanKeyboardCoordinator {
        let ranking = LauncherRankingStore(
            fileURL: scratchDir.url.appendingPathComponent("ranking.json"))
        let appIndex = AppIndex(ranking: ranking, aliases: AliasStore())
        let paletteCoordinator = PaletteCoordinator(
            palette: PaletteState(), settings: settings, appIndex: appIndex,
            fileSearch: FileSearchSession(searchOperation: { _, _ in [] }),
            menuSearch: MenuSearchSession(), windowSwitch: WindowSwitchSession(),
            windowController: PaletteWindowController(core: AppCore.shared))
        return CleanKeyboardCoordinator(
            session: session,
            settings: settings,
            paletteCoordinator: paletteCoordinator,
            core: AppCore.shared,
            makeTap: { [tapBox] in tapBox.makeTap() },
            hud: hud,
            clock: { [clockBox] in clockBox.now },
            showMessage: messages,
            hasAccessibility: hasAccessibility,
            requestAccessibility: requestAccessibility,
            openAccessibilitySettings: {})
    }

    @Test func lockShowsHUDRemembersDurationAndUnlocksOnExpiry() {
        var announced: [(String, DialogTone)] = []
        let coordinator = makeCoordinator(messages: { announced.append(($0, $1)) })

        #expect(coordinator.lock(for: 45))
        #expect(session.state.isLocked)
        #expect(session.lastDuration == 45)
        #expect(tapBox.createdCount == 1)
        #expect(hud.showCount == 1)

        clockBox.now = clockBox.now.addingTimeInterval(20)
        coordinator.advance(to: clockBox.now)
        #expect(session.state.isLocked)
        #expect(session.remaining == 25)
        #expect(hud.dismissCount == 0)

        clockBox.now = clockBox.now.addingTimeInterval(25)
        coordinator.advance(to: clockBox.now)
        #expect(!session.state.isLocked)
        #expect(hud.dismissCount == 1)
        #expect(announced.count == 1)
        #expect(announced.first?.1 == .success)
    }

    @Test func unlockAndExtendCallbacksDriveActiveLock() {
        var announced = 0
        let coordinator = makeCoordinator(messages: { _, _ in announced += 1 })

        #expect(coordinator.lock(for: 15))
        hud.lastExtend?()
        #expect(session.remaining == 30)

        hud.lastUnlock?()
        #expect(!session.state.isLocked)
        #expect(hud.dismissCount == 1)
        #expect(announced == 1)
    }

    @Test func doesNotLockWithoutAccessibilityPermission() {
        let coordinator = makeCoordinator(
            hasAccessibility: { false }, requestAccessibility: { false })
        #expect(!coordinator.lock(for: 30))
        #expect(!session.state.isLocked)
        #expect(hud.showCount == 0)
        #expect(tapBox.createdCount == 0)
    }

    @Test func doesNotLockWhenTapCreationFails() {
        tapBox.refusesNext = true
        let coordinator = makeCoordinator()
        #expect(!coordinator.lock(for: 30))
        #expect(!session.state.isLocked)
        #expect(hud.showCount == 0)
    }

    @Test func prepareForTerminationUnlocksWithoutAnnouncement() {
        var announced = 0
        let coordinator = makeCoordinator(messages: { _, _ in announced += 1 })
        #expect(coordinator.lock(for: 30))

        coordinator.prepareForTermination()
        #expect(!session.state.isLocked)
        #expect(hud.dismissCount == 1)
        #expect(announced == 0)
    }
}
