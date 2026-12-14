import Foundation

enum BrewInfoDecoder {
    private struct InfoEnvelope: Decodable {
        let formulae: [FormulaPayload]?
        let casks: [CaskPayload]?
    }

    private struct FormulaPayload: Decodable {
        struct Versions: Decodable {
            let stable: String?
            let head: String?
        }

        struct InstalledRecord: Decodable {
            let version: String
            let installedOnRequest: Bool?

            enum CodingKeys: String, CodingKey {
                case version
                case installedOnRequest = "installed_on_request"
            }
        }

        let name: String
        let fullName: String?
        let tap: String?
        let aliases: [String]?
        let desc: String?
        let license: String?
        let homepage: String?
        let versions: Versions?
        let revision: Int?
        let kegOnly: Bool?
        let dependencies: [String]?
        let caveats: String?
        let installed: [InstalledRecord]?
        let pinned: Bool?
        let outdated: Bool?
        let deprecated: Bool?
        let disabled: Bool?

        enum CodingKeys: String, CodingKey {
            case name
            case fullName = "full_name"
            case tap, aliases, desc, license, homepage, versions, revision, dependencies, caveats
            case installed, pinned, outdated, deprecated, disabled
            case kegOnly = "keg_only"
        }

        func makePackage() -> BrewPackage {
            let stable = versions?.stable ?? ""
            let rev = revision ?? 0
            let effectiveVersion =
                if !stable.isEmpty, rev > 0 { "\(stable)_\(rev)" } else if !stable.isEmpty {
                    stable
                } else { versions?.head ?? "" }
            let lastInstalled = installed?.last
            let installedOnRequest = installed?.contains { $0.installedOnRequest == true } ?? false
            return BrewPackage(
                name: name,
                fullName: fullName ?? name,
                kind: .formula,
                tap: tap ?? "homebrew/core",
                desc: normalizedText(desc),
                homepage: homepage.flatMap(URL.init(string:)),
                version: effectiveVersion,
                installedVersion: lastInstalled?.version,
                outdated: outdated ?? false,
                pinned: pinned ?? false,
                installedOnRequest: installedOnRequest,
                kegOnly: kegOnly ?? false,
                deprecated: deprecated ?? false,
                disabled: disabled ?? false,
                license: normalizedText(license),
                dependencies: dependencies ?? [],
                caveats: normalizedText(caveats),
                aliases: aliases ?? [])
        }
    }

    private struct CaskPayload: Decodable {
        let token: String
        let fullToken: String?
        let tap: String?
        let name: [String]?
        let desc: String?
        let homepage: String?
        let version: String?
        let installed: String?
        let pinned: Bool?
        let outdated: Bool?
        let deprecated: Bool?
        let disabled: Bool?
        let caveats: String?
        let artifacts: [CaskArtifact]?

        enum CodingKeys: String, CodingKey {
            case token
            case fullToken = "full_token"
            case tap, name, desc, homepage, version, installed, pinned, outdated, deprecated,
                disabled, caveats, artifacts
        }

        func makePackage() -> BrewPackage {
            let primaryName = name?.first.flatMap(normalizedText)
            let display = primaryName != nil && primaryName != token ? primaryName : nil
            let apps = artifacts?.flatMap(\.apps) ?? []
            return BrewPackage(
                name: token,
                fullName: fullToken ?? token,
                displayName: display,
                kind: .cask,
                tap: tap ?? "homebrew/cask",
                desc: normalizedText(desc),
                homepage: homepage.flatMap(URL.init(string:)),
                version: version ?? "",
                installedVersion: normalizedText(installed),
                outdated: outdated ?? false,
                pinned: pinned ?? false,
                deprecated: deprecated ?? false,
                disabled: disabled ?? false,
                caveats: normalizedText(caveats),
                appArtifacts: apps)
        }
    }

    /// Artifacts mix typed dictionaries and bare strings, so unknown keys are ignored safely.
    private struct CaskArtifact: Decodable {
        let apps: [String]

        private struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: any Decoder) throws {
            guard let container = try? decoder.container(keyedBy: Key.self),
                let appKey = Key(stringValue: "app"),
                container.contains(appKey)
            else {
                apps = []
                return
            }
            var found: [String] = []
            if var list = try? container.nestedUnkeyedContainer(forKey: appKey) {
                while !list.isAtEnd {
                    if let name = try? list.decode(String.self) {
                        found.append(name)
                    } else if var nested = try? list.nestedUnkeyedContainer(),
                        let name = try? nested.decode(String.self)
                    {
                        found.append(name)
                    } else {
                        _ = try? list.decode(SkipValue.self)
                    }
                }
            }
            apps = found
        }
    }

    private struct SkipValue: Decodable {
        init(from decoder: any Decoder) throws {}
    }

    private struct OutdatedEnvelope: Decodable {
        struct Formula: Decodable {
            let name: String
            let installedVersions: [String]
            let currentVersion: String
            let pinned: Bool?

            enum CodingKeys: String, CodingKey {
                case name
                case installedVersions = "installed_versions"
                case currentVersion = "current_version"
                case pinned
            }
        }

        struct Cask: Decodable {
            let name: String
            let installedVersions: [String]
            let currentVersion: String

            enum CodingKeys: String, CodingKey {
                case name
                case installedVersions = "installed_versions"
                case currentVersion = "current_version"
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                name = try container.decode(String.self, forKey: .name)
                currentVersion = try container.decode(String.self, forKey: .currentVersion)
                if let list = try? container.decode([String].self, forKey: .installedVersions) {
                    installedVersions = list
                } else if let single = try? container.decode(String.self, forKey: .installedVersions) {
                    installedVersions = [single]
                } else {
                    installedVersions = []
                }
            }
        }

        let formulae: [Formula]?
        let casks: [Cask]?
    }

    static func decodeInfo(_ data: Data) throws -> [BrewPackage] {
        let envelope = try JSONDecoder().decode(InfoEnvelope.self, from: data)
        let formulae = (envelope.formulae ?? []).map { $0.makePackage() }
        let casks = (envelope.casks ?? []).map { $0.makePackage() }
        return formulae + casks
    }

    static func decodeOutdated(_ data: Data) throws -> [BrewOutdatedEntry] {
        let envelope = try JSONDecoder().decode(OutdatedEnvelope.self, from: data)
        let formulae = (envelope.formulae ?? []).map {
            BrewOutdatedEntry(
                name: $0.name, kind: .formula, installedVersions: $0.installedVersions,
                currentVersion: $0.currentVersion, pinned: $0.pinned ?? false)
        }
        let casks = (envelope.casks ?? []).map {
            BrewOutdatedEntry(
                name: $0.name, kind: .cask, installedVersions: $0.installedVersions,
                currentVersion: $0.currentVersion, pinned: false)
        }
        return formulae + casks
    }

    static func decodeCatalog(formulae: Data?, casks: Data?) throws -> [BrewPackage] {
        let decoder = JSONDecoder()
        var packages: [BrewPackage] = []
        if let formulae {
            packages += try decoder.decode([FormulaPayload].self, from: formulae).map {
                $0.makePackage()
            }
        }
        if let casks {
            packages += try decoder.decode([CaskPayload].self, from: casks).map { $0.makePackage() }
        }
        return packages
    }

    static func decodeNameLists(formulaNames: String?, caskNames: String?) -> [BrewPackage] {
        var packages: [BrewPackage] = []
        if let formulaNames {
            for line in formulaNames.split(whereSeparator: \.isNewline) {
                let name = line.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { continue }
                packages.append(
                    BrewPackage(name: name, kind: .formula, tap: "homebrew/core", version: ""))
            }
        }
        if let caskNames {
            for line in caskNames.split(whereSeparator: \.isNewline) {
                let token = line.trimmingCharacters(in: .whitespaces)
                guard !token.isEmpty else { continue }
                packages.append(
                    BrewPackage(name: token, kind: .cask, tap: "homebrew/cask", version: ""))
            }
        }
        return packages
    }

    private static func normalizedText(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
        else { return nil }
        return trimmed
    }
}
