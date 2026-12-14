import SwiftUI

struct PomodoroSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle(isOn: $settings.pomodoroEnabled) {
                    SettingsFeatureToggleLabel(
                        anchor: .pomodoroPomodoro,
                        title: "Enable Pomodoro",
                        subtitle: "Focus and break timer with a live menu bar countdown.")
                }
            }
            .settingsAnchor(.pomodoroPomodoro)

            Group {
                timerSection(settings: $settings)
                behaviorSection(settings: $settings)
                FeatureCommandsSection(owner: .pomodoro, anchor: .pomodoroCommands)
            }
            .settingsEnabled(settings.pomodoroEnabled)
        }
        .formStyle(.grouped)
        .settingsScrollTarget(.pomodoro)
        .releasesFocusOnOutsideClick()
    }

    private func timerSection(settings: Bindable<AppSettings>) -> some View {
        Section {
            PomodoroDurationRow(
                anchor: .pomodoroTimer,
                title: "Focus duration",
                subtitle: String(localized: "Length of each work session."),
                unit: String(localized: "min"),
                range: PomodoroConfiguration.workMinutesRange,
                value: settings.pomodoroWorkMinutes)
            PomodoroDurationRow(
                anchor: .pomodoroTimer,
                title: "Short break",
                subtitle: String(localized: "Rest duration after a focus session."),
                unit: String(localized: "min"),
                range: PomodoroConfiguration.shortBreakMinutesRange,
                value: settings.pomodoroShortBreakMinutes)
            PomodoroDurationRow(
                anchor: .pomodoroTimer,
                title: "Long break",
                subtitle: String(localized: "Extended rest duration after a full cycle."),
                unit: String(localized: "min"),
                range: PomodoroConfiguration.longBreakMinutesRange,
                value: settings.pomodoroLongBreakMinutes)
            PomodoroDurationRow(
                anchor: .pomodoroTimer,
                title: "Long break after",
                subtitle: String(localized: "Focus sessions before taking a long break."),
                unit: String(localized: "sessions"),
                range: PomodoroConfiguration.sessionsBeforeLongBreakRange,
                value: settings.pomodoroSessionsBeforeLongBreak)
        } header: {
            SettingsSectionHeader(.pomodoroTimer)
        }
    }

    private func behaviorSection(settings: Bindable<AppSettings>) -> some View {
        Section {
            Toggle(isOn: settings.pomodoroAutoStartBreaks) {
                SettingsRowTitle(.pomodoroBehavior, "Auto-start breaks")
                Text("Begins the break timer automatically when focus ends.")
            }
            Toggle(isOn: settings.pomodoroAutoStartWork) {
                SettingsRowTitle(.pomodoroBehavior, "Auto-start focus sessions")
                Text("Begins the next focus session automatically when a break ends.")
            }
            Toggle(isOn: settings.pomodoroPlaysSounds) {
                SettingsRowTitle(.pomodoroBehavior, "Play sound when timer ends")
            }
            Toggle(isOn: settings.pomodoroPersistentAlert) {
                SettingsRowTitle(.pomodoroBehavior, "Persistent alert when session ends")
                Text("Keeps an alert on screen when waiting to start the next session.")
            }
        } header: {
            SettingsSectionHeader(.pomodoroBehavior)
        }
    }
}

private struct PomodoroDurationRow: View {
    let anchor: SettingsAnchor
    let title: LocalizedStringResource
    let subtitle: String
    let unit: String
    let range: ClosedRange<Int>
    @Binding var value: Int

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(
        anchor: SettingsAnchor,
        title: LocalizedStringResource,
        subtitle: String,
        unit: String,
        range: ClosedRange<Int>,
        value: Binding<Int>
    ) {
        self.anchor = anchor
        self.title = title
        self.subtitle = subtitle
        self.unit = unit
        self.range = range
        self._value = value
        _text = State(initialValue: String(value.wrappedValue))
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: Theme.Spacing.sm) {
                TextField("", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 52)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .onChange(of: isFocused) { _, focused in if !focused { commit() } }
                    .onChange(of: value) { _, newValue in
                        if Int(text.trimmingCharacters(in: .whitespaces)) != newValue {
                            text = String(newValue)
                        }
                    }
                    .accessibilityLabel(title)
                Text(unit)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 52, alignment: .leading)
                Stepper("", value: $value, in: range)
                    .labelsHidden()
                    .accessibilityLabel(title)
            }
        } label: {
            SettingsRowTitle(anchor, title)
            Text(subtitle)
        }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let parsed = Int(trimmed) else {
            text = String(value)
            return
        }
        let clamped = PomodoroConfiguration.clamp(parsed, to: range)
        text = String(clamped)
        if value != clamped { value = clamped }
    }
}
