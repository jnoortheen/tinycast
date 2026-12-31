import Foundation
import Observation

@MainActor
@Observable
final class GmailSession {
    var messages: [GmailMessage] = []
    var unreadCounts: [UUID: Int] = [:]
    var unreadChatCounts: [UUID: Int] = [:]
    var authStatuses: [UUID: GmailAccountAuthStatus] = [:]
    var lastSyncedAt: [UUID: Date] = [:]
    var lastErrors: [UUID: String] = [:]
    var isRefreshing = false
    var isSigningIn = false
    var readFilter: GmailReadFilter = .all
    var accountFilter: GmailAccountFilter = .all
    var hasOAuthClient = false
    var oauthClientID = ""
    var hasOAuthClientSecret = false

    func totalUnreadCount(for accounts: [GmailAccount]) -> Int {
        accounts
            .filter(\.isEnabled)
            .reduce(0) { $0 + (unreadCounts[$1.id] ?? 0) + (unreadChatCounts[$1.id] ?? 0) }
    }

    func accountSummaries(for accounts: [GmailAccount]) -> [GmailAccountSummary] {
        accounts.map { account in
            GmailAccountSummary(
                id: account.id,
                email: account.email,
                displayName: account.displayName,
                isEnabled: account.isEnabled,
                unreadCount: (unreadCounts[account.id] ?? 0) + (unreadChatCounts[account.id] ?? 0),
                authStatus: authStatuses[account.id] ?? .signedOut,
                lastSyncedAt: lastSyncedAt[account.id],
                lastError: lastErrors[account.id])
        }
    }

    func replaceMessages(
        _ accountMessages: [GmailMessage],
        kind: GmailMessage.Kind? = nil,
        for accountID: UUID
    ) {
        var remaining = messages.filter { message in
            guard message.accountID == accountID else { return true }
            if let kind { return message.kind != kind }
            return false
        }
        remaining.append(contentsOf: accountMessages)
        remaining.sort { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return lhs.id < rhs.id
        }
        messages = remaining
    }

    func clearChatMessages() {
        messages.removeAll { $0.isChat }
        unreadChatCounts = [:]
    }

    func removeAccountState(_ accountID: UUID) {
        messages.removeAll { $0.accountID == accountID }
        unreadCounts.removeValue(forKey: accountID)
        unreadChatCounts.removeValue(forKey: accountID)
        authStatuses.removeValue(forKey: accountID)
        lastSyncedAt.removeValue(forKey: accountID)
        lastErrors.removeValue(forKey: accountID)
        if case .account(accountID) = accountFilter {
            accountFilter = .all
        }
    }

    func updateMessage(_ updated: GmailMessage) {
        guard let index = messages.firstIndex(where: { $0.id == updated.id }) else { return }
        messages[index] = updated
    }

    func removeMessage(id: String) {
        messages.removeAll { $0.id == id }
    }

    func reset() {
        messages = []
        unreadCounts = [:]
        unreadChatCounts = [:]
        lastSyncedAt = [:]
        lastErrors = [:]
        isRefreshing = false
        readFilter = .all
        accountFilter = .all
    }
}
