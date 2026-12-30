import Foundation

enum GmailReadFilter: String, CaseIterable, Codable, Sendable {
    case all
    case unread

    var title: String {
        switch self {
        case .all: return String(localized: "All Mail")
        case .unread: return String(localized: "Unread")
        }
    }
}

enum GmailAccountFilter: Equatable, Hashable, Sendable {
    case all
    case account(UUID)
}

enum GmailFilter {
    static func filter(
        _ messages: [GmailMessage],
        query: String,
        readFilter: GmailReadFilter,
        accountFilter: GmailAccountFilter
    ) -> [GmailMessage] {
        let terms = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        return messages
            .filter { message in
                if case .account(let accountID) = accountFilter, message.accountID != accountID {
                    return false
                }
                if readFilter == .unread && !message.isUnread {
                    return false
                }
                guard !terms.isEmpty else { return true }
                let haystack = [
                    message.subject,
                    message.senderName,
                    message.senderEmail,
                    message.snippet,
                    message.accountEmail
                ].joined(separator: " ").lowercased()
                return terms.allSatisfy { haystack.contains($0) }
            }
            .sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date > rhs.date }
                return lhs.id < rhs.id
            }
    }
}
