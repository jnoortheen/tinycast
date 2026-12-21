import AppKit
import SwiftUI

@MainActor
final class AltTabCoordinator {
    private let settings: AppSettings
    private let session: AltTabSession
    private let mruTracker: WindowMRUTracker
    private let thumbnailService: WindowThumbnailService
    private let paletteCoordinator: PaletteCoordinator
    private unowned let core: AppCore

    private let eventTap = AltTabEventTap()
    private let panel = AltTabPanel()
    private var hostingView: NSHostingView<AnyView>?
    private var stateMachine = AltTabStateMachine()
    private var showDelayTask: Task<Void, Never>?
    private var outsideClickMonitor: Any?
    private var targetScreen: NSScreen?
    private var pendingCaptureTargets: [WindowThumbnailService.CaptureTarget] = []
    private var pendingCaptureMaxPixel = 440

    var configuration = AltTabConfiguration()

    weak var healthTicker: HealthTicker? {
        didSet { eventTap.healthTicker = healthTicker }
    }

    init(
        settings: AppSettings,
        session: AltTabSession,
        mruTracker: WindowMRUTracker,
        thumbnailService: WindowThumbnailService,
        paletteCoordinator: PaletteCoordinator,
        core: AppCore
    ) {
        self.settings = settings
        self.session = session
        self.mruTracker = mruTracker
        self.thumbnailService = thumbnailService
        self.paletteCoordinator = paletteCoordinator
        self.core = core

        eventTap.onInput = { [weak self] input in
            self?.handleInput(input)
        }
        session.onWindowsRemoved = { [weak self] firstRemovedIndex, remainingCount in
            guard let self else { return }
            if remainingCount > 0 { self.refreshLayoutAfterRemoval() }
            self.handleInput(.windowRemoved(at: firstRemovedIndex, remainingCount: remainingCount))
        }
    }

    func applyEnabled() {
        configuration = settings.altTabConfiguration
        let shouldRun = settings.navigationEnabled && settings.altTabEnabled && configuration.hasAnyTrigger
        guard shouldRun else {
            handleInput(.cancel)
            eventTap.stop()
            mruTracker.stop()
            return
        }
        mruTracker.start()
        stateMachine.showDelayMs = configuration.showDelayMs
        eventTap.updateConfig(tapConfig)
        eventTap.start(config: tapConfig)
    }

    func updateConfiguration(_ configuration: AltTabConfiguration) {
        self.configuration = configuration
        stateMachine.showDelayMs = configuration.showDelayMs
        eventTap.updateConfig(tapConfig)
        applyEnabled()
    }

    func setPaused(_ paused: Bool) {
        eventTap.setPaused(paused)
        if paused { handleInput(.cancel) }
    }

    private var tapConfig: AltTabEventTap.TriggerConfig {
        AltTabEventTap.TriggerConfig(
            optionTabEnabled: configuration.optionTabEnabled,
            replaceCommandTab: configuration.replaceCommandTab,
            activeAppShortcutEnabled: configuration.activeAppShortcutEnabled)
    }

    // MARK: - Event Handling

    private func handleInput(_ input: AltTabInput) {
        switch input {
        case .triggerPressed, .step, .windowRemoved:
            session.disarmHoverHighlight(pointerAt: NSEvent.mouseLocation)
        default:
            break
        }
        let effects = stateMachine.handle(input)
        for effect in effects {
            applyEffect(effect)
        }
    }

    private func applyEffect(_ effect: AltTabEffect) {
        switch effect {
        case .startSession(let sessionID, let kind, let backwards, let delayMs):
            startSession(sessionID: sessionID, kind: kind, backwards: backwards, delayMs: delayMs)
        case .presentOverlay:
            presentOverlay()
        case .updateSelection(let index):
            session.selectedIndex = index
        case .commitSelection(let index):
            commitSelection(at: index)
        case .performAction(let action, let index):
            performAction(action, at: index)
        case .dismiss:
            dismissOverlay()
        }
    }

    private func startSession(
        sessionID: Int, kind: AltTabTriggerKind, backwards: Bool, delayMs: Int
    ) {
        showDelayTask?.cancel()
        showDelayTask = nil

        guard Permissions.ensureAccessibility() else {
            eventTap.endSession()
            handleInput(.cancel)
            Task { await reportPermissionFailure() }
            return
        }

        if paletteCoordinator.isVisible {
            paletteCoordinator.hidePalette(restoreFocus: false)
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let activeFocus = mruTracker.syncFrontmostWindow(frontApp: frontApp)
        let mouseScreen = NSScreen.underCursor
        let activeScreen = screenForActiveWindow(frontApp: frontApp) ?? mouseScreen
        let target = resolveTargetScreen(mouse: mouseScreen, active: activeScreen)
        targetScreen = target

        let sweep = AltTabWindowSweep.snapshot(mruTracker: mruTracker)
        let context = AltTabFilterContext(
            trigger: kind,
            frontmostPID: activeFocus?.pid ?? frontApp?.processIdentifier,
            activeScreenID: activeScreen.flatMap(AXScreens.displayID),
            mouseScreenID: mouseScreen.flatMap(AXScreens.displayID))
        let filtered = AltTabFilter.apply(sweep.items, configuration: configuration, context: context)
        let frontmostIsFirst = Self.matchesFirstItem(filtered.first, activeFocus: activeFocus)

        let liveIDs = Set(sweep.items.compactMap(\.windowID))
        thumbnailService.prune(keeping: liveIDs)

        var seededThumbnails: [UInt32: NSImage] = [:]
        if configuration.showThumbnails {
            for item in filtered {
                guard let windowID = item.windowID,
                    let cached = thumbnailService.cachedImage(for: windowID)
                else { continue }
                seededThumbnails[windowID] = cached
            }
        }

        let visibleFrame = (target ?? NSScreen.primary)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let metrics = settings.interfaceSize.metrics
        let layout = AltTabGridGeometry.layout(
            itemCount: filtered.count, style: configuration.appearanceStyle,
            visibleFrame: visibleFrame, scale: metrics.scale)

        stateMachine.columns = layout.columns
        session.present(
            items: filtered,
            elements: sweep.elements,
            thumbnails: seededThumbnails,
            style: configuration.appearanceStyle,
            layout: layout,
            triggerKind: kind)

        // Defer capture until the overlay actually opens so quick switches cost zero ScreenCaptureKit work.
        pendingCaptureMaxPixel = min(440, max(280, Int((layout.itemSize.width * 2).rounded())))
        pendingCaptureTargets = filtered.compactMap { item in
            guard let windowID = item.windowID else { return nil }
            return WindowThumbnailService.CaptureTarget(
                windowID: windowID, title: item.title, size: item.frame?.size ?? .zero)
        }

        handleInput(
            .windowsLoaded(
                sessionID: sessionID, count: filtered.count, backwards: backwards,
                frontmostIsFirst: frontmostIsFirst))

        if delayMs > 0, stateMachine.isActive, !stateMachine.isVisible {
            showDelayTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled, let self else { return }
                self.handleInput(.showDelayElapsed(sessionID: sessionID))
            }
        }
    }

    private func presentOverlay() {
        guard !session.items.isEmpty, let layout = session.layout else {
            handleInput(.cancel)
            return
        }
        let metrics = settings.interfaceSize.metrics
        let rootView = AnyView(
            AltTabOverlayView(
                session: session,
                onSelect: { [weak self] index, commit in
                    self?.handleInput(.selectIndex(index, commit: commit))
                },
                onClose: { [weak self] item in
                    self?.closeItem(item)
                }
            )
            .environment(\.metrics, metrics)
        )

        if let hostingView {
            hostingView.rootView = rootView
        } else {
            let host = NSHostingView(rootView: rootView)
            // The coordinator solely owns the panel frame; SwiftUI must not resize it.
            host.sizingOptions = []
            hostingView = host
            panel.contentView = host
        }

        let visibleFrame = (targetScreen ?? NSScreen.underCursor ?? NSScreen.primary)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let origin = CGPoint(
            x: (visibleFrame.midX - layout.panelSize.width / 2).rounded(),
            y: (visibleFrame.midY - layout.panelSize.height / 2).rounded())
        panel.setFrame(CGRect(origin: origin, size: layout.panelSize), display: true)
        session.disarmHoverHighlight(pointerAt: NSEvent.mouseLocation)
        panel.orderFrontRegardless()
        session.setShowing(true)
        installOutsideClickMonitor()
        startDeferredThumbnailCapture()
    }

    private func commitSelection(at index: Int) {
        guard let item = session.item(at: index),
            let element = session.element(for: item.handle),
            !element.app.isTerminated
        else { return }
        // Hide the overlay before focusing so AppKit does not bounce focus back.
        dismissOverlay()
        if item.isHidden {
            AXWindowAccess.unhide(application: element.application, of: element.app)
        }
        if item.isMinimized {
            _ = AXWindowAccess.unminimize(element.window)
        }
        AXWindowAccess.focus(element.window, in: element.application, of: element.app)
        mruTracker.recordCommittedFocus(windowID: item.windowID, pid: item.pid)
    }

    private func performAction(_ action: AltTabActionKey, at index: Int) {
        guard let item = session.item(at: index),
            let element = session.element(for: item.handle),
            !element.app.isTerminated
        else { return }

        switch action {
        case .close:
            closeItem(item)
        case .minimize:
            guard !item.isMinimized, !AXWindowAccess.isFullScreen(element.window),
                AXWindowAccess.minimize(element.window)
            else { return }
            if configuration.showsMinimized {
                session.markMinimized(handle: item.handle)
            } else if let removal = session.removeItem(handle: item.handle) {
                refreshLayoutAfterRemoval()
                handleInput(.windowRemoved(at: removal.removedIndex, remainingCount: removal.remainingCount))
            }
        case .hide:
            if !element.app.hide() {
                AXWindowAccess.setHidden(true, application: element.application)
            }
            if configuration.showsHidden {
                session.markHidden(pid: item.pid)
            } else {
                session.removeWindows(of: item.pid)
                refreshLayoutAfterRemoval()
            }
        case .quit:
            element.app.terminate()
        }
    }

    private func closeItem(_ item: AltTabWindowItem) {
        guard let element = session.element(for: item.handle), !element.app.isTerminated else {
            return
        }
        guard AXWindowAccess.close(element.window) else { return }
        if let windowID = item.windowID {
            thumbnailService.evict(windowID: windowID)
            mruTracker.removeWindow(windowID: windowID)
        }
        guard let removal = session.removeItem(handle: item.handle) else { return }
        refreshLayoutAfterRemoval()
        handleInput(.windowRemoved(at: removal.removedIndex, remainingCount: removal.remainingCount))
    }

    private func refreshLayoutAfterRemoval() {
        guard !session.items.isEmpty, session.isShowing else { return }
        let visibleFrame = (targetScreen ?? NSScreen.underCursor ?? NSScreen.primary)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let metrics = settings.interfaceSize.metrics
        let layout = AltTabGridGeometry.layout(
            itemCount: session.items.count, style: configuration.appearanceStyle,
            visibleFrame: visibleFrame, scale: metrics.scale)
        stateMachine.columns = layout.columns
        session.layout = layout
        let origin = CGPoint(
            x: (visibleFrame.midX - layout.panelSize.width / 2).rounded(),
            y: (visibleFrame.midY - layout.panelSize.height / 2).rounded())
        panel.setFrame(CGRect(origin: origin, size: layout.panelSize), display: true)
    }

    private func dismissOverlay() {
        showDelayTask?.cancel()
        showDelayTask = nil
        pendingCaptureTargets = []
        thumbnailService.cancelCapture()
        removeOutsideClickMonitor()
        panel.orderOut(nil)
        eventTap.endSession()
        session.reset()
        targetScreen = nil
    }

    private func startDeferredThumbnailCapture() {
        guard configuration.showThumbnails,
            configuration.appearanceStyle == .thumbnails,
            Permissions.hasScreenRecording(),
            !pendingCaptureTargets.isEmpty
        else { return }
        let dirtyIDs = mruTracker.consumeDirtyWindows()
        let targets = pendingCaptureTargets.filter { target in
            dirtyIDs.contains(target.windowID)
                || thumbnailService.needsCapture(
                    windowID: target.windowID, title: target.title,
                    size: target.size == .zero ? nil : target.size)
        }
        pendingCaptureTargets = []
        guard !targets.isEmpty else { return }
        thumbnailService.captureThumbnails(for: targets, maxPixelDimension: pendingCaptureMaxPixel) {
            [weak self] windowID, image in
            self?.session.setThumbnail(image, for: windowID)
        }
    }

    // MARK: - Helpers

    private static func matchesFirstItem(
        _ first: AltTabWindowItem?, activeFocus: WindowMRUTracker.ActiveFocus?
    ) -> Bool {
        guard let first, !first.isMinimized, !first.isHidden, let activeFocus else { return false }
        if let activeWindowID = activeFocus.windowID, let firstWindowID = first.windowID {
            return firstWindowID == activeWindowID
        }
        return first.pid == activeFocus.pid
    }

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible else { return }
                let point = NSEvent.mouseLocation
                if !self.panel.frame.contains(point) {
                    self.handleInput(.cancel)
                }
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
    }

    private func resolveTargetScreen(mouse: NSScreen?, active: NSScreen?) -> NSScreen? {
        switch configuration.screenTarget {
        case .mouse: mouse ?? NSScreen.primary
        case .active: active ?? mouse ?? NSScreen.primary
        case .primary: NSScreen.primary ?? mouse
        }
    }

    private func screenForActiveWindow(frontApp: NSRunningApplication?) -> NSScreen? {
        guard let frontApp,
            frontApp.bundleIdentifier != Bundle.main.bundleIdentifier,
            Permissions.isAccessibilityTrusted()
        else { return nil }
        let application = AXWindowAccess.application(for: frontApp.processIdentifier, timeout: 0.2)
        guard let window = AXWindowAccess.targetWindow(in: application),
            let frame = AXWindowAccess.frame(of: window)
        else { return nil }
        let geometry = AXGeometry(screens: NSScreen.screens)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { geometry.flip($0.frame).contains(center) }
    }

    private func reportPermissionFailure() async {
        let openSettings = await core.reportFailure(
            title: Permissions.appControlRequired,
            message: String(localized: "Switching windows reads and raises other apps' windows."),
            symbol: "macwindow.on.rectangle",
            recovery: String(localized: "Open Settings"))
        if openSettings { Permissions.openAccessibilitySettings() }
    }
}
