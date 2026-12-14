import Foundation
import Testing

@testable import Tinycast

struct BrewInfoDecoderTests {
    @Test func decodesInstalledFormulaeAndCasks() throws {
        let json = """
            {
              "formulae": [
                {
                  "name": "wget",
                  "full_name": "wget",
                  "tap": "homebrew/core",
                  "aliases": ["wget2"],
                  "desc": "Internet file retriever",
                  "license": "GPL-3.0-or-later",
                  "homepage": "https://www.gnu.org/software/wget/",
                  "versions": { "stable": "1.25.0", "head": "HEAD" },
                  "revision": 2,
                  "keg_only": false,
                  "dependencies": ["gettext", "libidn2"],
                  "caveats": null,
                  "installed": [{ "version": "1.25.0_1", "installed_on_request": true }],
                  "pinned": true,
                  "outdated": true,
                  "deprecated": false,
                  "disabled": false
                }
              ],
              "casks": [
                {
                  "token": "firefox",
                  "full_token": "firefox",
                  "tap": "homebrew/cask",
                  "name": ["Mozilla Firefox"],
                  "desc": "Web browser",
                  "homepage": "https://www.mozilla.org/firefox/",
                  "version": "161.0.1",
                  "installed": "151.0.4",
                  "outdated": true,
                  "artifacts": [
                    { "uninstall": [{ "quit": "org.mozilla.firefox" }] },
                    { "app": ["Firefox.app"], "target": "/Applications/Firefox.app" }
                  ],
                  "caveats": "Requires macOS 13+"
                }
              ]
            }
            """
        let packages = try BrewInfoDecoder.decodeInfo(Data(json.utf8))
        #expect(packages.count == 2)

        let formula = try #require(packages.first)
        #expect(formula.kind == .formula)
        #expect(formula.name == "wget")
        #expect(formula.version == "1.25.0_2")
        #expect(formula.installedVersion == "1.25.0_1")
        #expect(formula.isInstalled)
        #expect(formula.pinned)
        #expect(formula.outdated)
        #expect(formula.dependencies == ["gettext", "libidn2"])
        #expect(formula.aliases == ["wget2"])

        let cask = try #require(packages.last)
        #expect(cask.kind == .cask)
        #expect(cask.name == "firefox")
        #expect(cask.displayName == "Mozilla Firefox")
        #expect(cask.installedVersion == "151.0.4")
        #expect(cask.appArtifacts == ["Firefox.app"])
        #expect(cask.caveats == "Requires macOS 13+")
    }

    @Test func decodesOutdatedPayloadIncludingStringOrArrayInstalledVersions() throws {
        let json = """
            {
              "formulae": [
                {
                  "name": "jq",
                  "installed_versions": ["1.7"],
                  "current_version": "1.7.1",
                  "pinned": false
                }
              ],
              "casks": [
                {
                  "name": "raycast",
                  "installed_versions": "1.80.0",
                  "current_version": "1.81.0"
                }
              ]
            }
            """
        let entries = try BrewInfoDecoder.decodeOutdated(Data(json.utf8))
        #expect(entries == [
            BrewOutdatedEntry(
                name: "jq", kind: .formula, installedVersions: ["1.7"], currentVersion: "1.7.1",
                pinned: false),
            BrewOutdatedEntry(
                name: "raycast", kind: .cask, installedVersions: ["1.80.0"],
                currentVersion: "1.81.0", pinned: false)
        ])
    }

    @Test func decodesNameListFallback() {
        let packages = BrewInfoDecoder.decodeNameLists(
            formulaNames: "git\nripgrep\n\n", caskNames: "ghostty\n")
        #expect(packages.map(\.id) == ["formula:git", "formula:ripgrep", "cask:ghostty"])
    }
}
