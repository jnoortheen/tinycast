import SwiftUI

struct PomodoroScreen: PaletteScreen {
    enum RowKind: String, Identifiable {
        case toggle
        case startShortBreak
        case startLongBreak
        case skip
        case reset
        case settings

        var id: String { rawValue }
    }

    struct Row: Identifiable, Equatable {
        let kind: RowKind
        let title: String
        let subtitle: String
        let symbol: String
        let trailing: String?
        let actionVerb: String

        var id: String { kind.rawValue }
    }

    let session: PomodoroSession
    let coordinator: PomodoroCoordinator
    let settings: AppSettings
    let vm: PaletteState
    let openActions: () -> Void

    let rows: [Row]

    init(
        session: PomodoroSession,
        coordinator: PomodoroCoordinator,
        settings: AppSettings,
        vm: PaletteState,
        openActions: @escaping () -> Void
    ) {
        self.session = session
        self.coordinator = coordinator
        self.settings = settings
        self.vm = vm
        self.openActions = openActions

        let config = settings.pomodoroConfiguration
        let state = session.state
        var all: [Row] = []

        if !state.isActive {
            all.append(
                Row(
                    kind: .toggle,
                    title: String(localized: "Start Focus Session"),
                    subtitle: String(localized: "Work for \(config.workMinutes) min"),
                    symbol: "play.fill",
                    trailing: "\(config.workMinutes) min",
                    actionVerb: String(localized: "Start Focus")))
            all.append(
                Row(
                    kind: .startShortBreak,
                    title: String(localized: "Start Short Break"),
                    subtitle: String(localized: "Rest for \(config.shortBreakMinutes) min"),
                    symbol: "cup.and.saucer.fill",
                    trailing: "\(config.shortBreakMinutes) min",
                    actionVerb: String(localized: "Start Break")))
            all.append(
                Row(
                    kind: .startLongBreak,
                    title: String(localized: "Start Long Break"),
                    subtitle: String(localized: "Long break for \(config.longBreakMinutes) min"),
                    symbol: "leaf.fill",
                    trailing: "\(config.longBreakMinutes) min",
                    actionVerb: String(localized: "Start Long Break")))
        } else {
            if state.isRunning {
                all.append(
                    Row(
                        kind: .toggle,
                        title: String(localized: "Pause Timer"),
                        subtitle: String(localized: "Pause the current \(state.phase.title.lowercased()) session"),
                        symbol: "pause.fill",
                        trailing: session.formattedRemaining,
                        actionVerb: String(localized: "Pause")))
            } else {
                all.append(
                    Row(
                        kind: .toggle,
                        title: String(localized: "Resume Timer"),
                        subtitle: String(localized: "Continue \(state.phase.title.lowercased()) session"),
                        symbol: "play.fill",
                        trailing: session.formattedRemaining,
                        actionVerb: String(localized: "Resume")))
            }

            let next = state.nextPhase(configuration: config)
            all.append(
                Row(
                    kind: .skip,
                    title: String(localized: "Skip to \(next.title)"),
                    subtitle: String(localized: "Move immediately to \(next.title.lowercased())"),
                    symbol: "forward.end.fill",
                    trailing: "\(config.minutes(for: next)) min",
                    actionVerb: String(localized: "Skip Phase")))

            all.append(
                Row(
                    kind: .reset,
                    title: String(localized: "Reset Timer"),
                    subtitle: String(localized: "Stop the timer and clear the current cycle"),
                    symbol: "arrow.counterclockwise",
                    trailing: nil,
                    actionVerb: String(localized: "Reset Timer")))
        }

        all.append(
            Row(
                kind: .settings,
                title: String(localized: "Pomodoro Settings…"),
                subtitle: String(localized: "Configure work time, break durations, and sessions"),
                symbol: "gearshape.fill",
                trailing: "⌥⌘,",
                actionVerb: String(localized: "Open Settings")))

        let query = vm.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            rows = all
        } else {
            rows = all.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.subtitle.localizedCaseInsensitiveContains(query)
            }
        }
    }

    var primaryActionTitle: String {
        selectedRow(at: vm.selection)?.actionVerb ?? String(localized: "Run Action")
    }

    func hasPrimaryAction(at selection: Int) -> Bool {
        selectedRow(at: selection) != nil
    }

    func hasActions(at selection: Int) -> Bool {
        selectedRow(at: selection) != nil
    }

    private func selectedRow(at selection: Int) -> Row? {
        rows.indices.contains(selection) ? rows[selection] : nil
    }

    func actions(at selection: Int) -> PopoverMenuContent? {
        guard let selected = selectedRow(at: selection) else { return nil }
        var items: [PopoverMenuItem] = rows.filter { $0.kind != .settings }.map { row in
            PopoverMenuItem(
                title: row.title,
                systemImage: row.symbol,
                shortcut: row.id == selected.id ? "↵" : nil
            ) {
                run(row.kind)
            }
        }
        items.append(
            PopoverMenuItem(
                title: String(localized: "Pomodoro Settings…"),
                systemImage: "gearshape",
                startsSection: !items.isEmpty,
                shortcut: "⌥⌘,"
            ) {
                coordinator.openSettings()
            })
        return PopoverMenuContent(header: String(localized: "Pomodoro"), items: items)
    }

    func activate(at selection: Int) {
        guard let row = selectedRow(at: selection) else { return }
        run(row.kind)
    }

    func secondary(at selection: Int) -> Bool {
        false
    }

    func perform(_ shortcut: PaletteShortcut, at selection: Int) -> Bool {
        guard shortcut == .settings else { return false }
        coordinator.openSettings()
        return true
    }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(
            PomodoroView(
                session: session,
                configuration: settings.pomodoroConfiguration,
                rows: rows,
                selectedID: selectedRow(at: selection)?.id,
                scroll: scroll,
                onActivate: { row in
                    if let index = rows.firstIndex(of: row) { vm.selection = index }
                    run(row.kind)
                },
                onActions: { row in
                    if let index = rows.firstIndex(of: row) { vm.selection = index }
                    openActions()
                }))
    }

    private func run(_ kind: RowKind) {
        switch kind {
        case .toggle: coordinator.toggleStartPause()
        case .startShortBreak: coordinator.startShortBreak()
        case .startLongBreak: coordinator.startLongBreak()
        case .skip: coordinator.skip()
        case .reset: coordinator.reset()
        case .settings: coordinator.openSettings()
        }
    }
}
