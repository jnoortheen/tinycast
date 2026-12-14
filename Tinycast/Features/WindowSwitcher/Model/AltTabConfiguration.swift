import Foundation

enum AltTabAppearanceStyle: String, CaseIterable, Codable, Sendable {
    case thumbnails
    case titles
    case appIcons
}

enum AltTabScreenTarget: String, CaseIterable, Codable, Sendable {
    case mouse
    case active
    case primary
}

enum AltTabSpacesScope: String, CaseIterable, Codable, Sendable {
    case all
    case active
}

enum AltTabDisplaysScope: String, CaseIterable, Codable, Sendable {
    case all
    case active
    case mouse
}

enum AltTabTriggerKind: Equatable, Hashable, Sendable {
    case allWindows
    case activeApp
}

struct AltTabConfiguration: Equatable, Sendable {
    var optionTabEnabled = false
    var replaceCommandTab = true
    var activeAppShortcutEnabled = true
    var showThumbnails = true
    var appearanceStyle: AltTabAppearanceStyle = .thumbnails
    var screenTarget: AltTabScreenTarget = .mouse
    var spacesScope: AltTabSpacesScope = .all
    var displaysScope: AltTabDisplaysScope = .all
    var showsMinimized = true
    var showsHidden = true
    var showsFullscreen = true
    var showDelayMs = 100
    var excludedBundleIDs: Set<String> = []

    var hasAnyTrigger: Bool {
        optionTabEnabled || replaceCommandTab || activeAppShortcutEnabled
    }
}
