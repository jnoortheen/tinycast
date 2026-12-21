import Testing

@testable import Tinycast

struct BrewCommandLineTests {
    @Test(arguments: [
        ("wget", true),
        ("python@3.13", true),
        ("homebrew/cask/firefox", true),
        ("font-jetbrains-mono", true),
        ("", false),
        ("--evil-flag", false),
        ("foo;rm -rf /", false),
        ("foo bar", false),
        ("foo\nbar", false)
    ])
    func validatesPackageTokensSafely(_ token: String, _ expected: Bool) {
        #expect(BrewCommandLine.isValidPackageToken(token) == expected)
    }

    @Test func buildsFormulaAndCaskCommandsExplicitly() {
        #expect(
            BrewCommandLine.arguments(for: .install(name: "wget", kind: .formula)) == [
                "install", "--formula", "wget"
            ])
        #expect(
            BrewCommandLine.arguments(for: .install(name: "firefox", kind: .cask)) == [
                "install", "--cask", "firefox"
            ])
        #expect(BrewCommandLine.arguments(for: .upgradeAll) == ["upgrade"])
        #expect(BrewCommandLine.arguments(for: .update) == ["update"])
        #expect(BrewCommandLine.arguments(for: .cleanup) == ["cleanup"])
    }
}
