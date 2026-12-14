import Foundation

@MainActor
@Observable
final class BrewSession {
    struct Environment: Sendable {
        var locateBrew: @Sendable () async -> URL?
        var fetchInstalled: @Sendable (URL) async throws -> [BrewPackage]
        var fetchOutdated: @Sendable (URL) async throws -> [BrewOutdatedEntry]
        var fetchInfo: @Sendable (String, BrewPackageKind, URL) async throws -> BrewPackage?
        var loadCatalog: @Sendable (_ forceRefresh: Bool) async -> (packages: [BrewPackage], fetchedAt: Date?)
    }

    enum Availability: Equatable {
        case unknown
        case available(String)
        case unavailable
    }

    enum LoadState: Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    private(set) var availability: Availability = .unknown
    private(set) var installed: [BrewPackage] = []
    private(set) var installedState: LoadState = .idle
    private(set) var outdatedState: LoadState = .idle
    private(set) var catalogState: LoadState = .idle
    private(set) var catalogCount = 0
    private(set) var catalogFetchedAt: Date?
    private(set) var searchResults: [BrewPackage] = []
    private(set) var detailOverrides: [String: BrewPackage] = [:]
    private(set) var isRunningCommand = false

    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private var brewURL: URL?
    @ObservationIgnored private var catalog: [BrewPackage] = []
    @ObservationIgnored private var installedByID: [String: BrewPackage] = [:]
    @ObservationIgnored private var searchRevision = 0
    @ObservationIgnored private var installedRevision = 0
    @ObservationIgnored private var outdatedRevision = 0
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var currentSearchQuery = ""
    @ObservationIgnored private var currentSearchFilter: BrewSearchFilter = .all

    init(environment: Environment) {
        self.environment = environment
    }

    convenience init(catalogStore: BrewCatalogStore, customPath: @escaping @MainActor () -> String?) {
        self.init(
            environment: Environment(
                locateBrew: {
                    let path = await MainActor.run { customPath() }
                    return await BrewLocator.locate(customPath: path)
                },
                fetchInstalled: BrewRunner.fetchInstalled,
                fetchOutdated: BrewRunner.fetchOutdated,
                fetchInfo: BrewRunner.fetchInfo,
                loadCatalog: { forceRefresh in
                    let packages = await catalogStore.ensureLoaded(forceRefresh: forceRefresh)
                    let fetchedAt = await MainActor.run { catalogStore.fetchedAt }
                    return (packages, fetchedAt)
                }))
    }

    var outdatedPackages: [BrewPackage] {
        installed.filter(\.outdated)
    }

    func setRunningCommand(_ running: Bool) {
        isRunningCommand = running
    }

    func invalidateBinary() {
        brewURL = nil
        availability = .unknown
    }

    @discardableResult
    func ensureBinary() async -> URL? {
        if let brewURL { return brewURL }
        let located = await environment.locateBrew()
        brewURL = located
        availability = located.map { .available($0.path) } ?? .unavailable
        return located
    }

    func loadInstalled(force: Bool = false) async {
        if !force, installedState == .ready || installedState == .loading { return }
        installedRevision &+= 1
        let revision = installedRevision
        installedState = .loading
        guard let url = await ensureBinary() else {
            guard revision == installedRevision else { return }
            installed = []
            installedByID = [:]
            installedState = .ready
            return
        }
        do {
            let packages = try await environment.fetchInstalled(url)
            guard revision == installedRevision else { return }
            applyInstalled(packages)
            installedState = .ready
        } catch {
            guard revision == installedRevision else { return }
            installedState = .failed(error.localizedDescription)
        }
    }

    func loadOutdated(force: Bool = false) async {
        if !force, outdatedState == .ready || outdatedState == .loading { return }
        outdatedRevision &+= 1
        let revision = outdatedRevision
        outdatedState = .loading
        await loadInstalled(force: force)
        guard revision == outdatedRevision else { return }
        guard let url = await ensureBinary() else {
            outdatedState = .ready
            return
        }
        do {
            let entries = try await environment.fetchOutdated(url)
            guard revision == outdatedRevision else { return }
            mergeOutdated(entries)
            outdatedState = .ready
        } catch {
            guard revision == outdatedRevision else { return }
            outdatedState = .failed(error.localizedDescription)
        }
    }

    func loadCatalog(forceRefresh: Bool = false) async {
        if !forceRefresh, catalogState == .ready || catalogState == .loading { return }
        catalogState = .loading
        let loaded = await environment.loadCatalog(forceRefresh)
        catalog = loaded.packages
        catalogCount = loaded.packages.count
        catalogFetchedAt = loaded.fetchedAt
        catalogState =
            loaded.packages.isEmpty
            ? .failed(String(localized: "Couldn’t load the Homebrew catalog.")) : .ready
        recomputeSearch()
    }

    func syncCatalogMetadata(count: Int, fetchedAt: Date?) {
        catalogCount = count
        catalogFetchedAt = fetchedAt
    }

    func updateSearch(query: String, filter: BrewSearchFilter) {
        currentSearchQuery = query
        currentSearchFilter = filter
        recomputeSearch()
    }

    func installedPackages(matching rawQuery: String, filter: BrewInstalledFilter) -> [BrewPackage] {
        let filtered = installed.filter(filter.matches)
        return BrewSearch.filter(rawQuery, in: filtered, limit: filtered.count)
    }

    func outdatedPackages(matching rawQuery: String) -> [BrewPackage] {
        let packages = outdatedPackages
        return BrewSearch.filter(rawQuery, in: packages, limit: packages.count)
    }

    func resolvedPackage(_ package: BrewPackage) -> BrewPackage {
        var resolved = package
        if let live = installedByID[package.id] {
            resolved = resolved.merging(installed: live)
        }
        if let detail = detailOverrides[package.id] {
            resolved = detail.merging(installed: installedByID[package.id] ?? detail)
        }
        return resolved
    }

    func loadDetailIfNeeded(for package: BrewPackage) {
        detailTask?.cancel()
        if package.isInstalled || detailOverrides[package.id] != nil { return }
        detailTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self, let url = await ensureBinary() else { return }
            guard let info = try? await environment.fetchInfo(package.name, package.kind, url),
                !Task.isCancelled
            else { return }
            detailOverrides[package.id] = info
        }
    }

    func cancelDetailLookup() {
        detailTask?.cancel()
        detailTask = nil
    }

    private func applyInstalled(_ packages: [BrewPackage]) {
        installed = packages.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        installedByID = Dictionary(installed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recomputeSearch()
    }

    private func mergeOutdated(_ entries: [BrewOutdatedEntry]) {
        let byID = Dictionary(
            entries.map { ("\($0.kind.rawValue):\($0.name)", $0) },
            uniquingKeysWith: { first, _ in first })
        installed = installed.map { package in
            let key = "\(package.kind.rawValue):\(package.name)"
            guard let entry = byID[key] else { return package }
            return package.markingOutdated(currentVersion: entry.currentVersion, pinned: entry.pinned)
        }
        installedByID = Dictionary(installed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recomputeSearch()
    }

    private func recomputeSearch() {
        searchRevision &+= 1
        let revision = searchRevision
        let query = currentSearchQuery
        let filter = currentSearchFilter
        let catalog = catalog
        let installed = installed
        let installedByID = installedByID

        if catalog.count <= 300 {
            let merged = Self.mergeSearchPool(
                catalog: catalog, installed: installed, installedByID: installedByID)
            let filtered = merged.filter(filter.matches)
            searchResults = BrewSearch.filter(query, in: filtered, limit: 150)
            return
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let merged = Self.mergeSearchPool(
                catalog: catalog, installed: installed, installedByID: installedByID)
            let filtered = merged.filter(filter.matches)
            let hits = BrewSearch.filter(query, in: filtered, limit: 150)
            await MainActor.run {
                guard let self, revision == self.searchRevision else { return }
                self.searchResults = hits
            }
        }
    }

    private nonisolated static func mergeSearchPool(
        catalog: [BrewPackage], installed: [BrewPackage], installedByID: [String: BrewPackage]
    ) -> [BrewPackage] {
        guard !catalog.isEmpty else { return installed }
        var seen = Set<String>()
        var merged: [BrewPackage] = []
        merged.reserveCapacity(catalog.count + installed.count)
        for item in catalog {
            seen.insert(item.id)
            if let live = installedByID[item.id] {
                merged.append(item.merging(installed: live))
            } else {
                merged.append(item)
            }
        }
        for item in installed where seen.insert(item.id).inserted {
            merged.append(item)
        }
        return merged
    }
}
