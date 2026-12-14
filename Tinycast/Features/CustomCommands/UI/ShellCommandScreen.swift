import SwiftUI

struct ShellCommandScreen: PaletteScreen {
    enum Row: Identifiable, Equatable {
        case output(id: UUID, commandText: String)
        case runTyped(String)
        case history(String)

        var id: String {
            switch self {
            case .output(let id, _): "output-\(id.uuidString)"
            case .runTyped(let command): "run-\(command)"
            case .history(let command): "history-\(command)"
            }
        }
    }

    let session: ShellCommandRunnerSession
    let coordinator: CustomCommandCoordinator
    let core: AppCore
    let vm: PaletteState
    let openActions: () -> Void

    let rows: [Row]

    private var trimmedQuery: String { vm.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(
        session: ShellCommandRunnerSession,
        coordinator: CustomCommandCoordinator,
        core: AppCore,
        vm: PaletteState,
        openActions: @escaping () -> Void
    ) {
        self.session = session
        self.coordinator = coordinator
        self.core = core
        self.vm = vm
        self.openActions = openActions

        let query = vm.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let run = session.run {
            rows = [.output(id: run.id, commandText: run.commandText)]
        } else if !query.isEmpty {
            let matches = session.history.filter {
                $0 != query && $0.localizedCaseInsensitiveContains(query)
            }
            rows = [.runTyped(query)] + matches.map(Row.history)
        } else {
            rows = session.history.map(Row.history)
        }
    }

    var actsWithoutRows: Bool { !trimmedQuery.isEmpty }

    var primaryActionTitle: String {
        if !trimmedQuery.isEmpty { return String(localized: "Run Command") }
        if let run = session.run {
            return run.isRunning ? String(localized: "Stop") : String(localized: "Run Again")
        }
        return String(localized: "Run Command")
    }

    func hasPrimaryAction(at selection: Int) -> Bool {
        !trimmedQuery.isEmpty || session.run != nil || rows.indices.contains(selection)
    }

    func hasActions(at selection: Int) -> Bool {
        session.run != nil || rows.indices.contains(selection)
    }

    private func selectedRow(at selection: Int) -> Row? {
        rows.indices.contains(selection) ? rows[selection] : nil
    }

    func actions(at selection: Int) -> PopoverMenuContent? {
        if let run = session.run {
            var items: [PopoverMenuItem] = []
            if run.isRunning {
                items.append(
                    PopoverMenuItem(
                        title: String(localized: "Stop"),
                        systemImage: "stop.fill",
                        shortcut: trimmedQuery.isEmpty ? "↵" : nil
                    ) {
                        session.stop()
                    })
            } else {
                items.append(
                    PopoverMenuItem(
                        title: String(localized: "Run Again"),
                        systemImage: "arrow.clockwise",
                        shortcut: "⌘R"
                    ) {
                        session.execute(run.commandText)
                    })
            }
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Copy Output"),
                    systemImage: "doc.on.doc",
                    shortcut: "⌘↵"
                ) {
                    copyOutput(run.log)
                })
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Edit Command"),
                    systemImage: "pencil",
                    shortcut: "⌘E"
                ) {
                    vm.rewriteQuery(run.commandText)
                })
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Open in Output Window"),
                    systemImage: "macwindow",
                    shortcut: "⌘O"
                ) {
                    coordinator.popOutShellCommand()
                })
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Clear Output"),
                    systemImage: "xmark.circle",
                    startsSection: true,
                    shortcut: "⌃X"
                ) {
                    session.clear()
                })
            return PopoverMenuContent(header: run.commandText, items: items)
        }

        guard let row = selectedRow(at: selection) else { return nil }
        switch row {
        case .runTyped(let command):
            return PopoverMenuContent(
                header: command,
                items: [
                    PopoverMenuItem(
                        title: String(localized: "Run Command"),
                        systemImage: "play.fill",
                        shortcut: "↵"
                    ) {
                        runCommand(command)
                    }
                ])
        case .history(let command):
            return PopoverMenuContent(
                header: command,
                items: [
                    PopoverMenuItem(
                        title: String(localized: "Run Command"),
                        systemImage: "play.fill",
                        shortcut: "↵"
                    ) {
                        runCommand(command)
                    },
                    PopoverMenuItem(
                        title: String(localized: "Edit Command"),
                        systemImage: "pencil",
                        shortcut: "⌘↵"
                    ) {
                        vm.rewriteQuery(command)
                    },
                    PopoverMenuItem(
                        title: String(localized: "Remove from History"),
                        systemImage: "trash",
                        startsSection: true,
                        shortcut: "⌃X",
                        isDestructive: true
                    ) {
                        session.removeHistoryItem(command)
                    },
                    PopoverMenuItem(
                        title: String(localized: "Clear History"),
                        systemImage: "trash.slash",
                        shortcut: "⌃⇧X",
                        isDestructive: true
                    ) {
                        session.clearHistory()
                    }
                ])
        case .output:
            return nil
        }
    }

    func activate(at selection: Int) {
        if !trimmedQuery.isEmpty {
            if session.run == nil, case .history(let command)? = selectedRow(at: selection) {
                runCommand(command)
                return
            }
            runCommand(trimmedQuery)
            return
        }
        if let run = session.run {
            if run.isRunning {
                session.stop()
            } else {
                session.execute(run.commandText)
            }
            return
        }
        if case .history(let command)? = selectedRow(at: selection) {
            runCommand(command)
        }
    }

    func secondary(at selection: Int) -> Bool {
        if let run = session.run {
            copyOutput(run.log)
            return true
        }
        if case .history(let command)? = selectedRow(at: selection) {
            vm.rewriteQuery(command)
            return true
        }
        return false
    }

    func perform(_ shortcut: PaletteShortcut, at selection: Int) -> Bool {
        if let run = session.run {
            switch shortcut {
            case .restart:
                session.execute(run.commandText)
                return true
            case .copyFile, .copyText:
                copyOutput(run.log)
                return true
            case .edit:
                vm.rewriteQuery(run.commandText)
                return true
            case .openInApp:
                coordinator.popOutShellCommand()
                return true
            case .delete:
                session.clear()
                return true
            default:
                return false
            }
        }
        if case .history(let command)? = selectedRow(at: selection) {
            switch shortcut {
            case .delete:
                session.removeHistoryItem(command)
                return true
            case .deleteAll:
                session.clearHistory()
                return true
            case .edit:
                vm.rewriteQuery(command)
                return true
            default:
                return false
            }
        }
        return false
    }

    func move(_ delta: Int, axis: PaletteAxis, from selection: Int) -> Int? {
        guard axis == .vertical, let run = session.run else { return nil }
        if delta < 0, trimmedQuery.isEmpty {
            vm.rewriteQuery(run.commandText)
        }
        return selection
    }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(
            ShellCommandView(
                session: session,
                rows: rows,
                selectedID: selectedRow(at: selection)?.id,
                scroll: scroll,
                onActivate: { row in
                    if let index = rows.firstIndex(of: row) { vm.selection = index }
                    switch row {
                    case .runTyped(let command), .history(let command):
                        runCommand(command)
                    case .output:
                        break
                    }
                },
                onActions: { row in
                    if let index = rows.firstIndex(of: row) { vm.selection = index }
                    openActions()
                },
                onCopyOutput: { copyOutput($0) },
                onPopOut: { coordinator.popOutShellCommand() },
                onClearOutput: { session.clear() }))
    }

    private func runCommand(_ command: String) {
        vm.query = ""
        session.execute(command)
    }

    private func copyOutput(_ log: String) {
        guard !log.isEmpty else { return }
        Paster.copyPlainText(log)
        core.showMessage(String(localized: "Copied output"))
    }
}
