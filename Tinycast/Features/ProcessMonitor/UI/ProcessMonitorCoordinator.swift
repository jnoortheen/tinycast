import AppKit
import Darwin

@MainActor
final class ProcessMonitorCoordinator {
    private let session: ProcessMonitorSession
    private let paletteCoordinator: PaletteCoordinator
    private unowned let core: AppCore

    init(
        session: ProcessMonitorSession,
        paletteCoordinator: PaletteCoordinator,
        core: AppCore
    ) {
        self.session = session
        self.paletteCoordinator = paletteCoordinator
        self.core = core
    }

    func show() {
        paletteCoordinator.togglePalette(mode: .processMonitor)
    }

    func prepare() {
        let settings = core.settings
        core.palette.processMonitorFilter = settings.processMonitorDefaultFilter
        session.open(
            pollIntervalSeconds: settings.processMonitorPollIntervalSeconds,
            isGrouped: settings.processMonitorGroupByDefault,
            collapseGroupsByDefault: settings.processMonitorCollapseGroupsByDefault,
            defaultSort: settings.processMonitorDefaultSort)
    }

    func applySettings() {
        let settings = core.settings
        session.updatePollInterval(settings.processMonitorPollIntervalSeconds)
        if session.isGrouped != settings.processMonitorGroupByDefault {
            session.isGrouped = settings.processMonitorGroupByDefault
            if !session.isGrouped { session.expandAllGroups() }
        }
    }

    func openSettings() {
        paletteCoordinator.hidePalette(restoreFocus: false)
        core.settingsCoordinator.show(SettingsRequest(tab: .processMonitor))
    }

    func toggleGrouping() {
        session.toggleGrouping()
    }

    func refresh() {
        session.refresh(measureCPU: true, continuePolling: session.isAutoRefreshEnabled)
    }

    func toggleAutoRefresh() {
        session.toggleAutoRefresh()
    }

    func setSortOrder(_ sort: ProcessMonitorSort) {
        session.setSortOrder(sort)
    }

    func toggleGroupCollapsed(_ groupID: String) {
        session.toggleGroupCollapsed(groupID)
    }

    func expandGroup(_ groupID: String) {
        session.expandGroup(groupID)
    }

    func collapseAllGroups(matching query: String, filter: ProcessMonitorFilter) {
        session.collapseAllGroups(matching: query, filter: filter)
    }

    func expandAllGroups() {
        session.expandAllGroups()
    }

    func copyCommand(_ entry: ProcessEntry) {
        writeToPasteboard(entry.commandLine)
        core.showMessage(String(localized: "Copied command"))
    }

    func copyExecutablePath(_ entry: ProcessEntry) {
        let path = entry.executablePath.isEmpty ? entry.commandLine : entry.executablePath
        writeToPasteboard(path)
        core.showMessage(String(localized: "Copied executable path"))
    }

    func copyPID(_ entry: ProcessEntry) {
        writeToPasteboard(String(entry.pid))
        core.showMessage(String(localized: "Copied PID \(entry.pid)"))
    }

    func copyWorkingDirectory(_ path: String) {
        writeToPasteboard(path)
        core.showMessage(String(localized: "Copied working directory"))
    }

    func copyPort(_ port: Int) {
        writeToPasteboard(String(port))
        core.showMessage(String(localized: "Copied port \(port)"))
    }

    func revealInFinder(_ entry: ProcessEntry) {
        let path = entry.executablePath.isEmpty ? entry.appBundlePath : entry.executablePath
        guard let path, !path.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        paletteCoordinator.hidePalette(restoreFocus: false)
    }

    func canActivateApp(_ entry: ProcessEntry) -> Bool {
        runningApplication(for: entry) != nil
    }

    func activateApp(_ entry: ProcessEntry) {
        guard let app = runningApplication(for: entry) else { return }
        app.activate()
        paletteCoordinator.hidePalette(restoreFocus: false)
    }

    func activateGroup(_ group: ProcessAppGroup) {
        guard let app = runningApplication(for: group) else { return }
        app.activate()
        paletteCoordinator.hidePalette(restoreFocus: false)
    }

    func canActivateGroup(_ group: ProcessAppGroup) -> Bool {
        runningApplication(for: group) != nil
    }

    func quitApplication(_ entry: ProcessEntry) {
        guard let app = runningApplication(for: entry) else {
            terminateProcess(entry)
            return
        }
        let appName = app.localizedName ?? entry.appName ?? entry.name
        if app.terminate() {
            core.showMessage(String(localized: "Quitting \(appName)"))
            schedulePostSignalRefresh()
        } else {
            terminateProcess(entry)
        }
    }

    func quitGroupApplication(_ group: ProcessAppGroup) {
        guard let app = runningApplication(for: group) else {
            terminateGroup(group)
            return
        }
        if app.terminate() {
            core.showMessage(String(localized: "Quitting \(group.title)"))
            schedulePostSignalRefresh()
        } else {
            terminateGroup(group)
        }
    }

    func terminateProcess(_ entry: ProcessEntry) {
        confirmAndSignal(
            entry,
            signal: SIGTERM,
            title: String(localized: "Terminate “\(entry.name)” (PID \(entry.pid))?"),
            message: String(
                localized: "Sends SIGTERM so the process can clean up and exit."),
            confirmTitle: String(localized: "Terminate"),
            tone: .neutral,
            doneMessage: String(localized: "Sent terminate signal to \(entry.name)"))
    }

    func forceKillProcess(_ entry: ProcessEntry) {
        confirmAndSignal(
            entry,
            signal: SIGKILL,
            title: String(localized: "Force Kill “\(entry.name)” (PID \(entry.pid))?"),
            message: String(
                localized: "Immediately kills the process (SIGKILL). Unsaved work may be lost."),
            confirmTitle: String(localized: "Force Kill"),
            tone: .danger,
            doneMessage: String(localized: "Force killed \(entry.name)"))
    }

    func terminateGroup(_ group: ProcessAppGroup) {
        confirmAndSignalGroup(
            group,
            signal: SIGTERM,
            title: String(localized: "Terminate all \(group.processes.count) processes in “\(group.title)”?" ),
            message: String(
                localized: "Sends SIGTERM to every process in this group."),
            confirmTitle: String(localized: "Terminate All"),
            tone: .neutral,
            doneVerb: String(localized: "Terminated"))
    }

    func forceKillGroup(_ group: ProcessAppGroup) {
        confirmAndSignalGroup(
            group,
            signal: SIGKILL,
            title: String(localized: "Force Kill all \(group.processes.count) processes in “\(group.title)”?" ),
            message: String(
                localized: "Immediately kills every process in this group (SIGKILL). Unsaved work may be lost."),
            confirmTitle: String(localized: "Force Kill All"),
            tone: .danger,
            doneVerb: String(localized: "Force killed"))
    }

    private func confirmAndSignal(
        _ entry: ProcessEntry,
        signal: Int32,
        title: String,
        message: String,
        confirmTitle: String,
        tone: DialogTone,
        doneMessage: String
    ) {
        if entry.pid == ProcessInfo.processInfo.processIdentifier {
            core.showMessage(
                String(localized: "Use Quit Tinycast to close Tinycast itself"), tone: .neutral)
            return
        }
        Task {
            guard
                await core.confirm(
                    title: title, message: message, symbol: CommandID.processMonitor.sfSymbol,
                    confirmTitle: confirmTitle, tone: tone, confirmRole: .destructive)
            else { return }
            if Darwin.kill(entry.pid, signal) == 0 {
                core.showMessage(doneMessage)
                schedulePostSignalRefresh()
            } else {
                let code = errno
                if code == ESRCH {
                    core.showMessage(String(localized: "Process already exited"), tone: .neutral)
                    session.refresh(measureCPU: false, continuePolling: session.isAutoRefreshEnabled)
                } else {
                    let detail = String(cString: strerror(code))
                    core.showMessage(
                        String(localized: "Couldn’t signal \(entry.name): \(detail)"),
                        tone: .danger)
                }
            }
        }
    }

    private func confirmAndSignalGroup(
        _ group: ProcessAppGroup,
        signal: Int32,
        title: String,
        message: String,
        confirmTitle: String,
        tone: DialogTone,
        doneVerb: String
    ) {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let targets = group.processes.filter { $0.pid != selfPID }
        guard !targets.isEmpty else {
            core.showMessage(
                String(localized: "Use Quit Tinycast to close Tinycast itself"), tone: .neutral)
            return
        }
        Task {
            guard
                await core.confirm(
                    title: title, message: message, symbol: CommandID.processMonitor.sfSymbol,
                    confirmTitle: confirmTitle, tone: tone, confirmRole: .destructive)
            else { return }
            var signaled = 0
            var failed = 0
            for entry in targets {
                if Darwin.kill(entry.pid, signal) == 0 || errno == ESRCH {
                    signaled += 1
                } else {
                    failed += 1
                }
            }
            if failed == 0 {
                core.showMessage("\(doneVerb) \(signaled) · \(group.title)")
            } else {
                core.showMessage(
                    String(localized: "Signaled \(signaled), \(failed) failed in \(group.title)"),
                    tone: .danger)
            }
            schedulePostSignalRefresh()
        }
    }

    private func schedulePostSignalRefresh() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self else { return }
            session.refresh(measureCPU: true, continuePolling: session.isAutoRefreshEnabled)
        }
    }

    private func runningApplication(for entry: ProcessEntry) -> NSRunningApplication? {
        if entry.isRunningApp, let direct = NSRunningApplication(processIdentifier: entry.pid),
            !direct.isTerminated
        {
            return direct
        }
        if let bundleID = entry.appBundleID {
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first { !$0.isTerminated }
        }
        return nil
    }

    private func runningApplication(for group: ProcessAppGroup) -> NSRunningApplication? {
        if let running = group.processes.first(where: \.isRunningApp) {
            return runningApplication(for: running)
        }
        if let bundleID = group.bundleID {
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first { !$0.isTerminated }
        }
        return nil
    }

    private func writeToPasteboard(_ string: String) {
        let board = NSPasteboard.general
        board.declareTypes([.string], owner: nil)
        board.setString(string, forType: .string)
    }
}
