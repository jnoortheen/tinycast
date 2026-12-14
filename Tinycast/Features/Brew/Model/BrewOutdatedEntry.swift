import Foundation

struct BrewOutdatedEntry: Codable, Equatable, Sendable {
    let name: String
    let kind: BrewPackageKind
    let installedVersions: [String]
    let currentVersion: String
    let pinned: Bool
}
