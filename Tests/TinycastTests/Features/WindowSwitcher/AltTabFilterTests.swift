import CoreGraphics
import Foundation
import Testing

@testable import Tinycast

struct AltTabFilterTests {
    @Test func sortsActiveByMRUWithMinimizedAndHiddenLast() {
        let items = [
            item(0, app: "Mail", minimized: true, rank: 0),
            item(1, app: "Notes", hidden: true, rank: 1),
            item(2, app: "Safari", rank: 4),
            item(3, app: "Terminal", rank: 2),
            item(4, app: "Finder", rank: 2)
        ]

        let sorted = AltTabFilter.apply(
            items,
            configuration: AltTabConfiguration(),
            context: AltTabFilterContext(
                trigger: .allWindows, frontmostPID: nil, activeScreenID: nil, mouseScreenID: nil))

        #expect(sorted.map(\.handle) == [4, 3, 2, 0, 1])
    }

    @Test func sortIsDeterministicRegardlessOfInputOrder() {
        let items = [
            item(0, app: "Zed", minimized: false, rank: 1),
            item(1, app: "Arc", minimized: true, rank: 0),
            item(2, app: "Arc", minimized: false, rank: 1),
            item(3, app: "Notes", hidden: true, rank: 0),
            item(4, app: "Arc", minimized: false, rank: 1)
        ]
        let config = AltTabConfiguration()
        let context = AltTabFilterContext(
            trigger: .allWindows, frontmostPID: nil, activeScreenID: nil, mouseScreenID: nil)

        let forward = AltTabFilter.apply(items, configuration: config, context: context)
        let reversed = AltTabFilter.apply(items.reversed(), configuration: config, context: context)
        #expect(forward.map(\.handle) == reversed.map(\.handle))
    }

    @Test func activeAppTriggerFiltersToFrontmostPID() {
        let items = [
            item(0, pid: 100, app: "Safari", rank: 0),
            item(1, pid: 200, app: "Mail", rank: 1),
            item(2, pid: 100, app: "Safari", rank: 2)
        ]
        let filtered = AltTabFilter.apply(
            items,
            configuration: AltTabConfiguration(),
            context: AltTabFilterContext(
                trigger: .activeApp, frontmostPID: 100, activeScreenID: nil, mouseScreenID: nil))

        #expect(filtered.map(\.handle) == [0, 2])
    }

    @Test func scopeTogglesFilterMinimizedHiddenFullscreenExcludedAndSpaces() {
        let items = [
            item(0, bundleID: "com.apple.Safari", onActiveSpace: true, rank: 0),
            item(1, bundleID: "com.apple.Mail", minimized: true, onActiveSpace: false, rank: 1),
            item(2, bundleID: "com.apple.Notes", hidden: true, onActiveSpace: false, rank: 2),
            item(3, bundleID: "com.apple.Xcode", fullScreen: true, onActiveSpace: false, rank: 3),
            item(4, bundleID: "com.example.Excluded", onActiveSpace: true, rank: 4)
        ]

        var config = AltTabConfiguration()
        config.showsMinimized = false
        config.showsHidden = false
        config.showsFullscreen = false
        config.spacesScope = .active
        config.excludedBundleIDs = ["com.example.Excluded"]

        let filtered = AltTabFilter.apply(
            items,
            configuration: config,
            context: AltTabFilterContext(
                trigger: .allWindows, frontmostPID: nil, activeScreenID: nil, mouseScreenID: nil))

        #expect(filtered.map(\.handle) == [0])
    }

    @Test func displaysScopeFiltersToActiveOrMouseScreen() {
        let items = [
            item(0, screenID: 10, rank: 0),
            item(1, screenID: 20, rank: 1),
            item(2, screenID: 10, rank: 2)
        ]

        var activeConfig = AltTabConfiguration()
        activeConfig.displaysScope = .active
        let activeFiltered = AltTabFilter.apply(
            items,
            configuration: activeConfig,
            context: AltTabFilterContext(
                trigger: .allWindows, frontmostPID: nil, activeScreenID: 10, mouseScreenID: 20))
        #expect(activeFiltered.map(\.handle) == [0, 2])

        var mouseConfig = AltTabConfiguration()
        mouseConfig.displaysScope = .mouse
        let mouseFiltered = AltTabFilter.apply(
            items,
            configuration: mouseConfig,
            context: AltTabFilterContext(
                trigger: .allWindows, frontmostPID: nil, activeScreenID: 10, mouseScreenID: 20))
        #expect(mouseFiltered.map(\.handle) == [1])
    }

    private func item(
        _ handle: Int,
        pid: Int32 = 10,
        app: String = "Safari",
        bundleID: String? = nil,
        minimized: Bool = false,
        hidden: Bool = false,
        fullScreen: Bool = false,
        onActiveSpace: Bool = true,
        screenID: UInt32? = 1,
        rank: Int = 0
    ) -> AltTabWindowItem {
        AltTabWindowItem(
            handle: handle,
            windowID: UInt32(handle + 100),
            pid: pid,
            bundleID: bundleID ?? "com.example.\(app.lowercased())",
            appName: app,
            title: "Window \(handle)",
            iconURL: nil,
            iconStamp: 0,
            frame: CGRect(x: 0, y: 0, width: 800, height: 600),
            isMinimized: minimized,
            isHidden: hidden,
            isFullScreen: fullScreen,
            isOnActiveSpace: onActiveSpace,
            screenID: screenID,
            mruRank: rank)
    }
}
