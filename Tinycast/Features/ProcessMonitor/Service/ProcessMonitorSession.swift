import Foundation

@MainActor
@Observable
final class ProcessMonitorSession {
    struct Environment: Sendable {
        var currentUID: @Sendable () -> UInt32
        var sample: @Sendable (_ previous: ProcessSampleSnapshot?) async -> ProcessSampleSnapshot
        var inspect: @Sendable (Int32) async -> ProcessInspection
    }

    enum LoadState: Equatable {
        case idle
        case loading
        case ready
    }

    private(set) var processes: [ProcessEntry] = []
    private(set) var loadState: LoadState = .idle
    private(set) var lastUpdated: Date?
    private(set) var sampleRevision = 0
    private(set) var isAutoRefreshEnabled = true
    private(set) var isAutoRefreshPaused = false
    private(set) var collapsedGroupIDs: Set<String> = []
    private(set) var inspectedProcess: ProcessInspection?
    var sortOrder: ProcessMonitorSort = .cpu
    var isGrouped = true
    var pollIntervalSeconds = ProcessMonitorConfiguration.defaultPollIntervalSeconds

    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private var previousSnapshot: ProcessSampleSnapshot?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var inspectTask: Task<Void, Never>?
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var inspectGeneration = 0
    @ObservationIgnored private var selectedPIDForInspection: Int32?
    @ObservationIgnored private var pendingCollapseOnLoad = false

    init(environment: Environment) {
        self.environment = environment
    }

    convenience init() {
        self.init(
            environment: Environment(
                currentUID: { getuid() },
                sample: { previous in
                    let apps = await MainActor.run { ProcessSampler.runningAppsByPID() }
                    return await ProcessSampler.capture(runningApps: apps, previous: previous)
                },
                inspect: { pid in
                    await ProcessSampler.inspect(pid: pid)
                }))
    }

    func open(
        pollIntervalSeconds: Int? = nil,
        isGrouped: Bool? = nil,
        collapseGroupsByDefault: Bool = false,
        defaultSort: ProcessMonitorSort? = nil
    ) {
        if let pollIntervalSeconds {
            self.pollIntervalSeconds = Self.clampedPollInterval(pollIntervalSeconds)
        }
        if let isGrouped {
            self.isGrouped = isGrouped
        }
        if let defaultSort {
            self.sortOrder = defaultSort
        }
        collapsedGroupIDs.removeAll()
        pendingCollapseOnLoad = self.isGrouped && collapseGroupsByDefault
        if pendingCollapseOnLoad, !processes.isEmpty {
            applyPendingCollapse()
        }
        refresh(measureCPU: previousSnapshot == nil, continuePolling: isAutoRefreshEnabled)
    }

    func updatePollInterval(_ seconds: Int) {
        let clamped = Self.clampedPollInterval(seconds)
        guard clamped != pollIntervalSeconds else { return }
        pollIntervalSeconds = clamped
        if refreshTask != nil, isAutoRefreshEnabled {
            refresh(measureCPU: false, continuePolling: true)
        }
    }

    func toggleGrouping() {
        isGrouped.toggle()
        if !isGrouped {
            collapsedGroupIDs.removeAll()
        }
    }

    func refresh(measureCPU: Bool = false, continuePolling: Bool = false) {
        refreshGeneration &+= 1
        let generation = refreshGeneration
        refreshTask?.cancel()
        if processes.isEmpty { loadState = .loading }

        refreshTask = Task { [weak self] in
            guard let self else { return }
            let baseline = await environment.sample(previousSnapshot)
            guard !Task.isCancelled, generation == refreshGeneration else { return }
            apply(baseline)

            // First open needs two samples separated briefly so initial CPU% and I/O rates appear.
            if measureCPU {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, generation == refreshGeneration else { return }
                let delta = await environment.sample(previousSnapshot)
                guard !Task.isCancelled, generation == refreshGeneration else { return }
                apply(delta)
                refreshInspectionIfSelected()
            } else {
                refreshInspectionIfSelected()
            }

            while continuePolling, isAutoRefreshEnabled, !Task.isCancelled,
                generation == refreshGeneration
            {
                try? await Task.sleep(for: .seconds(pollIntervalSeconds))
                guard !Task.isCancelled, generation == refreshGeneration, isAutoRefreshEnabled else {
                    return
                }
                guard !isAutoRefreshPaused else { continue }
                let next = await environment.sample(previousSnapshot)
                guard !Task.isCancelled, generation == refreshGeneration, !isAutoRefreshPaused else {
                    continue
                }
                apply(next)
                refreshInspectionIfSelected()
            }
        }
    }

    func stop() {
        refreshGeneration &+= 1
        inspectGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        inspectTask?.cancel()
        inspectTask = nil
    }

    func setAutoRefreshPaused(_ paused: Bool) {
        isAutoRefreshPaused = paused
    }

    func toggleAutoRefresh() {
        isAutoRefreshEnabled.toggle()
        if isAutoRefreshEnabled {
            refresh(measureCPU: false, continuePolling: true)
        } else {
            refreshGeneration &+= 1
            refreshTask?.cancel()
            refreshTask = nil
        }
    }

    func inspectIfNeeded(pid: Int32?) {
        selectedPIDForInspection = pid
        guard let pid else {
            inspectGeneration &+= 1
            inspectTask?.cancel()
            inspectTask = nil
            inspectedProcess = nil
            return
        }
        guard inspectedProcess?.pid != pid else { return }
        runInspect(pid: pid)
    }

    func flatProcesses(matching query: String, filter: ProcessMonitorFilter) -> [ProcessEntry] {
        ProcessGrouping.flatProcesses(
            processes, currentUID: environment.currentUID(), query: query,
            filter: filter, sort: sortOrder)
    }

    func groups(matching query: String, filter: ProcessMonitorFilter) -> [ProcessAppGroup] {
        ProcessGrouping.group(
            processes, currentUID: environment.currentUID(), query: query,
            filter: filter, sort: sortOrder)
    }

    func rows(matching query: String, filter: ProcessMonitorFilter) -> [ProcessMonitorRow] {
        if !isGrouped {
            return flatProcesses(matching: query, filter: filter).map(ProcessMonitorRow.process)
        }
        let grouped = groups(matching: query, filter: filter)
        return ProcessGrouping.rows(from: grouped, collapsedGroupIDs: collapsedGroupIDs, query: query)
    }

    func toggleGroupCollapsed(_ groupID: String) {
        if collapsedGroupIDs.contains(groupID) {
            collapsedGroupIDs.remove(groupID)
        } else {
            collapsedGroupIDs.insert(groupID)
        }
    }

    func expandGroup(_ groupID: String) {
        collapsedGroupIDs.remove(groupID)
    }

    func collapseAllGroups(matching query: String, filter: ProcessMonitorFilter) {
        collapsedGroupIDs.formUnion(groups(matching: query, filter: filter).map(\.id))
    }

    func expandAllGroups() {
        collapsedGroupIDs.removeAll()
    }

    func setSortOrder(_ sort: ProcessMonitorSort) {
        sortOrder = sort
    }

    func process(withPID pid: Int32) -> ProcessEntry? {
        processes.first { $0.pid == pid }
    }

    private func refreshInspectionIfSelected() {
        guard let pid = selectedPIDForInspection else { return }
        runInspect(pid: pid)
    }

    private func runInspect(pid: Int32) {
        inspectGeneration &+= 1
        let generation = inspectGeneration
        inspectTask?.cancel()
        inspectTask = Task { [weak self] in
            guard let self else { return }
            let result = await environment.inspect(pid)
            guard !Task.isCancelled, generation == inspectGeneration,
                selectedPIDForInspection == pid
            else { return }
            inspectedProcess = result
        }
    }

    private func apply(_ snapshot: ProcessSampleSnapshot) {
        previousSnapshot = snapshot
        processes = snapshot.entries
        if pendingCollapseOnLoad, !processes.isEmpty {
            applyPendingCollapse()
        }
        loadState = .ready
        lastUpdated = Date()
        sampleRevision &+= 1
    }

    private func applyPendingCollapse() {
        pendingCollapseOnLoad = false
        guard isGrouped else { return }
        let allGroups = ProcessGrouping.group(
            processes, currentUID: environment.currentUID(), query: "",
            filter: .all, sort: sortOrder)
        collapsedGroupIDs = Set(allGroups.map(\.id))
    }

    private static func clampedPollInterval(_ seconds: Int) -> Int {
        min(
            max(seconds, ProcessMonitorConfiguration.pollIntervalSecondsRange.lowerBound),
            ProcessMonitorConfiguration.pollIntervalSecondsRange.upperBound)
    }
}
