import Foundation

struct AltTabFilterContext: Sendable {
    let trigger: AltTabTriggerKind
    let frontmostPID: Int32?
    let activeScreenID: UInt32?
    let mouseScreenID: UInt32?
}

enum AltTabFilter {
    static func apply(
        _ items: [AltTabWindowItem], configuration: AltTabConfiguration, context: AltTabFilterContext
    ) -> [AltTabWindowItem] {
        let filtered = items.filter { item in
            guard !configuration.excludedBundleIDs.contains(item.bundleID) else { return false }
            if context.trigger == .activeApp, item.pid != context.frontmostPID { return false }
            if !configuration.showsMinimized, item.isMinimized { return false }
            if !configuration.showsHidden, item.isHidden { return false }
            if !configuration.showsFullscreen, item.isFullScreen { return false }
            if configuration.spacesScope == .active, !item.isOnActiveSpace { return false }
            switch configuration.displaysScope {
            case .all:
                break
            case .active:
                if let active = context.activeScreenID, let screenID = item.screenID, screenID != active {
                    return false
                }
            case .mouse:
                if let mouse = context.mouseScreenID, let screenID = item.screenID, screenID != mouse {
                    return false
                }
            }
            return true
        }
        return sorted(filtered)
    }

    static func sorted(_ items: [AltTabWindowItem]) -> [AltTabWindowItem] {
        items.sorted { lhs, rhs in
            let lhsDim = lhs.isMinimized || lhs.isHidden
            let rhsDim = rhs.isMinimized || rhs.isHidden
            if lhsDim != rhsDim { return !lhsDim }
            if lhs.mruRank != rhs.mruRank { return lhs.mruRank < rhs.mruRank }
            let nameOrder = lhs.appName.localizedCaseInsensitiveCompare(rhs.appName)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.handle < rhs.handle
        }
    }
}
