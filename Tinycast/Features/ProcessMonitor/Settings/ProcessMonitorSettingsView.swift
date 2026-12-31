import SwiftUI

struct ProcessMonitorSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                ProcessPollIntervalRow(
                    anchor: .processMonitorDisplay,
                    title: "Polling interval",
                    subtitle: String(localized: "How often Process Monitor refreshes while open."),
                    range: ProcessMonitorConfiguration.pollIntervalSecondsRange,
                    value: $settings.processMonitorPollIntervalSeconds)

                Toggle(isOn: $settings.processMonitorGroupByDefault) {
                    SettingsRowTitle(.processMonitorDisplay, "Group by application")
                    Text("Group helper processes under their parent app instead of showing a flat list.")
                }

                Toggle(isOn: $settings.processMonitorCollapseGroupsByDefault) {
                    SettingsRowTitle(.processMonitorDisplay, "Start groups collapsed")
                    Text("Show one summary row per app when opening Process Monitor.")
                }
                .disabled(!settings.processMonitorGroupByDefault)

                Picker(selection: $settings.processMonitorDefaultSort) {
                    ForEach(ProcessMonitorSort.allCases) { sort in
                        Text(sort.title).tag(sort)
                    }
                } label: {
                    SettingsRowTitle(.processMonitorDisplay, "Default sort order")
                    Text("Initial column order when Process Monitor opens.")
                }

                Picker(selection: $settings.processMonitorDefaultFilter) {
                    ForEach(ProcessMonitorFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                } label: {
                    SettingsRowTitle(.processMonitorDisplay, "Default filter")
                    Text("Which processes are shown by default when Process Monitor opens.")
                }
            } header: {
                SettingsSectionHeader(.processMonitorDisplay)
            }

            FeatureCommandsSection(owner: .processMonitor, anchor: .processMonitorCommands)
        }
        .formStyle(.grouped)
        .settingsScrollTarget(.processMonitor)
        .releasesFocusOnOutsideClick()
    }
}

private struct ProcessPollIntervalRow: View {
    let anchor: SettingsAnchor
    let title: LocalizedStringResource
    let subtitle: String
    let range: ClosedRange<Int>
    @Binding var value: Int

    var body: some View {
        LabeledContent {
            HStack(spacing: Theme.Spacing.sm) {
                Text("\(value)s")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 36, alignment: .trailing)
                Stepper("", value: $value, in: range)
                    .labelsHidden()
                    .accessibilityLabel(title)
            }
        } label: {
            SettingsRowTitle(anchor, title)
            Text(subtitle)
        }
    }
}
