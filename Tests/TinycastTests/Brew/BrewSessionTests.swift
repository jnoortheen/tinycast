import Foundation
import Testing

@testable import Tinycast

@MainActor
struct BrewSessionTests {
    @Test func unavailableBrewSetsUnavailableStateAndEmptyInstalled() async {
        let session = BrewSession(
            environment: BrewSession.Environment(
                locateBrew: { nil },
                fetchInstalled: { _ in [] },
                fetchOutdated: { _ in [] },
                fetchInfo: { _, _, _ in nil },
                loadCatalog: { _ in ([], nil) }))

        await session.loadInstalled()
        #expect(session.availability == .unavailable)
        #expect(session.installedState == .ready)
        #expect(session.installed.isEmpty)
    }

    @Test func mergesInstalledAndOutdatedStateIntoSearchResults() async {
        let brewURL = URL(filePath: "/opt/homebrew/bin/brew")
        let installedFormula = BrewPackage(
            name: "wget", kind: .formula, tap: "homebrew/core", desc: "Retriever",
            version: "1.25.0", installedVersion: "1.24.0")
        let catalogCask = BrewPackage(
            name: "firefox", displayName: "Mozilla Firefox", kind: .cask, tap: "homebrew/cask",
            desc: "Browser", version: "161.0")
        let catalogFormula = BrewPackage(
            name: "wget", kind: .formula, tap: "homebrew/core", desc: "Retriever", version: "1.25.0")

        let session = BrewSession(
            environment: BrewSession.Environment(
                locateBrew: { brewURL },
                fetchInstalled: { _ in [installedFormula] },
                fetchOutdated: { _ in
                    [
                        BrewOutdatedEntry(
                            name: "wget", kind: .formula, installedVersions: ["1.24.0"],
                            currentVersion: "1.25.1", pinned: false)
                    ]
                },
                fetchInfo: { _, _, _ in nil },
                loadCatalog: { _ in ([catalogFormula, catalogCask], Date()) }))

        await session.loadOutdated()
        await session.loadCatalog()

        #expect(session.outdatedPackages.count == 1)
        #expect(session.outdatedPackages.first?.version == "1.25.1")

        let resolved = session.resolvedPackage(catalogFormula)
        #expect(resolved.isInstalled)
        #expect(resolved.outdated)
        #expect(resolved.installedVersion == "1.24.0")
    }
}
