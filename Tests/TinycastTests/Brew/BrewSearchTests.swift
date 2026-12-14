import Testing

@testable import Tinycast

struct BrewSearchTests {
    private static let samplePackages: [BrewPackage] = [
        BrewPackage(
            name: "ripgrep", kind: .formula, tap: "homebrew/core",
            desc: "Search tool like grep and The Silver Searcher", version: "14.1.0",
            aliases: ["rg"]),
        BrewPackage(
            name: "grep", kind: .formula, tap: "homebrew/core",
            desc: "GNU grep, egrep and fgrep", version: "3.11", installedVersion: "3.11"),
        BrewPackage(
            name: "ghostty", displayName: "Ghostty", kind: .cask, tap: "homebrew/cask",
            desc: "Terminal emulator", version: "1.1.0")
    ]

    @Test func exactAndPrefixNameMatchesOutrankDescriptionHits() {
        let hits = BrewSearch.filter("grep", in: Self.samplePackages)
        #expect(hits.map(\.name) == ["grep", "ripgrep"])
    }

    @Test func aliasMatchesPackage() {
        let hits = BrewSearch.filter("rg", in: Self.samplePackages)
        #expect(hits.first?.name == "ripgrep")
    }

    @Test func filterPredicateNarrowsByKindAndOutdated() {
        let outdated = Self.samplePackages[1].markingOutdated(currentVersion: "3.12")
        let pool = [Self.samplePackages[0], outdated, Self.samplePackages[2]]
        #expect(pool.filter(BrewSearchFilter.casks.matches).map(\.name) == ["ghostty"])
        #expect(pool.filter(BrewSearchFilter.formulae.matches).map(\.name) == ["ripgrep", "grep"])
        #expect(pool.filter(BrewInstalledFilter.outdated.matches).map(\.name) == ["grep"])
    }
}
