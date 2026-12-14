import Foundation

enum CleanKeyboardDuration {
    static let presets: [TimeInterval] = [15, 30, 60, 120, 300]
    static let defaultDuration: TimeInterval = 30
    static let extensionStep: TimeInterval = 15
    static let minDuration: TimeInterval = 5
    static let maxDuration: TimeInterval = 3600

    static func clamped(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite else { return defaultDuration }
        return min(max(seconds.rounded(), minDuration), maxDuration)
    }

    static func parse(_ query: String) -> TimeInterval? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if let clock = parseClock(trimmed) { return clamped(clock) }
        if let plain = Double(trimmed), plain > 0 { return clamped(plain) }
        if let compound = parseUnits(trimmed) { return clamped(compound) }
        return nil
    }

    static func label(for seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let minutes = total / 60
        let remainder = total % 60
        if minutes == 0 {
            return secondsText(remainder)
        }
        if remainder == 0 {
            return minutesText(minutes)
        }
        let minutePart = minutesText(minutes)
        let secondPart = secondsText(remainder)
        return String(localized: "\(minutePart) \(secondPart)")
    }

    static func countdown(_ remaining: TimeInterval) -> String {
        let totalSeconds = max(0, Int(ceil(remaining)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    private static func minutesText(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 minute")
            : String(localized: "\(count) minutes")
    }

    private static func secondsText(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 second")
            : String(localized: "\(count) seconds")
    }

    private static func parseClock(_ text: String) -> TimeInterval? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
            let minutes = Int(parts[0]), minutes >= 0,
            let seconds = Int(parts[1]), (0..<60).contains(seconds)
        else { return nil }
        let total = TimeInterval(minutes * 60 + seconds)
        return total > 0 ? total : nil
    }

    private static func parseUnits(_ text: String) -> TimeInterval? {
        let pattern =
            #"^\s*(?:(\d+(?:\.\d+)?)\s*(?:h|hr|hrs|hour|hours))?"#
            + #"\s*(?:(\d+(?:\.\d+)?)\s*(?:m|min|mins|minute|minutes))?"#
            + #"\s*(?:(\d+(?:\.\d+)?)\s*(?:s|sec|secs|second|seconds))?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        let hours = capture(1, in: match, text: text) ?? 0
        let minutes = capture(2, in: match, text: text) ?? 0
        let seconds = capture(3, in: match, text: text) ?? 0
        let total = hours * 3600 + minutes * 60 + seconds
        return total > 0 ? total : nil
    }

    private static func capture(_ index: Int, in match: NSTextCheckingResult, text: String) -> Double? {
        let range = match.range(at: index)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
        return Double(text[swiftRange])
    }
}
