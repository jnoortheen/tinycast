import Foundation

enum BrewLocator {
    nonisolated static func locate(customPath: String?) async -> URL? {
        if let trimmed = customPath?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        {
            let expanded = (trimmed as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
        }
        return await ExecutableLocator.locate("brew")
    }

    nonisolated static func environment(
        running brewURL: URL, autoUpdate: Bool, interactive: Bool
    ) -> [String: String] {
        var extra: [String: String] = ["HOMEBREW_NO_ENV_HINTS": "1"]
        if !autoUpdate { extra["HOMEBREW_NO_AUTO_UPDATE"] = "1" }
        var environment = ExecutableLocator.environment(running: brewURL, adding: extra)
        if interactive {
            environment.removeValue(forKey: "NO_COLOR")
            environment["TERM"] = "xterm-256color"
        }
        return environment
    }
}
