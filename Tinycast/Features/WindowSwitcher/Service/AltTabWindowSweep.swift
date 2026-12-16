import AppKit
@preconcurrency import ApplicationServices

@MainActor
enum AltTabWindowSweep {
    private static let sweepTimeout: Float = 0.2

    struct Snapshot {
        var items: [AltTabWindowItem]
        var elements: [Int: WindowSwitchSweep.Element]
    }

    private struct ServerListing {
        var onScreenWindowIDs: Set<UInt32> = []
        var windowRanks: [UInt32: Int] = [:]
        var appRanks: [pid_t: Int] = [:]
    }

    static func snapshot(mruTracker: WindowMRUTracker) -> Snapshot {
        let listing = serverListing()
        let geometry = AXGeometry(screens: NSScreen.screens)
        let screenFrames: [(id: UInt32, frame: CGRect)] = NSScreen.screens.compactMap { screen in
            guard let id = AXScreens.displayID(screen) else { return nil }
            return (id, geometry.flip(screen.frame))
        }

        var items: [AltTabWindowItem] = []
        var elements: [Int: WindowSwitchSweep.Element] = [:]

        for app in WindowInventory.candidates() {
            guard let bundleID = app.bundleIdentifier else { continue }
            let pid = app.processIdentifier
            let application = AXWindowAccess.application(for: pid, timeout: sweepTimeout)
            guard Permissions.canControl(app), let windows = try? AXWindowAccess.windows(in: application)
            else { continue }
            let iconURL = app.bundleURL
            let iconStamp = iconURL.map(FileIconStamp.value(for:)) ?? 0
            let isHidden = app.isHidden

            for window in windows {
                AXUIElementSetMessagingTimeout(window, sweepTimeout)
                let isMinimized = AXWindowAccess.bool(window, kAXMinimizedAttribute) == true
                guard isSwitchable(window, minimized: isMinimized) else { continue }

                let windowID = AXWindowAccess.windowID(of: window)
                let frame = AXWindowAccess.frame(of: window)
                let isFullScreen = AXWindowAccess.isFullScreen(window)
                let isOnActiveSpace = windowID.map { listing.onScreenWindowIDs.contains($0) } ?? false
                let screenID = frame.flatMap { resolveScreenID(for: $0, in: screenFrames) }
                let rank = mruTracker.rank(
                    windowID: windowID, pid: pid,
                    fallbackWindowRanks: listing.windowRanks,
                    fallbackAppRanks: listing.appRanks)
                let handle = items.count

                items.append(
                    AltTabWindowItem(
                        handle: handle,
                        windowID: windowID,
                        pid: pid,
                        bundleID: bundleID,
                        appName: app.localizedName ?? bundleID,
                        title: AXWindowAccess.string(window, kAXTitleAttribute) ?? "",
                        iconURL: iconURL,
                        iconStamp: iconStamp,
                        frame: frame,
                        isMinimized: isMinimized,
                        isHidden: isHidden,
                        isFullScreen: isFullScreen,
                        isOnActiveSpace: isOnActiveSpace,
                        screenID: screenID,
                        mruRank: rank))
                elements[handle] = WindowSwitchSweep.Element(
                    app: app, application: application, window: window)
            }
        }
        return Snapshot(items: items, elements: elements)
    }

    private static func isSwitchable(_ window: AXUIElement, minimized: Bool) -> Bool {
        WindowSwitchPolicy.isSwitchable(
            isStandardWindow: AXWindowAccess.string(window, kAXSubroleAttribute)
                == (kAXStandardWindowSubrole as String),
            isMinimized: minimized,
            canMinimize: AXWindowAccess.element(window, kAXMinimizeButtonAttribute) != nil)
    }

    private static func serverListing() -> ServerListing {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return ServerListing() }

        var result = ServerListing()
        for entry in raw {
            guard entry[kCGWindowLayer as String] as? Int == 0,
                let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                let windowID = entry[kCGWindowNumber as String] as? UInt32,
                windowID != 0
            else { continue }
            result.onScreenWindowIDs.insert(windowID)
            if result.windowRanks[windowID] == nil {
                result.windowRanks[windowID] = result.windowRanks.count
            }
            if result.appRanks[pid] == nil {
                result.appRanks[pid] = result.appRanks.count
            }
        }
        return result
    }

    private static func resolveScreenID(
        for frame: CGRect, in screens: [(id: UInt32, frame: CGRect)]
    ) -> UInt32? {
        var bestID: UInt32?
        var bestArea: CGFloat = 0
        for screen in screens {
            let intersection = frame.intersection(screen.frame)
            guard !intersection.isNull else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestID = screen.id
            }
        }
        if let bestID { return bestID }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return screens.first { $0.frame.contains(center) }?.id
    }
}
