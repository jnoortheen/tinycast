import Foundation

enum BrewSearch {
    /// Name and alias hits always outrank description-only matches.
    private static let nameBand = 1_000_000

    static func filter(
        _ rawQuery: String, in packages: [BrewPackage], limit: Int = 200
    ) -> [BrewPackage] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(
                packages
                    .sorted { lhs, rhs in
                        if lhs.outdated != rhs.outdated { return lhs.outdated }
                        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                    }
                    .prefix(limit))
        }

        let query = FuzzyMatch.Query(trimmed)
        var scored: [(package: BrewPackage, score: Int)] = []
        scored.reserveCapacity(min(packages.count, limit))

        for package in packages {
            guard let score = bestScore(query, for: package) else { continue }
            scored.append((package, score))
        }

        return Array(
            scored.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.package.isInstalled != rhs.package.isInstalled {
                    return lhs.package.isInstalled
                }
                return lhs.package.name.localizedCaseInsensitiveCompare(rhs.package.name)
                    == .orderedAscending
            }.prefix(limit).map(\.package))
    }

    private static func bestScore(_ query: FuzzyMatch.Query, for package: BrewPackage) -> Int? {
        var best = FuzzyMatch.score(query, candidate: package.name)
        if let display = package.displayName,
            let score = FuzzyMatch.score(query, candidate: display)
        {
            best = max(best ?? .min, score)
        }
        if package.fullName != package.name,
            let score = FuzzyMatch.score(query, candidate: package.fullName)
        {
            best = max(best ?? .min, score)
        }
        for alias in package.aliases {
            if let score = FuzzyMatch.score(query, candidate: alias) {
                best = max(best ?? .min, score - 10)
            }
        }
        if let best { return nameBand + best }

        if let desc = package.desc,
            let match = FuzzyMatch.match(query, candidate: desc),
            match.tier != .subsequence
        {
            return match.score
        }
        return nil
    }
}
