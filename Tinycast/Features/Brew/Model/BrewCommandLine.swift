import Foundation

enum BrewActionKind: Equatable, Sendable {
    case install(name: String, kind: BrewPackageKind)
    case upgrade(name: String, kind: BrewPackageKind)
    case upgradeAll
    case reinstall(name: String, kind: BrewPackageKind)
    case uninstall(name: String, kind: BrewPackageKind)
    case pin(name: String)
    case unpin(name: String)
    case update
    case cleanup

    var title: String {
        switch self {
        case .install(let name, _): return String(localized: "Install \(name)")
        case .upgrade(let name, _): return String(localized: "Upgrade \(name)")
        case .upgradeAll: return String(localized: "Upgrade All Packages")
        case .reinstall(let name, _): return String(localized: "Reinstall \(name)")
        case .uninstall(let name, _): return String(localized: "Uninstall \(name)")
        case .pin(let name): return String(localized: "Pin \(name)")
        case .unpin(let name): return String(localized: "Unpin \(name)")
        case .update: return String(localized: "Update Homebrew")
        case .cleanup: return String(localized: "Clean Up Homebrew")
        }
    }

    var symbol: String {
        switch self {
        case .install: return "arrow.down.circle.fill"
        case .upgrade, .upgradeAll: return "arrow.up.circle.fill"
        case .reinstall: return "arrow.clockwise.circle.fill"
        case .uninstall: return "trash.fill"
        case .pin: return "pin.fill"
        case .unpin: return "pin.slash.fill"
        case .update: return "arrow.trianglehead.2.counterclockwise.rotate.90"
        case .cleanup: return "paintbrush.fill"
        }
    }
}

enum BrewCommandLine {
    /// Rejects flags, whitespace, and shell metacharacters so arguments stay safe tokens.
    static func isValidPackageToken(_ token: String) -> Bool {
        guard !token.isEmpty, !token.hasPrefix("-") else { return false }
        return token.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2B, 0x2D, 0x2E, 0x2F, 0x40, 0x5F:
                true
            default:
                false
            }
        }
    }

    static func arguments(for action: BrewActionKind) -> [String] {
        switch action {
        case .install(let name, let kind):
            kind == .cask ? ["install", "--cask", name] : ["install", "--formula", name]
        case .upgrade(let name, let kind):
            kind == .cask ? ["upgrade", "--cask", name] : ["upgrade", "--formula", name]
        case .upgradeAll:
            ["upgrade"]
        case .reinstall(let name, let kind):
            kind == .cask ? ["reinstall", "--cask", name] : ["reinstall", "--formula", name]
        case .uninstall(let name, let kind):
            kind == .cask ? ["uninstall", "--cask", name] : ["uninstall", "--formula", name]
        case .pin(let name):
            ["pin", name]
        case .unpin(let name):
            ["unpin", name]
        case .update:
            ["update"]
        case .cleanup:
            ["cleanup"]
        }
    }

    static func displayCommand(for action: BrewActionKind) -> String {
        (["brew"] + arguments(for: action)).joined(separator: " ")
    }

    static func installCommand(for package: BrewPackage) -> String {
        displayCommand(for: .install(name: package.fullName, kind: package.kind))
    }
}
