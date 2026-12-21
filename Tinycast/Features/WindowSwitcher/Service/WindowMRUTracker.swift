import AppKit
@preconcurrency import ApplicationServices

@MainActor
private func windowMRUObserverCallback(
    _: AXObserver, element: AXUIElement, _: CFString, refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let tracker = Unmanaged<WindowMRUTracker>.fromOpaque(refcon).takeUnretainedValue()
    tracker.handleFocusedElement(element)
}

/// Tracks per-window MRU order from activation, AX focus changes, and initial window z-order.
@MainActor
final class WindowMRUTracker {
    struct ActiveFocus: Equatable, Sendable {
        let windowID: UInt32?
        let pid: pid_t
    }

    private struct PendingSwitch {
        let windowID: UInt32?
        let pid: pid_t
        let deadline: ContinuousClock.Instant
    }

    private static let maxWindowEntries = 256
    private static let maxAppEntries = 64
    private static let switchGraceDuration: Duration = .milliseconds(400)

    private let now: () -> ContinuousClock.Instant
    private var windowOrder: [UInt32] = []
    private var appOrder: [pid_t] = []
    private var dirtyWindows: Set<UInt32> = []
    private var pendingSwitch: PendingSwitch?
    private var workspaceObservers: [NotificationToken] = []
    private var activeObserver: AXObserver?
    private var observedPID: pid_t?
    private var isRunning = false

    init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
    }

    isolated deinit {
        stop()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        seedFromWindowServer()

        let center = NSWorkspace.shared.notificationCenter
        let activateToken = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app else { return }
                self.handleActivatedApp(app)
            }
        }
        let spaceToken = center.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let front = NSWorkspace.shared.frontmostApplication else { return }
                self.handleActivatedApp(front)
            }
        }
        let terminateToken = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid else { return }
                self.removeApp(pid: pid)
            }
        }
        workspaceObservers = [
            NotificationToken(activateToken, center: center),
            NotificationToken(spaceToken, center: center),
            NotificationToken(terminateToken, center: center)
        ]

        if let front = NSWorkspace.shared.frontmostApplication {
            handleActivatedApp(front)
        }
    }

    func stop() {
        isRunning = false
        workspaceObservers.removeAll()
        detachActiveObserver()
        pendingSwitch = nil
        dirtyWindows.removeAll()
    }

    func recordFocus(windowID: UInt32?, pid: pid_t) {
        promoteApp(pid)
        if let windowID, windowID != 0 {
            promoteWindow(windowID)
        }
    }

    /// Records a switcher-initiated commit and guards it briefly while macOS finishes raising it.
    func recordCommittedFocus(windowID: UInt32?, pid: pid_t) {
        recordFocus(windowID: windowID, pid: pid)
        pendingSwitch = PendingSwitch(
            windowID: windowID, pid: pid, deadline: now() + Self.switchGraceDuration)
    }

    func recordObservedFocus(windowID: UInt32?, pid: pid_t, frontmostPID: pid_t?) {
        if let frontmostPID, frontmostPID != pid { return }
        if let pending = activePendingSwitch() {
            if pending.pid == pid {
                // Ignore the app's old main window while the newly raised window settles.
                guard pending.windowID == nil || windowID == pending.windowID else { return }
                pendingSwitch = nil
            } else {
                pendingSwitch = nil
            }
        }
        recordFocus(windowID: windowID, pid: pid)
    }

    /// Reconciles MRU with the actually focused window right before sweeping for AltTab.
    func syncFrontmostWindow(frontApp: NSRunningApplication?) -> ActiveFocus? {
        let regularFrontApp = frontApp.flatMap { app -> NSRunningApplication? in
            guard !app.isTerminated,
                app.activationPolicy == .regular,
                app.bundleIdentifier != Bundle.main.bundleIdentifier
            else { return nil }
            return app
        }
        if let pid = regularFrontApp?.processIdentifier {
            attachObserver(to: pid)
        }
        return syncFrontmost(
            frontPID: regularFrontApp?.processIdentifier,
            resolveWindowID: { self.focusedSwitchableWindowID(for: $0) })
    }

    func syncFrontmost(
        frontPID: pid_t?, resolveWindowID: (pid_t) -> UInt32?
    ) -> ActiveFocus? {
        if let pending = activePendingSwitch() {
            guard let frontPID, frontPID == pending.pid else {
                return ActiveFocus(windowID: pending.windowID, pid: pending.pid)
            }
            let resolved = resolveWindowID(pending.pid)
            if pending.windowID == nil || resolved == pending.windowID {
                pendingSwitch = nil
            }
            let effectiveID = pending.windowID ?? resolved
            if let effectiveID { recordFocus(windowID: effectiveID, pid: pending.pid) }
            return ActiveFocus(windowID: effectiveID, pid: pending.pid)
        }

        guard let frontPID, let windowID = resolveWindowID(frontPID) else { return nil }
        recordFocus(windowID: windowID, pid: frontPID)
        return ActiveFocus(windowID: windowID, pid: frontPID)
    }

    func removeWindow(windowID: UInt32) {
        windowOrder.removeAll { $0 == windowID }
        dirtyWindows.remove(windowID)
        if pendingSwitch?.windowID == windowID { pendingSwitch = nil }
    }

    func consumeDirtyWindows() -> Set<UInt32> {
        var result = dirtyWindows
        if let frontmost = windowOrder.first { result.insert(frontmost) }
        dirtyWindows.removeAll()
        return result
    }

    func rank(
        windowID: UInt32?, pid: pid_t, fallbackWindowRanks: [UInt32: Int],
        fallbackAppRanks: [pid_t: Int]
    ) -> Int {
        if let windowID, let index = windowOrder.firstIndex(of: windowID) {
            return index
        }
        if let windowID, let fallback = fallbackWindowRanks[windowID] {
            return 10_000 + fallback
        }
        if let appIndex = appOrder.firstIndex(of: pid) {
            return 20_000 + appIndex
        }
        if let appFallback = fallbackAppRanks[pid] {
            return 30_000 + appFallback
        }
        return .max
    }

    // MARK: - Observation

    fileprivate func handleFocusedElement(_ element: AXUIElement) {
        guard isRunning else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard pid != 0, Self.isSwitchableWindow(element),
            let windowID = AXWindowAccess.windowID(of: element)
        else { return }
        recordObservedFocus(
            windowID: windowID, pid: pid,
            frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    private func handleActivatedApp(_ app: NSRunningApplication) {
        guard isRunning, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        let pid = app.processIdentifier
        attachObserver(to: pid)
        let windowID = focusedSwitchableWindowID(for: pid)
        recordObservedFocus(
            windowID: windowID, pid: pid,
            frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    private func removeApp(pid: pid_t) {
        appOrder.removeAll { $0 == pid }
        if pendingSwitch?.pid == pid { pendingSwitch = nil }
        if observedPID == pid { detachActiveObserver() }
    }

    private func activePendingSwitch() -> PendingSwitch? {
        guard let pending = pendingSwitch else { return nil }
        guard now() < pending.deadline else {
            pendingSwitch = nil
            return nil
        }
        return pending
    }

    private func focusedSwitchableWindowID(for pid: pid_t) -> UInt32? {
        guard Permissions.isAccessibilityTrusted() else { return nil }
        let application = AXWindowAccess.application(for: pid, timeout: 0.2)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let window = AXWindowAccess.element(application, attribute),
                Self.isSwitchableWindow(window),
                let windowID = AXWindowAccess.windowID(of: window)
            {
                return windowID
            }
        }
        if let windows = try? AXWindowAccess.windows(in: application) {
            for window in windows {
                let isMinimized = AXWindowAccess.bool(window, kAXMinimizedAttribute) == true
                guard !isMinimized, Self.isSwitchableWindow(window),
                    let windowID = AXWindowAccess.windowID(of: window)
                else { continue }
                return windowID
            }
        }
        return nil
    }

    private static func isSwitchableWindow(_ window: AXUIElement) -> Bool {
        let isMinimized = AXWindowAccess.bool(window, kAXMinimizedAttribute) == true
        return WindowSwitchPolicy.isSwitchable(
            isStandardWindow: AXWindowAccess.string(window, kAXSubroleAttribute)
                == (kAXStandardWindowSubrole as String),
            isMinimized: isMinimized,
            canMinimize: AXWindowAccess.element(window, kAXMinimizeButtonAttribute) != nil)
    }

    private func attachObserver(to pid: pid_t) {
        guard observedPID != pid else { return }
        detachActiveObserver()
        guard Permissions.isAccessibilityTrusted() else { return }

        var observer: AXObserver?
        guard
            AXObserverCreate(
                pid,
                { @MainActor observer, element, notification, refcon in
                    windowMRUObserverCallback(
                        observer, element: element, notification, refcon: refcon)
                },
                &observer) == .success, let observer
        else { return }

        let application = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(
            observer, application, kAXFocusedWindowChangedNotification as CFString, refcon)
        AXObserverAddNotification(
            observer, application, kAXMainWindowChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        activeObserver = observer
        observedPID = pid
    }

    private func detachActiveObserver() {
        if let activeObserver {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(), AXObserverGetRunLoopSource(activeObserver), .defaultMode)
        }
        activeObserver = nil
        observedPID = nil
    }

    private func seedFromWindowServer() {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let listing = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for entry in listing {
            guard entry[kCGWindowLayer as String] as? Int == 0,
                let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                pid != ownPID,
                let number = entry[kCGWindowNumber as String] as? UInt32,
                number != 0
            else { continue }
            if !windowOrder.contains(number), windowOrder.count < Self.maxWindowEntries {
                windowOrder.append(number)
            }
            if !appOrder.contains(pid), appOrder.count < Self.maxAppEntries {
                appOrder.append(pid)
            }
        }
    }

    private func promoteWindow(_ windowID: UInt32) {
        if let previous = windowOrder.first, previous != windowID {
            dirtyWindows.insert(previous)
        }
        dirtyWindows.insert(windowID)
        windowOrder.removeAll { $0 == windowID }
        windowOrder.insert(windowID, at: 0)
        if windowOrder.count > Self.maxWindowEntries {
            windowOrder.removeLast(windowOrder.count - Self.maxWindowEntries)
        }
    }

    private func promoteApp(_ pid: pid_t) {
        appOrder.removeAll { $0 == pid }
        appOrder.insert(pid, at: 0)
        if appOrder.count > Self.maxAppEntries {
            appOrder.removeLast(appOrder.count - Self.maxAppEntries)
        }
    }
}
