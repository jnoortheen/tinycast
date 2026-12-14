import Combine
import SwiftUI

/// Moving somewhere — a window, a menu item — rather than changing something. Two features,
/// one switch, so the pane lives here rather than inside either of them.
struct NavigationSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var screenRecording = Permissions.hasScreenRecording()
    private let refreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        @Bindable var settings = settings
        return Form {
            Section {
                Toggle(isOn: $settings.navigationEnabled) {
                    SettingsFeatureToggleLabel(
                        anchor: .navigationNavigation, title: "Enable navigation",
                        subtitle: "Switch windows and search menu bar items.")
                }
            }
            .settingsAnchor(.navigationNavigation)

            // No "show in launcher" switch: the per-command checkboxes below already are one.
            FeatureCommandsSection(
                owner: .navigation, anchor: .navigationCommands,
                excluding: [.searchMenuItems]
            )
            .settingsEnabled(settings.navigationEnabled)

            altTabSection(settings: $settings)
                .settingsEnabled(settings.navigationEnabled)

            // The menu-search command sits with the two settings that only it reads.
            Section {
                if let entry = CommandCatalog.entry(for: .searchMenuItems) {
                    FeatureCommandRow(entry: entry)
                }

                Toggle(isOn: $settings.menuSearchShowsAppleMenu) {
                    SettingsRowTitle(.navigationMenuSearch, "Show Apple menu items")
                }

                SettingsRow(
                    title: "Excluded Applications",
                    subtitle: String(localized: "Their menus are never searched."),
                    anchor: .navigationMenuSearch
                ) {
                    EmptyView()
                }

                DisabledApplicationsList(bundleIDs: $settings.menuSearchDisabledApps)
            } header: {
                SettingsSectionHeader(.navigationMenuSearch)
            }
            .settingsEnabled(settings.navigationEnabled)
        }
        .formStyle(.grouped)
        .settingsScrollTarget(.navigation)
        .onAppear { screenRecording = Permissions.hasScreenRecording() }
        .onReceive(refreshTimer) { _ in
            let current = Permissions.hasScreenRecording()
            if current != screenRecording { screenRecording = current }
        }
    }

    @ViewBuilder
    private func altTabSection(settings: Bindable<AppSettings>) -> some View {
        Section {
            Toggle(isOn: settings.altTabEnabled) {
                SettingsRowTitle(.navigationAltTab, "Enable AltTab switcher")
                Text("Shows a visual window switcher overlay on ⌘Tab or ⌥Tab.")
            }

            Group {
                Toggle(isOn: settings.altTabReplaceCommandTab) {
                    SettingsRowTitle(.navigationAltTab, "Replace ⌘Tab")
                }
                Toggle(isOn: settings.altTabOptionTabEnabled) {
                    SettingsRowTitle(.navigationAltTab, "Use ⌥Tab")
                }
                Toggle(isOn: settings.altTabActiveAppShortcutEnabled) {
                    SettingsRowTitle(.navigationAltTab, "Switch active app windows with ⌥`")
                }

                Picker(selection: settings.altTabAppearanceStyle) {
                    ForEach(AltTabAppearanceStyle.allCases, id: \.self) { style in
                        Text(style.title).tag(style)
                    }
                } label: {
                    SettingsRowTitle(.navigationAltTab, "Appearance")
                }

                Toggle(isOn: settings.altTabShowThumbnails) {
                    SettingsRowTitle(.navigationAltTab, "Show window previews")
                }

                if settings.wrappedValue.altTabShowThumbnails && !screenRecording {
                    LabeledContent {
                        Button("Grant Access…") {
                            if !Permissions.requestScreenRecording() {
                                Permissions.openScreenRecordingSettings()
                            }
                            screenRecording = Permissions.hasScreenRecording()
                        }
                    } label: {
                        Text("Screen Recording permission is required for live window previews.")
                            .foregroundStyle(.secondary)
                    }
                }

                Picker(selection: settings.altTabScreenTarget) {
                    ForEach(AltTabScreenTarget.allCases, id: \.self) { target in
                        Text(target.title).tag(target)
                    }
                } label: {
                    SettingsRowTitle(.navigationAltTab, "Show on screen")
                }

                Picker(selection: settings.altTabSpacesScope) {
                    ForEach(AltTabSpacesScope.allCases, id: \.self) { scope in
                        Text(scope.title).tag(scope)
                    }
                } label: {
                    SettingsRowTitle(.navigationAltTab, "Spaces")
                }

                Picker(selection: settings.altTabDisplaysScope) {
                    ForEach(AltTabDisplaysScope.allCases, id: \.self) { scope in
                        Text(scope.title).tag(scope)
                    }
                } label: {
                    SettingsRowTitle(.navigationAltTab, "Displays")
                }

                Picker(selection: settings.altTabShowDelayMs) {
                    Text("Immediate").tag(0)
                    Text("100 ms").tag(100)
                    Text("200 ms").tag(200)
                    Text("400 ms").tag(400)
                } label: {
                    SettingsRowTitle(.navigationAltTab, "Show delay")
                }

                Toggle(isOn: settings.altTabShowsMinimized) {
                    SettingsRowTitle(.navigationAltTab, "Show minimized windows")
                }
                Toggle(isOn: settings.altTabShowsHidden) {
                    SettingsRowTitle(.navigationAltTab, "Show hidden apps")
                }
                Toggle(isOn: settings.altTabShowsFullscreen) {
                    SettingsRowTitle(.navigationAltTab, "Show fullscreen windows")
                }

                SettingsRow(
                    title: "Excluded Applications",
                    subtitle: String(localized: "Their windows never appear in AltTab."),
                    anchor: .navigationAltTab
                ) {
                    EmptyView()
                }

                DisabledApplicationsList(bundleIDs: settings.altTabExcludedApps)
            }
            .settingsEnabled(settings.wrappedValue.navigationEnabled && settings.wrappedValue.altTabEnabled)
        } header: {
            SettingsSectionHeader(.navigationAltTab)
        }
    }
}

private extension AltTabAppearanceStyle {
    var title: String {
        switch self {
        case .thumbnails: String(localized: "Thumbnails")
        case .titles: String(localized: "Titles")
        case .appIcons: String(localized: "App Icons")
        }
    }
}

private extension AltTabScreenTarget {
    var title: String {
        switch self {
        case .mouse: String(localized: "Cursor Display")
        case .active: String(localized: "Active Window Display")
        case .primary: String(localized: "Primary Display")
        }
    }
}

private extension AltTabSpacesScope {
    var title: String {
        switch self {
        case .all: String(localized: "All Spaces")
        case .active: String(localized: "Active Space")
        }
    }
}

private extension AltTabDisplaysScope {
    var title: String {
        switch self {
        case .all: String(localized: "All Displays")
        case .active: String(localized: "Active Display")
        case .mouse: String(localized: "Cursor Display")
        }
    }
}
