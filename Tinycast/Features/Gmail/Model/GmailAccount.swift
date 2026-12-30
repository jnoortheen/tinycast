import Foundation

enum GmailConfiguration {
    static let pollIntervalMinutesRange = 1...60
    static let defaultPollIntervalMinutes = 5
    static let maxMessagesPerAccount = 30
}

struct GmailAccount: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var email: String
    var displayName: String
    var addedAt: Date
    var isEnabled: Bool

    init(
        id: UUID = UUID(),
        email: String,
        displayName: String = "",
        addedAt: Date = Date(),
        isEnabled: Bool = true
    ) {
        self.id = id
        self.email = email
        self.displayName = displayName
        self.addedAt = addedAt
        self.isEnabled = isEnabled
    }

    var label: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? email : trimmed
    }
}

enum GmailAccountAuthStatus: Codable, Equatable, Sendable {
    case signedOut
    case signingIn
    case signedIn
    case reauthRequired
    case failed(String)

    var label: String {
        switch self {
        case .signedOut: return String(localized: "Not signed in")
        case .signingIn: return String(localized: "Waiting for sign-in…")
        case .signedIn: return String(localized: "Connected")
        case .reauthRequired: return String(localized: "Sign-in required")
        case .failed(let message): return message
        }
    }
}

struct GmailAccountSummary: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let email: String
    let displayName: String
    let isEnabled: Bool
    let unreadCount: Int
    let authStatus: GmailAccountAuthStatus
    let lastSyncedAt: Date?
    let lastError: String?

    var label: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? email : trimmed
    }
}
