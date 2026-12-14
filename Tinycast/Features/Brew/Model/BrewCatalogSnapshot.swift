import Foundation

struct BrewCatalogSnapshot: Codable, Equatable, Sendable {
    let fetchedAt: Date
    let packages: [BrewPackage]
}
