import Foundation
import Observation

@MainActor
@Observable
final class GmailAccountStore {
    static let defaultsKey = "gmail.accounts"

    private(set) var accounts: [GmailAccount] = []
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reload()
    }

    func reload() {
        let loaded = decodeAccounts()
        if loaded != accounts {
            accounts = loaded
        }
    }

    func account(id: UUID) -> GmailAccount? {
        accounts.first { $0.id == id }
    }

    func account(email: String) -> GmailAccount? {
        accounts.first { $0.email.caseInsensitiveCompare(email) == .orderedSame }
    }

    @discardableResult
    func upsert(email: String, displayName: String? = nil, now: Date = Date()) -> GmailAccount {
        if let index = accounts.firstIndex(where: {
            $0.email.caseInsensitiveCompare(email) == .orderedSame
        }) {
            accounts[index].email = email
            if let displayName { accounts[index].displayName = displayName }
            accounts[index].isEnabled = true
            persist()
            return accounts[index]
        }
        let account = GmailAccount(
            email: email, displayName: displayName ?? "", addedAt: now, isEnabled: true)
        accounts.append(account)
        persist()
        return account
    }

    func setEnabled(_ enabled: Bool, for accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        guard accounts[index].isEnabled != enabled else { return }
        accounts[index].isEnabled = enabled
        persist()
    }

    func remove(id: UUID) {
        let before = accounts.count
        accounts.removeAll { $0.id == id }
        if accounts.count != before {
            persist()
        }
    }

    private func decodeAccounts() -> [GmailAccount] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
            let decoded = try? JSONDecoder().decode([GmailAccount].self, from: data)
        else { return [] }
        return decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
