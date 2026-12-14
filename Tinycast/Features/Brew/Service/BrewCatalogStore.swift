import Foundation

/// Fetches and caches a compact Homebrew catalog using a private cacheless session.
@MainActor
@Observable
final class BrewCatalogStore {
    private nonisolated static let formulaeEndpoint = URL(
        string: "https://formulae.brew.sh/api/formula.json")!
    private nonisolated static let casksEndpoint = URL(
        string: "https://formulae.brew.sh/api/cask.json")!
    private static let refreshInterval: TimeInterval = 12 * 3600

    private(set) var packages: [BrewPackage] = []
    private(set) var fetchedAt: Date?
    private(set) var isRefreshing = false

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var activeTask: Task<[BrewPackage], Never>?

    init(fileURL: URL = AppPaths.caches().appendingPathComponent("brew-catalog.json")) {
        self.fileURL = fileURL
    }

    /// Loads the disk cache on demand, refreshing only if missing or past the TTL.
    func ensureLoaded(forceRefresh: Bool = false) async -> [BrewPackage] {
        if packages.isEmpty, let cached = await Self.loadDiskCache(from: fileURL) {
            packages = cached.packages
            fetchedAt = cached.fetchedAt
        }

        let isFresh =
            fetchedAt.map { Date().timeIntervalSince($0) < Self.refreshInterval } ?? false
        if !forceRefresh, isFresh, !packages.isEmpty {
            return packages
        }

        if let activeTask { return await activeTask.value }
        let task = Task { [weak self] () -> [BrewPackage] in
            guard let self else { return [] }
            isRefreshing = true
            defer {
                isRefreshing = false
                activeTask = nil
            }
            if let snapshot = await Self.fetchAndWrite(to: fileURL) {
                packages = snapshot.packages
                fetchedAt = snapshot.fetchedAt
                return snapshot.packages
            }
            if packages.isEmpty {
                let fallback = await Self.loadLocalHomebrewNames()
                if !fallback.isEmpty { packages = fallback }
            }
            return packages
        }
        activeTask = task
        return await task.value
    }

    private nonisolated static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    private nonisolated static func loadDiskCache(from fileURL: URL) async -> BrewCatalogSnapshot? {
        await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: fileURL) else { return nil }
            return try? JSONDecoder().decode(BrewCatalogSnapshot.self, from: data)
        }.value
    }

    private nonisolated static func fetchAndWrite(to fileURL: URL) async -> BrewCatalogSnapshot? {
        async let formulae = body(of: formulaeEndpoint)
        async let casks = body(of: casksEndpoint)
        let (formulaeData, casksData) = await (formulae, casks)
        guard formulaeData != nil || casksData != nil else { return nil }
        return await Task.detached(priority: .utility) {
            guard
                let decoded = try? BrewInfoDecoder.decodeCatalog(
                    formulae: formulaeData, casks: casksData),
                !decoded.isEmpty
            else { return nil }
            let snapshot = BrewCatalogSnapshot(fetchedAt: Date(), packages: decoded)
            if let encoded = try? JSONEncoder().encode(snapshot) {
                try? encoded.write(to: fileURL, options: .atomic)
            }
            return snapshot
        }.value
    }

    /// Fallback for offline Macs that already ran `brew` on the command line.
    private nonisolated static func loadLocalHomebrewNames() async -> [BrewPackage] {
        await Task.detached(priority: .utility) {
            let api = FileManager.default.homeDirectoryForCurrentUser
                .appending(path: "Library/Caches/Homebrew/api")
            let formulaNames = try? String(
                contentsOf: api.appending(path: "formula_names.txt"), encoding: .utf8)
            let caskNames = try? String(
                contentsOf: api.appending(path: "cask_names.txt"), encoding: .utf8)
            return BrewInfoDecoder.decodeNameLists(formulaNames: formulaNames, caskNames: caskNames)
        }.value
    }

    private nonisolated static func body(of url: URL) async -> Data? {
        let request = URLRequest(url: url, timeoutInterval: 20)
        guard let (data, response) = try? await session.data(for: request),
            let http = response as? HTTPURLResponse, http.statusCode == 200
        else { return nil }
        return data
    }
}
