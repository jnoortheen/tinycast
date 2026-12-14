import Foundation

@MainActor
@Observable
final class CleanKeyboardSession {
    var state = CleanKeyboardState()
    var now = Date()
    var lastDuration: TimeInterval = CleanKeyboardDuration.defaultDuration

    var remaining: TimeInterval { state.remaining(at: now) }

    var formattedRemaining: String { CleanKeyboardDuration.countdown(remaining) }

    var remainingFraction: Double { state.remainingFraction(at: now) }
}
