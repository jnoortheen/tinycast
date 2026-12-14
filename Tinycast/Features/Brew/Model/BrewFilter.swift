import Foundation

enum BrewSearchFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case formulae
    case casks

    var id: Self { self }

    var title: String {
        switch self {
        case .all: return String(localized: "All")
        case .formulae: return String(localized: "Formulae")
        case .casks: return String(localized: "Casks")
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "shippingbox"
        case .formulae: return "terminal"
        case .casks: return "macwindow"
        }
    }

    var emptyMessage: String {
        switch self {
        case .all: return String(localized: "No matching packages")
        case .formulae: return String(localized: "No matching formulae")
        case .casks: return String(localized: "No matching casks")
        }
    }

    func matches(_ package: BrewPackage) -> Bool {
        switch self {
        case .all: true
        case .formulae: package.kind == .formula
        case .casks: package.kind == .cask
        }
    }
}

enum BrewInstalledFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case formulae
    case casks
    case outdated

    var id: Self { self }

    var title: String {
        switch self {
        case .all: return String(localized: "All")
        case .formulae: return String(localized: "Formulae")
        case .casks: return String(localized: "Casks")
        case .outdated: return String(localized: "Outdated")
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "shippingbox"
        case .formulae: return "terminal"
        case .casks: return "macwindow"
        case .outdated: return "arrow.down.circle"
        }
    }

    var emptyMessage: String {
        switch self {
        case .all: return String(localized: "No matching installed packages")
        case .formulae: return String(localized: "No matching formulae")
        case .casks: return String(localized: "No matching casks")
        case .outdated: return String(localized: "No outdated packages")
        }
    }

    func matches(_ package: BrewPackage) -> Bool {
        switch self {
        case .all: true
        case .formulae: package.kind == .formula
        case .casks: package.kind == .cask
        case .outdated: package.outdated
        }
    }
}
