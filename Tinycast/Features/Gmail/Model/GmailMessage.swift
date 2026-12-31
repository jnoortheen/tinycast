import Foundation

struct GmailMessage: Codable, Equatable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case email
        case chat
    }

    /// Composite key across accounts so identical message IDs cannot collide.
    var id: String { "\(accountID.uuidString):\(messageID)" }

    let kind: Kind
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
    let customWebURL: URL?

    init(
        kind: Kind = .email,
        messageID: String,
        accountID: UUID,
        accountEmail: String,
        threadID: String,
        subject: String,
        senderName: String,
        senderEmail: String,
        snippet: String,
        date: Date,
        isUnread: Bool,
        labelIDs: [String],
        bodyText: String? = nil,
        customWebURL: URL? = nil
    ) {
        self.kind = kind
        self.messageID = messageID
        self.accountID = accountID
        self.accountEmail = accountEmail
        self.threadID = threadID
        self.subject = subject
        self.senderName = senderName
        self.senderEmail = senderEmail
        self.snippet = snippet
        self.date = date
        self.isUnread = isUnread
        self.labelIDs = labelIDs
        self.bodyText = bodyText
        self.customWebURL = customWebURL
    }

    var isChat: Bool { kind == .chat }

    var senderDisplay: String {
        let trimmed = senderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if !senderEmail.isEmpty { return senderEmail }
        return displaySubject
    }

    var displaySubject: String {
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return isChat ? String(localized: "Google Chat") : String(localized: "(No subject)")
    }

    var webURL: URL? {
        if let customWebURL { return customWebURL }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "mail.google.com"
        components.path = "/mail/"
        components.queryItems = [URLQueryItem(name: "authuser", value: accountEmail)]
        components.fragment = "inbox/\(messageID)"
        return components.url
    }
}
