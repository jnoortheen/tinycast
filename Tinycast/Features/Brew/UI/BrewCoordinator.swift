import AppKit
import Foundation

@MainActor
@Observable
final class BrewCoordinator {
    private struct QueuedRun {
        let action: BrewActionKind
    }

    private let session: BrewSession
    private let catalogStore: BrewCatalogStore
    private let settings: AppSettings
    private let appIndex: AppIndex
    private let palette: PaletteState
    private let paletteCoordinator: PaletteCoordinator
    private let settingsCoordinator: SettingsCoordinator
    private let activationPolicy: ActivationPolicy
    private unowned let core: AppCore

    @ObservationIgnored private lazy var outputPresenter = CommandOutputPresenter(
        activation: activationPolicy,
        rerun: { [unowned self] in self.rerunOutput(id: $0) },
        stop: { [unowned self] in self.stopOutputRun(id: $0) },
        openSettings: { [unowned self] in self.settingsCoordinator.showSettings(tab: .brew) })

    @ObservationIgnored private var liveRun: (id: UUID, stop: @Sendable () -> Void)?
    @ObservationIgnored private var runHistory: [UUID: QueuedRun] = [:]
    @ObservationIgnored private var runTask: Task<Void, Never>?

    init(
        session: BrewSession,
        catalogStore: BrewCatalogStore,
        settings: AppSettings,
        appIndex: AppIndex,
        palette: PaletteState,
        paletteCoordinator: PaletteCoordinator,
        settingsCoordinator: SettingsCoordinator,
        activationPolicy: ActivationPolicy,
        core: AppCore
    ) {
        self.session = session
        self.catalogStore = catalogStore
        self.settings = settings
        self.appIndex = appIndex
        self.palette = palette
        self.paletteCoordinator = paletteCoordinator
        self.settingsCoordinator = settingsCoordinator
        self.activationPolicy = activationPolicy
        self.core = core
    }

    // MARK: - Feature presence

    func applyEnabled() {
        let commands = Set(SettingsTab.brew.ownedCommands)
        appIndex.setCommandsVisible(commands, settings.brewEnabled)
        guard !settings.brewEnabled else { return }
        session.cancelDetailLookup()
        if palette.mode == .brewSearch || palette.mode == .brewInstalled || palette.mode == .brewOutdated {
            palette.prepare(mode: .launcher)
        }
    }

    func customPathChanged() {
        session.invalidateBinary()
        Task { await session.ensureBinary() }
    }

    func checkStatus() {
        Task {
            _ = await session.ensureBinary()
            session.syncCatalogMetadata(count: catalogStore.packages.count, fetchedAt: catalogStore.fetchedAt)
        }
    }

    func refreshCatalog() {
        Task { await session.loadCatalog(forceRefresh: true) }
    }

    // MARK: - Navigation

    func showSearch(query: String = "") {
        guard settings.brewEnabled else { return }
        paletteCoordinator.togglePalette(mode: .brewSearch, seeding: query.isEmpty ? nil : query)
    }

    func showInstalled() {
        guard settings.brewEnabled else { return }
        paletteCoordinator.togglePalette(mode: .brewInstalled)
    }

    func showOutdated() {
        guard settings.brewEnabled else { return }
        paletteCoordinator.togglePalette(mode: .brewOutdated)
    }

    func prepareSearch() {
        session.updateSearch(query: palette.query, filter: palette.brewSearchFilter)
        Task {
            async let installed: Void = session.loadInstalled()
            async let catalog: Void = session.loadCatalog()
            _ = await (installed, catalog)
        }
    }

    func prepareInstalled() {
        Task { await session.loadInstalled() }
    }

    func prepareOutdated() {
        Task { await session.loadOutdated() }
    }

    func refreshActiveScreen() {
        switch palette.mode {
        case .brewSearch:
            Task {
                async let installed: Void = session.loadInstalled(force: true)
                async let catalog: Void = session.loadCatalog(forceRefresh: true)
                _ = await (installed, catalog)
            }
        case .brewInstalled:
            Task { await session.loadInstalled(force: true) }
        case .brewOutdated:
            Task { await session.loadOutdated(force: true) }
        default:
            break
        }
    }

    // MARK: - Package actions

    func install(_ package: BrewPackage) {
        startStreaming(.install(name: package.fullName, kind: package.kind))
    }

    func upgrade(_ package: BrewPackage) {
        startStreaming(.upgrade(name: package.fullName, kind: package.kind))
    }

    func reinstall(_ package: BrewPackage) {
        startStreaming(.reinstall(name: package.fullName, kind: package.kind))
    }

    func uninstall(_ package: BrewPackage) {
        Task {
            guard
                await core.confirm(
                    title: String(localized: "Uninstall “\(package.name)”?" ),
                    message: String(
                        localized: "Homebrew will remove \(package.name) from this Mac."),
                    symbol: "trash",
                    confirmTitle: String(localized: "Uninstall"))
            else { return }
            startStreaming(.uninstall(name: package.fullName, kind: package.kind))
        }
    }

    func togglePin(_ package: BrewPackage) {
        guard !package.isCask else { return }
        let action: BrewActionKind =
            package.pinned ? .unpin(name: package.name) : .pin(name: package.name)
        Task {
            guard let brewURL = await requireBrewBinary() else { return }
            let progressMessage =
                package.pinned
                ? String(localized: "Unpinning \(package.name)…")
                : String(localized: "Pinning \(package.name)…")
            core.showProgress(progressMessage)
            do {
                try await BrewRunner.runSimple(action, brewURL: brewURL)
                await session.loadInstalled(force: true)
                core.hideProgress()
                core.showMessage(
                    package.pinned
                        ? String(localized: "Unpinned \(package.name)")
                        : String(localized: "Pinned \(package.name)"))
            } catch {
                core.hideProgress()
                await core.showNotice(
                    title: action.title,
                    message: error.localizedDescription,
                    symbol: action.symbol,
                    tone: .danger)
            }
        }
    }

    func runUpdate() {
        startStreaming(.update)
    }

    func runUpgradeAll() {
        startStreaming(.upgradeAll)
    }

    func runCleanup() {
        startStreaming(.cleanup)
    }

    func openHomepage(_ package: BrewPackage) {
        guard let url = package.homepage else { return }
        paletteCoordinator.hidePalette(restoreFocus: false)
        AppLauncher.open(url)
    }

    func openHomebrewWebsite() {
        guard let url = URL(string: "https://brew.sh") else { return }
        paletteCoordinator.hidePalette(restoreFocus: false)
        AppLauncher.open(url)
    }

    func openSettings() {
        paletteCoordinator.hidePalette(restoreFocus: false)
        settingsCoordinator.showSettings(tab: .brew)
    }

    func installedAppURL(for package: BrewPackage) -> URL? {
        guard package.isCask else { return nil }
        let fileManager = FileManager.default
        let userApps = fileManager.homeDirectoryForCurrentUser.appending(path: "Applications")
        for appName in package.appArtifacts {
            for directory in [URL(filePath: "/Applications"), userApps] {
                let candidate = directory.appending(path: appName)
                if fileManager.fileExists(atPath: candidate.path) { return candidate }
            }
        }
        return nil
    }

    func installDirectoryURL(for package: BrewPackage) -> URL? {
        guard package.isInstalled, case .available(let binaryPath) = session.availability else {
            return nil
        }
        let prefix = URL(filePath: binaryPath).deletingLastPathComponent().deletingLastPathComponent()
        let folder = package.isCask ? "Caskroom" : "Cellar"
        let candidate = prefix.appending(path: "\(folder)/\(package.name)")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    func openApp(_ package: BrewPackage) {
        guard let appURL = installedAppURL(for: package) else { return }
        paletteCoordinator.hidePalette(restoreFocus: false)
        AppLauncher.launch(appURL, allowsRunningApplicationSubstitution: false)
    }

    func revealInFinder(_ package: BrewPackage) {
        guard let url = installedAppURL(for: package) ?? installDirectoryURL(for: package) else {
            return
        }
        paletteCoordinator.hidePalette(restoreFocus: false)
        AppLauncher.showInFinder(url)
    }

    func copyName(_ package: BrewPackage) {
        Paster.copyPlainText(package.name)
        core.showMessage(String(localized: "Copied package name"))
    }

    func copyInstallCommand(_ package: BrewPackage) {
        Paster.copyPlainText(BrewCommandLine.installCommand(for: package))
        core.showMessage(String(localized: "Copied install command"))
    }

    func focusOutputWindow() -> Bool {
        outputPresenter.focusExisting()
    }

    func prepareForTermination() {
        liveRun?.stop()
        runTask?.cancel()
        session.cancelDetailLookup()
    }

    // MARK: - Streaming execution

    private func startStreaming(_ action: BrewActionKind) {
        guard settings.brewEnabled else { return }
        if liveRun != nil {
            _ = outputPresenter.focusExisting()
            core.showMessage(String(localized: "A Brew operation is already running"), tone: .neutral)
            return
        }
        if paletteCoordinator.isVisible { paletteCoordinator.hidePalette(restoreFocus: false) }

        runTask = Task { [weak self] in
            guard let self else { return }
            guard let brewURL = await requireBrewBinary() else { return }
            await executeStream(action, brewURL: brewURL)
        }
    }

    private func executeStream(_ action: BrewActionKind, brewURL: URL) async {
        let commandID = UUID()
        runHistory[commandID] = QueuedRun(action: action)
        let session = BrewRunner.stream(action, brewURL: brewURL)
        let runID = outputPresenter.begin(
            commandID: commandID,
            name: action.title,
            commandText: BrewCommandLine.displayCommand(for: action),
            symbol: action.symbol)
        liveRun = (runID, session.stop)
        self.session.setRunningCommand(true)
        defer {
            if liveRun?.id == runID { liveRun = nil }
            self.session.setRunningCommand(false)
        }

        for await event in session.events {
            switch event {
            case .output(let text):
                outputPresenter.append(text, to: runID)
            case .finished(let result):
                outputPresenter.finish(
                    CommandOutcome(
                        summary: summary(of: result),
                        hint: nil,
                        succeeded: result.succeeded,
                        finishedAt: Date()),
                    for: runID)
                await refreshAfterCommand(action)
            }
        }
    }

    private func refreshAfterCommand(_ action: BrewActionKind) async {
        switch action {
        case .update:
            await session.loadOutdated(force: true)
        case .cleanup:
            break
        default:
            await session.loadInstalled(force: true)
            if palette.mode == .brewOutdated {
                await session.loadOutdated(force: true)
            }
        }
    }

    private func rerunOutput(id: UUID) {
        guard let queued = runHistory[id] else { return }
        startStreaming(queued.action)
    }

    private func stopOutputRun(id: UUID) {
        guard let liveRun, liveRun.id == id else { return }
        liveRun.stop()
    }

    private func requireBrewBinary() async -> URL? {
        if let url = await session.ensureBinary() { return url }
        await core.showNotice(
            title: String(localized: "Homebrew Not Found"),
            message: String(
                localized: """
                    Tinycast could not find brew. Install Homebrew from brew.sh or set its path in \
                    Settings ▸ Brew.
                    """),
            symbol: SettingsTab.brew.systemImage,
            tone: .danger)
        return nil
    }

    private func summary(of result: ShellCommandResult) -> String {
        switch result.termination {
        case .launchFailed:
            return String(localized: "brew could not be started.")
        case .stopped:
            return String(localized: "Stopped")
        case .exited(let status):
            return status == 0
                ? String(localized: "Finished successfully.")
                : String(localized: "brew exited with status \(status).")
        }
    }
}
