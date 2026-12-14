import Foundation

struct CleanKeyboardState: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case unlocked
        case locked(endDate: Date, totalDuration: TimeInterval)
    }

    private(set) var status: Status = .unlocked

    var isLocked: Bool {
        if case .locked = status { return true }
        return false
    }

    var totalDuration: TimeInterval {
        if case .locked(_, let duration) = status { return duration }
        return 0
    }

    func remaining(at now: Date) -> TimeInterval {
        guard case .locked(let endDate, _) = status else { return 0 }
        return max(0, endDate.timeIntervalSince(now))
    }

    func remainingFraction(at now: Date) -> Double {
        guard case .locked(_, let total) = status, total > 0 else { return 0 }
        return min(max(remaining(at: now) / total, 0), 1)
    }

    func nextTickDelay(now: Date) -> TimeInterval? {
        guard case .locked(let endDate, _) = status else { return nil }
        let rem = endDate.timeIntervalSince(now)
        guard rem > 0 else { return 0 }
        let fractional = rem.truncatingRemainder(dividingBy: 1)
        return fractional > 0.02 ? fractional : min(rem, 1)
    }

    mutating func lock(for duration: TimeInterval, now: Date) {
        let clamped = CleanKeyboardDuration.clamped(duration)
        status = .locked(endDate: now.addingTimeInterval(clamped), totalDuration: clamped)
    }

    @discardableResult
    mutating func extend(by extra: TimeInterval, now: Date) -> Bool {
        guard case .locked(let endDate, let totalDuration) = status, extra > 0 else { return false }
        let currentRemaining = max(0, endDate.timeIntervalSince(now))
        let newRemaining = min(currentRemaining + extra, CleanKeyboardDuration.maxDuration)
        let added = max(0, newRemaining - currentRemaining)
        status = .locked(
            endDate: now.addingTimeInterval(newRemaining),
            totalDuration: totalDuration + added)
        return true
    }

    mutating func unlock() {
        status = .unlocked
    }

    @discardableResult
    mutating func refresh(now: Date) -> Bool {
        guard case .locked(let endDate, _) = status, now >= endDate else { return false }
        status = .unlocked
        return true
    }
}
