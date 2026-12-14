import Foundation

enum PomodoroPhase: String, CaseIterable, Equatable, Sendable {
    case idle
    case work
    case shortBreak
    case longBreak

    var isActive: Bool { self != .idle }

    var isBreak: Bool { self == .shortBreak || self == .longBreak }

    var title: String {
        switch self {
        case .idle: String(localized: "Ready")
        case .work: String(localized: "Focus")
        case .shortBreak: String(localized: "Short Break")
        case .longBreak: String(localized: "Long Break")
        }
    }

    var symbol: String {
        switch self {
        case .idle, .work: "timer"
        case .shortBreak: "cup.and.saucer.fill"
        case .longBreak: "leaf.fill"
        }
    }
}
