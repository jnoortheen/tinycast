import Foundation

enum GmailMenuBarFormat {
    static func badgeText(unreadCount: Int) -> String {
        guard unreadCount > 0 else { return "" }
        if unreadCount > 999 { return "999+" }
        return String(unreadCount)
    }

    static func symbolName(unreadCount: Int) -> String {
        unreadCount > 0 ? "envelope.badge.fill" : "envelope.fill"
    }

    static func accessibilityDescription(unreadCount: Int, accountCount: Int) -> String {
        if accountCount == 0 {
            return String(localized: "Gmail — No accounts connected")
        }
        if unreadCount == 0 {
            return String(localized: "Gmail — No unread emails")
        }
        if unreadCount == 1 {
            return String(localized: "Gmail — 1 unread email")
        }
        return String(localized: "Gmail — \(unreadCount) unread emails")
    }
}
