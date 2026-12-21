import Carbon.HIToolbox
import CoreGraphics
import Testing

@testable import Tinycast

struct AltTabServicesTests {
    @Test func defaultsUseCommandTabAndKeepOptionTabDisabled() {
        let modelDefaults = AltTabConfiguration()
        #expect(modelDefaults.replaceCommandTab)
        #expect(!modelDefaults.optionTabEnabled)

        let tapDefaults = AltTabEventTap.TriggerConfig()
        #expect(tapDefaults.replaceCommandTab)
        #expect(!tapDefaults.optionTabEnabled)

        let cmdTab = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_Tab), flags: .maskCommand, config: tapDefaults)
        #expect(cmdTab?.kind == .allWindows)
        #expect(cmdTab?.modifier == .command)
        #expect(cmdTab?.backwards == false)

        let cmdShiftTab = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_Tab), flags: [.maskCommand, .maskShift], config: tapDefaults)
        #expect(cmdShiftTab?.kind == .allWindows)
        #expect(cmdShiftTab?.modifier == .command)
        #expect(cmdShiftTab?.backwards == true)

        let optTab = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_Tab), flags: .maskAlternate, config: tapDefaults)
        #expect(optTab == nil)
    }

    @Test func matchTriggerHonorsConfiguredShortcutsAndRejectsExtraModifiers() {
        let defaultConfig = AltTabEventTap.TriggerConfig(
            optionTabEnabled: true, replaceCommandTab: false, activeAppShortcutEnabled: true)

        let optionTab = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_Tab), flags: .maskAlternate, config: defaultConfig)
        #expect(optionTab?.kind == .allWindows)
        #expect(optionTab?.modifier == .option)
        #expect(optionTab?.backwards == false)

        let optionShiftTab = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_Tab), flags: [.maskAlternate, .maskShift], config: defaultConfig)
        #expect(optionShiftTab?.backwards == true)

        let commandTabDisabled = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_Tab), flags: .maskCommand, config: defaultConfig)
        #expect(commandTabDisabled == nil)

        let extraControl = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_Tab), flags: [.maskAlternate, .maskControl], config: defaultConfig)
        #expect(extraControl == nil)

        let activeApp = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_ANSI_Grave), flags: .maskAlternate, config: defaultConfig)
        #expect(activeApp?.kind == .activeApp)
        #expect(activeApp?.modifier == .option)

        let commandConfig = AltTabEventTap.TriggerConfig(
            optionTabEnabled: false, replaceCommandTab: true, activeAppShortcutEnabled: false)
        let commandTab = AltTabEventTap.matchTrigger(
            keyCode: Int64(kVK_Tab), flags: .maskCommand, config: commandConfig)
        #expect(commandTab?.kind == .allWindows)
        #expect(commandTab?.modifier == .command)
    }

    @Test func matchActiveKeyMapsNavigationAndActions() {
        #expect(
            AltTabEventTap.matchActiveKey(
                keyCode: Int64(kVK_LeftArrow), flags: .maskAlternate, triggerKind: .allWindows)
                == .step(.left))
        #expect(
            AltTabEventTap.matchActiveKey(
                keyCode: Int64(kVK_ANSI_Grave), flags: [.maskAlternate, .maskShift],
                triggerKind: .activeApp) == .step(.previous))
        #expect(
            AltTabEventTap.matchActiveKey(
                keyCode: Int64(kVK_Escape), flags: .maskAlternate, triggerKind: .allWindows)
                == .cancel)
        #expect(
            AltTabEventTap.matchActiveKey(
                keyCode: Int64(kVK_Return), flags: .maskAlternate, triggerKind: .allWindows)
                == .confirm)
        #expect(
            AltTabEventTap.matchActiveKey(
                keyCode: Int64(kVK_ANSI_W), flags: .maskAlternate, triggerKind: .allWindows)
                == .action(.close))
        #expect(
            AltTabEventTap.matchActiveKey(
                keyCode: Int64(kVK_ANSI_M), flags: .maskAlternate, triggerKind: .allWindows)
                == .action(.minimize))
        #expect(
            AltTabEventTap.matchActiveKey(
                keyCode: Int64(kVK_ANSI_H), flags: .maskAlternate, triggerKind: .allWindows)
                == .action(.hide))
        #expect(
            AltTabEventTap.matchActiveKey(
                keyCode: Int64(kVK_ANSI_Q), flags: .maskAlternate, triggerKind: .allWindows)
                == .action(.quit))
    }

    @Test func thumbnailCacheEvictsLeastRecentlyUsedAndPrunesStale() throws {
        var cache = AltTabThumbnailCache(capacity: 2)
        let image = try #require(makeTestImage())

        cache.insert(image, for: 10)
        cache.insert(image, for: 20)
        // Touch 10 so 20 becomes least recently used.
        #expect(cache.image(for: 10) != nil)

        cache.insert(image, for: 30)
        #expect(cache.count == 2)
        #expect(cache.cachedIDs == [10, 30])

        cache.prune(keeping: [30])
        #expect(cache.cachedIDs == [30])

        cache.remove(windowID: 30)
        #expect(cache.count == 0)
    }

    @Test func thumbnailCacheInvalidatesOnTitleOrSizeChange() throws {
        var cache = AltTabThumbnailCache(capacity: 4)
        let image = try #require(makeTestImage())

        cache.insert(image, for: 10, title: "Docs", size: CGSize(width: 800, height: 600))
        #expect(!cache.needsCapture(windowID: 10, title: "Docs", size: CGSize(width: 800, height: 600)))
        #expect(!cache.needsCapture(windowID: 10, title: "Docs", size: CGSize(width: 801, height: 600)))
        #expect(cache.needsCapture(windowID: 10, title: "Updated", size: CGSize(width: 800, height: 600)))
        #expect(cache.needsCapture(windowID: 10, title: "Docs", size: CGSize(width: 1024, height: 600)))
        #expect(cache.needsCapture(windowID: 99, title: "Docs", size: nil))
    }

    @MainActor
    @Test func mruTrackerPrioritizesRecordedFocusOverFallbacks() {
        let tracker = WindowMRUTracker()
        tracker.recordFocus(windowID: 500, pid: 50)
        tracker.recordFocus(windowID: 600, pid: 60)

        let rank600 = tracker.rank(
            windowID: 600, pid: 60, fallbackWindowRanks: [500: 0, 600: 1], fallbackAppRanks: [:])
        let rank500 = tracker.rank(
            windowID: 500, pid: 50, fallbackWindowRanks: [500: 0, 600: 1], fallbackAppRanks: [:])
        let rankFallback = tracker.rank(
            windowID: 700, pid: 70, fallbackWindowRanks: [700: 0], fallbackAppRanks: [:])

        #expect(rank600 < rank500)
        #expect(rank500 < rankFallback)

        let firstDirty = tracker.consumeDirtyWindows()
        #expect(firstDirty == [500, 600])

        // After consuming, only the active frontmost window remains marked dirty for next summon.
        let secondDirty = tracker.consumeDirtyWindows()
        #expect(secondDirty == [600])
    }

    @MainActor
    @Test func mruTrackerGuardsPendingCommitAndSyncsNewFrontmostWindow() {
        var clock = ContinuousClock.now
        let tracker = WindowMRUTracker(now: { clock })
        tracker.recordFocus(windowID: 500, pid: 50)
        tracker.recordCommittedFocus(windowID: 602, pid: 60)

        // Late activation reporting the app's old main window must not demote the committed window.
        tracker.recordObservedFocus(windowID: 601, pid: 60, frontmostPID: 60)
        // Outgoing app firing a focus change while no longer frontmost must be ignored.
        tracker.recordObservedFocus(windowID: 500, pid: 50, frontmostPID: 60)
        // Rapid second Cmd+Tab before macOS updates frontmostApplication keeps the committed target first.
        let pendingFocus = tracker.syncFrontmost(frontPID: 50, resolveWindowID: { _ in 500 })
        #expect(pendingFocus == WindowMRUTracker.ActiveFocus(windowID: 602, pid: 60))

        let rank602 = tracker.rank(
            windowID: 602, pid: 60, fallbackWindowRanks: [:], fallbackAppRanks: [:])
        let rank500 = tracker.rank(
            windowID: 500, pid: 50, fallbackWindowRanks: [:], fallbackAppRanks: [:])
        let rank601 = tracker.rank(
            windowID: 601, pid: 60, fallbackWindowRanks: [:], fallbackAppRanks: [:])
        #expect(rank602 < rank500)
        #expect(rank500 < rank601)

        // After the settle window expires, a newly focused window is promoted ahead of older ones.
        clock += .milliseconds(500)
        let syncedFocus = tracker.syncFrontmost(frontPID: 70, resolveWindowID: { _ in 700 })
        #expect(syncedFocus == WindowMRUTracker.ActiveFocus(windowID: 700, pid: 70))

        let rank700 = tracker.rank(
            windowID: 700, pid: 70, fallbackWindowRanks: [:], fallbackAppRanks: [:])
        let nextRank602 = tracker.rank(
            windowID: 602, pid: 60, fallbackWindowRanks: [:], fallbackAppRanks: [:])
        #expect(rank700 < nextRank602)
    }

    @MainActor
    @Test func sessionDisarmsHoverUntilPointerMovesDeliberately() {
        let session = AltTabSession()
        session.disarmHoverHighlight(pointerAt: CGPoint(x: 500, y: 400))

        #expect(!session.shouldSelectOnHover(pointerAt: CGPoint(x: 500, y: 400)))
        #expect(!session.shouldSelectOnHover(pointerAt: CGPoint(x: 502, y: 401)))
        #expect(session.shouldSelectOnHover(pointerAt: CGPoint(x: 510, y: 400)))

        // Keyboard stepping re-disarms hover at the current pointer location.
        session.disarmHoverHighlight(pointerAt: CGPoint(x: 510, y: 400))
        #expect(!session.shouldSelectOnHover(pointerAt: CGPoint(x: 510, y: 400)))
    }

    private func makeTestImage() -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        return context.makeImage()
    }
}
