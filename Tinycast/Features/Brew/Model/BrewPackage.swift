import Foundation

enum BrewPackageKind: String, Codable, CaseIterable, Sendable {
    case formula
    case cask

    var title: String {
        switch self {
        case .formula: return String(localized: "Formula")
        case .cask: return String(localized: "Cask")
        }
    }

    var symbol: String {
        switch self {
        case .formula: return "terminal.fill"
        case .cask: return "macwindow"
        }
    }
}

struct BrewPackage: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let fullName: String
    let displayName: String?
    let kind: BrewPackageKind
    let tap: String
    let desc: String?
    let homepage: URL?
    let version: String
    let installedVersion: String?
    let outdated: Bool
    let pinned: Bool
    let installedOnRequest: Bool
    let kegOnly: Bool
    let deprecated: Bool
    let disabled: Bool
    let license: String?
    let dependencies: [String]
    let caveats: String?
    let appArtifacts: [String]
    let aliases: [String]

    init(
        name: String,
        fullName: String? = nil,
        displayName: String? = nil,
        kind: BrewPackageKind,
        tap: String,
        desc: String? = nil,
        homepage: URL? = nil,
        version: String,
        installedVersion: String? = nil,
        outdated: Bool = false,
        pinned: Bool = false,
        installedOnRequest: Bool = false,
        kegOnly: Bool = false,
        deprecated: Bool = false,
        disabled: Bool = false,
        license: String? = nil,
        dependencies: [String] = [],
        caveats: String? = nil,
        appArtifacts: [String] = [],
        aliases: [String] = []
    ) {
        let resolvedFullName = fullName ?? name
        self.id = "\(kind.rawValue):\(resolvedFullName)"
        self.name = name
        self.fullName = resolvedFullName
        self.displayName = displayName
        self.kind = kind
        self.tap = tap
        self.desc = desc
        self.homepage = homepage
        self.version = version
        self.installedVersion = installedVersion
        self.outdated = outdated
        self.pinned = pinned
        self.installedOnRequest = installedOnRequest
        self.kegOnly = kegOnly
        self.deprecated = deprecated
        self.disabled = disabled
        self.license = license
        self.dependencies = dependencies
        self.caveats = caveats
        self.appArtifacts = appArtifacts
        self.aliases = aliases
    }

    var isInstalled: Bool { installedVersion != nil }
    var isCask: Bool { kind == .cask }
    var title: String { displayName ?? name }

    /// Preserves live installed state when rendering a catalog search hit.
    func merging(installed: BrewPackage) -> BrewPackage {
        BrewPackage(
            name: name,
            fullName: fullName,
            displayName: displayName ?? installed.displayName,
            kind: kind,
            tap: tap.isEmpty ? installed.tap : tap,
            desc: desc ?? installed.desc,
            homepage: homepage ?? installed.homepage,
            version: version.isEmpty ? installed.version : version,
            installedVersion: installed.installedVersion,
            outdated: installed.outdated,
            pinned: installed.pinned,
            installedOnRequest: installed.installedOnRequest,
            kegOnly: installed.kegOnly || kegOnly,
            deprecated: deprecated || installed.deprecated,
            disabled: disabled || installed.disabled,
            license: license ?? installed.license,
            dependencies: dependencies.isEmpty ? installed.dependencies : dependencies,
            caveats: caveats ?? installed.caveats,
            appArtifacts: appArtifacts.isEmpty ? installed.appArtifacts : appArtifacts,
            aliases: aliases.isEmpty ? installed.aliases : aliases)
    }

    func markingOutdated(currentVersion: String?, pinned: Bool? = nil) -> BrewPackage {
        BrewPackage(
            name: name,
            fullName: fullName,
            displayName: displayName,
            kind: kind,
            tap: tap,
            desc: desc,
            homepage: homepage,
            version: currentVersion ?? version,
            installedVersion: installedVersion,
            outdated: true,
            pinned: pinned ?? self.pinned,
            installedOnRequest: installedOnRequest,
            kegOnly: kegOnly,
            deprecated: deprecated,
            disabled: disabled,
            license: license,
            dependencies: dependencies,
            caveats: caveats,
            appArtifacts: appArtifacts,
            aliases: aliases)
    }
}
