import Foundation

struct GmailMessage: Codable, Equatable, Identifiable, Hashable, Sendable {
    /// Composite key across accounts so identical message IDs cannot collide.
    var id: String { "\(accountID.uuidString):\(messageID)" }

    let messageID: String
    let accountID: UUID
    let accountEmail: String
    let threadID: String
    let subject: String
    let senderName: String
    let senderEmail: String
    let snippet: String
    let date: Date
    var isUnread: Bool
    var labelIDs: [String]
    var bodyText: String?

    var senderDisplay: String {
        let trimmed = senderName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? senderEmail : trimmed
    }

    var displaySubject: String {
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "(No subject)") : trimmed
    }

    var webURL: URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "mail.google.com"
        components.path = "/mail/"
        components.queryItems = [URLQueryItem(name: "authuser", value: accountEmail)]
        components.fragment = "inbox/\(messageID)"
        return components.url
    }
}
