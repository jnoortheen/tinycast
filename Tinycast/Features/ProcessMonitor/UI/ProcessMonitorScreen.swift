import SwiftUI

struct ProcessMonitorScreen: PaletteScreen {
    let session: ProcessMonitorSession
    let core: AppCore
    let vm: PaletteState
    let openActions: () -> Void

    private let groups: [ProcessAppGroup]
    private let flatProcesses: [ProcessEntry]
    let rows: [ProcessMonitorRow]

    private var metrics: InterfaceMetrics { core.settings.interfaceSize.metrics }
    private var coordinator: ProcessMonitorCoordinator { core.processMonitorCoordinator }
    private var isSearching: Bool { !vm.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    init(
        session: ProcessMonitorSession, core: AppCore, vm: PaletteState,
        openActions: @escaping () -> Void
    ) {
        self.session = session
        self.core = core
        self.vm = vm
        self.openActions = openActions
        if session.isGrouped {
            let grouped = session.groups(matching: vm.query, filter: vm.processMonitorFilter)
            self.groups = grouped
            self.flatProcesses = []
            self.rows = ProcessGrouping.rows(
                from: grouped, collapsedGroupIDs: session.collapsedGroupIDs, query: vm.query)
        } else {
            let flat = session.flatProcesses(matching: vm.query, filter: vm.processMonitorFilter)
            self.groups = []
            self.flatProcesses = flat
            self.rows = flat.map(ProcessMonitorRow.process)
        }
    }

    var primaryActionTitle: String {
        switch selectedRow(at: vm.selection) {
        case .group: String(localized: "Expand Group")
        case .process, nil: String(localized: "Copy Command")
        }
    }

    func hasPrimaryAction(at selection: Int) -> Bool {
        selectedRow(at: selection) != nil
    }

    func hasActions(at selection: Int) -> Bool {
        selectedRow(at: selection) != nil
    }

    private func selectedRow(at selection: Int) -> ProcessMonitorRow? {
        rows.indices.contains(selection) ? rows[selection] : nil
    }

    private func group(for row: ProcessMonitorRow) -> ProcessAppGroup? {
        switch row {
        case .group(let group):
            return group
        case .process(let process):
            return groups.first { group in group.processes.contains { $0.pid == process.pid } }
        }
    }

    func actions(at selection: Int) -> PopoverMenuContent? {
        guard let row = selectedRow(at: selection) else { return nil }
        return ProcessActionsMenu.content(
            row: row,
            group: group(for: row),
            inspection: session.inspectedProcess,
            session: session,
            query: vm.query,
            filter: vm.processMonitorFilter,
            coordinator: coordinator)
    }

    func activate(at selection: Int) {
        guard let row = selectedRow(at: selection) else { return }
        switch row {
        case .group(let group):
            coordinator.expandGroup(group.id)
        case .process(let process):
            coordinator.copyCommand(process)
        }
    }

    func secondary(at selection: Int) -> Bool {
        guard let row = selectedRow(at: selection) else { return false }
        switch row {
        case .group(let group):
            coordinator.terminateGroup(group)
        case .process(let process):
            coordinator.terminateProcess(process)
        }
        return true
    }

    func perform(_ shortcut: PaletteShortcut, at selection: Int) -> Bool {
        if shortcut == .restart {
            coordinator.refresh()
            return true
        }
        if shortcut == .settings {
            coordinator.openSettings()
            return true
        }
        guard let row = selectedRow(at: selection) else { return false }
        switch row {
        case .group(let group):
            switch shortcut {
            case .openInApp:
                guard coordinator.canActivateGroup(group) else { return false }
                coordinator.activateGroup(group)
            case .quit: coordinator.quitGroupApplication(group)
            case .forceQuit: coordinator.forceKillGroup(group)
            default: return false
            }
        case .process(let process):
            switch shortcut {
            case .copyPath: coordinator.copyExecutablePath(process)
            case .copyName: coordinator.copyPID(process)
            case .showInFinder: coordinator.revealInFinder(process)
            case .openInApp:
                guard coordinator.canActivateApp(process) else { return false }
                coordinator.activateApp(process)
            case .quit: coordinator.quitApplication(process)
            case .forceQuit: coordinator.forceKillProcess(process)
            default: return false
            }
        }
        return true
    }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(content(selection: selection, scroll: scroll))
    }

    @ViewBuilder
    private func content(selection: Int, scroll: ScrollIntent) -> some View {
        let selected = selectedRow(at: selection)
        let selectedPID: Int32? =
            if case .process(let process) = selected { process.pid } else { nil }
        let parent: ProcessEntry? =
            if case .process(let process) = selected { session.process(withPID: process.ppid) } else { nil }

        Group {
            if session.loadState == .loading && session.processes.isEmpty {
                EmptyResults(
                    text: String(localized: "Scanning running processes…"),
                    systemImage: CommandID.processMonitor.sfSymbol)
            } else if rows.isEmpty {
                EmptyResults(text: vm.processMonitorFilter.emptyMessage)
            } else {
                HStack(spacing: 0) {
                    ProcessMonitorList(
                        isGrouped: session.isGrouped,
                        groups: groups,
                        flatProcesses: flatProcesses,
                        collapsedGroupIDs: session.collapsedGroupIDs,
                        isSearching: isSearching,
                        selectedID: selected?.id,
                        scroll: scroll,
                        onSelectRow: { row in
                            if let index = rows.firstIndex(where: { $0.id == row.id }) {
                                vm.selection = index
                            }
                        },
                        onActivateRow: { row in
                            if let index = rows.firstIndex(where: { $0.id == row.id }) {
                                activate(at: index)
                            }
                        },
                        onActionsRow: { row in
                            if let index = rows.firstIndex(where: { $0.id == row.id }) {
                                vm.selection = index
                            }
                            openActions()
                        },
                        onToggleGroup: { groupID in
                            coordinator.toggleGroupCollapsed(groupID)
                        }
                    )
                    .frame(width: metrics.size.clipboardListWidth)
                    Rectangle()
                        .fill(Theme.Colors.separator)
                        .frame(width: Theme.Size.hairline)
                    ProcessMonitorDetail(
                        row: selected,
                        inspection: session.inspectedProcess,
                        parentProcess: parent,
                        isAutoRefreshEnabled: session.isAutoRefreshEnabled,
                        onCopyCommand: coordinator.copyCommand,
                        onCopyWorkingDirectory: coordinator.copyWorkingDirectory,
                        onCopyPort: coordinator.copyPort,
                        onExpandGroup: coordinator.expandGroup)
                }
            }
        }
        .onChange(of: selectedPID) { _, pid in
            session.inspectIfNeeded(pid: pid)
        }
        .onAppear {
            session.inspectIfNeeded(pid: selectedPID)
        }
    }
}

@MainActor
private enum ProcessActionsMenu {
    static func content(
        row: ProcessMonitorRow,
        group: ProcessAppGroup?,
        inspection: ProcessInspection?,
        session: ProcessMonitorSession,
        query: String,
        filter: ProcessMonitorFilter,
        coordinator: ProcessMonitorCoordinator
    ) -> PopoverMenuContent {
        switch row {
        case .group(let group):
            return groupMenu(
                group: group, session: session, query: query, filter: filter,
                coordinator: coordinator)
        case .process(let process):
            return processMenu(
                process: process, group: group, inspection: inspection, session: session,
                query: query, filter: filter, coordinator: coordinator)
        }
    }

    private static func groupMenu(
        group: ProcessAppGroup,
        session: ProcessMonitorSession,
        query: String,
        filter: ProcessMonitorFilter,
        coordinator: ProcessMonitorCoordinator
    ) -> PopoverMenuContent {
        var items: [PopoverMenuItem] = [
            PopoverMenuItem(
                title: String(localized: "Expand Group"), systemImage: "chevron.down",
                shortcut: "↵"
            ) { coordinator.expandGroup(group.id) }
        ]
        if coordinator.canActivateGroup(group) {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Switch to Application"), systemImage: "macwindow",
                    shortcut: "⌘O"
                ) { coordinator.activateGroup(group) })
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Quit Application"), systemImage: "power",
                    shortcut: "⌃⇧Q"
                ) { coordinator.quitGroupApplication(group) })
        }
        items.append(
            PopoverMenuItem(
                title: String(localized: "Terminate All in “\(group.title)”"),
                systemImage: "xmark.circle",
                startsSection: true, shortcut: "⌘↵", isDestructive: true
            ) { coordinator.terminateGroup(group) })
        items.append(
            PopoverMenuItem(
                title: String(localized: "Force Kill All in “\(group.title)”"),
                systemImage: "bolt.slash",
                shortcut: "⌃⌥⇧Q", isDestructive: true
            ) { coordinator.forceKillGroup(group) })

        appendSharedItems(
            to: &items, groupID: nil, isCollapsed: true, session: session, query: query,
            filter: filter, coordinator: coordinator)
        return PopoverMenuContent(
            header: "\(group.title) (\(group.processCount))", items: items)
    }

    private static func processMenu(
        process: ProcessEntry,
        group: ProcessAppGroup?,
        inspection: ProcessInspection?,
        session: ProcessMonitorSession,
        query: String,
        filter: ProcessMonitorFilter,
        coordinator: ProcessMonitorCoordinator
    ) -> PopoverMenuContent {
        var items: [PopoverMenuItem] = [
            PopoverMenuItem(
                title: String(localized: "Copy Command"), systemImage: "doc.on.doc",
                shortcut: "↵"
            ) { coordinator.copyCommand(process) },
            PopoverMenuItem(
                title: String(localized: "Copy Executable Path"), systemImage: "folder",
                shortcut: "⌃⌘C"
            ) { coordinator.copyExecutablePath(process) },
            PopoverMenuItem(
                title: String(localized: "Copy PID"), systemImage: "number",
                shortcut: "⌥⌘C"
            ) { coordinator.copyPID(process) }
        ]

        let matchingInspection = inspection?.pid == process.pid ? inspection : nil
        if let cwd = matchingInspection?.workingDirectory {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Copy Working Directory"), systemImage: "folder.badge.gearshape"
                ) { coordinator.copyWorkingDirectory(cwd) })
        }
        let sockets = matchingInspection?.sockets ?? process.sockets
        if let listenSocket = sockets.first(where: { $0.kind == .tcpListen }) {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Copy Listening Port (:\(listenSocket.localPort))"),
                    systemImage: "network"
                ) { coordinator.copyPort(listenSocket.localPort) })
        }

        if !process.executablePath.isEmpty || process.appBundlePath != nil {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Show in Finder"), systemImage: "folder",
                    shortcut: "⌘F"
                ) { coordinator.revealInFinder(process) })
        }

        if coordinator.canActivateApp(process) {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Switch to Application"), systemImage: "macwindow",
                    startsSection: true, shortcut: "⌘O"
                ) { coordinator.activateApp(process) })
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Quit Application"), systemImage: "power",
                    shortcut: "⌃⇧Q"
                ) { coordinator.quitApplication(process) })
        }

        items.append(
            PopoverMenuItem(
                title: String(localized: "Terminate Process"), systemImage: "xmark.circle",
                startsSection: !coordinator.canActivateApp(process),
                shortcut: "⌘↵", isDestructive: true
            ) { coordinator.terminateProcess(process) })
        items.append(
            PopoverMenuItem(
                title: String(localized: "Force Kill Process"), systemImage: "bolt.slash",
                shortcut: "⌃⌥⇧Q", isDestructive: true
            ) { coordinator.forceKillProcess(process) })

        if let group, group.processes.count > 1 {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Terminate All in “\(group.title)”"),
                    systemImage: "xmark.circle.fill",
                    isDestructive: true
                ) { coordinator.terminateGroup(group) })
        }

        appendSharedItems(
            to: &items, groupID: group?.id, isCollapsed: false, session: session, query: query,
            filter: filter, coordinator: coordinator)
        return PopoverMenuContent(header: "\(process.name) (\(process.pid))", items: items)
    }

    private static func appendSharedItems(
        to items: inout [PopoverMenuItem],
        groupID: String?,
        isCollapsed: Bool,
        session: ProcessMonitorSession,
        query: String,
        filter: ProcessMonitorFilter,
        coordinator: ProcessMonitorCoordinator
    ) {
        if session.isGrouped {
            if let groupID, !isCollapsed {
                items.append(
                    PopoverMenuItem(
                        title: String(localized: "Collapse Group"), systemImage: "chevron.right",
                        startsSection: true
                    ) { coordinator.toggleGroupCollapsed(groupID) })
            }
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Collapse All Groups"),
                    systemImage: "rectangle.compress.vertical",
                    startsSection: groupID == nil || isCollapsed
                ) { coordinator.collapseAllGroups(matching: query, filter: filter) })
            if !session.collapsedGroupIDs.isEmpty {
                items.append(
                    PopoverMenuItem(
                        title: String(localized: "Expand All Groups"),
                        systemImage: "rectangle.expand.vertical"
                    ) { coordinator.expandAllGroups() })
            }
        }
        items.append(
            PopoverMenuItem(
                title: String(localized: "Group by Application"),
                systemImage: session.isGrouped ? "checkmark" : "rectangle.3.group",
                startsSection: !session.isGrouped
            ) { coordinator.toggleGrouping() })

        for (index, sort) in ProcessMonitorSort.allCases.enumerated() {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Sort by \(sort.title)"),
                    systemImage: session.sortOrder == sort ? "checkmark" : sort.systemImage,
                    startsSection: index == 0
                ) { coordinator.setSortOrder(sort) })
        }

        items.append(
            PopoverMenuItem(
                title: session.isAutoRefreshEnabled
                    ? String(localized: "Pause Live Updates")
                    : String(localized: "Resume Live Updates"),
                systemImage: session.isAutoRefreshEnabled ? "pause.circle" : "play.circle",
                startsSection: true
            ) { coordinator.toggleAutoRefresh() })
        items.append(
            PopoverMenuItem(
                title: String(localized: "Refresh"), systemImage: "arrow.clockwise",
                shortcut: "⌘R"
            ) { coordinator.refresh() })
        items.append(
            PopoverMenuItem(
                title: String(localized: "Process Monitor Settings…"), systemImage: "gearshape",
                startsSection: true, shortcut: "⌥⌘,"
            ) { coordinator.openSettings() })
    }
}
