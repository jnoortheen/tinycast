import Foundation

struct GmailSecretStore: Sendable {
    private static let oauthClientKey = "oauth-client"
    private let keychain: KeychainSecretStore

    init(keychain: KeychainSecretStore = .gmailSecrets) {
        self.keychain = keychain
    }

    func readClientCredentials() throws -> GmailOAuth.ClientCredentials {
        guard let stored = try keychain.secret(for: Self.oauthClientKey),
            let decoded = try? JSONDecoder().decode(
                GmailOAuth.ClientCredentials.self, from: Data(stored.utf8))
        else { return GmailOAuth.ClientCredentials(clientID: "", clientSecret: "") }
        return decoded
    }

    func clientCredentials() -> GmailOAuth.ClientCredentials {
        (try? readClientCredentials()) ?? GmailOAuth.ClientCredentials(clientID: "", clientSecret: "")
    }

    func hasClientCredentials() -> Bool {
        clientCredentials().isConfigured
    }

    func saveClientCredentials(_ credentials: GmailOAuth.ClientCredentials) throws {
        let normalized = GmailOAuth.ClientCredentials(
            clientID: credentials.trimmedClientID,
            clientSecret: credentials.trimmedClientSecret)
        guard normalized.isConfigured else {
            try keychain.removeSecret(for: Self.oauthClientKey)
            return
        }
        let data = try JSONEncoder().encode(normalized)
        guard let encoded = String(bytes: data, encoding: .utf8) else {
            throw KeychainSecretStore.StoreError.invalidEncoding
        }
        try keychain.setSecret(encoded, for: Self.oauthClientKey)
    }

    func readToken(for accountID: UUID) throws -> GmailOAuth.Token? {
        guard let stored = try keychain.secret(for: accountID.uuidString),
            let decoded = try? JSONDecoder().decode(GmailOAuth.Token.self, from: Data(stored.utf8))
        else { return nil }
        return decoded
    }

    func token(for accountID: UUID) -> GmailOAuth.Token? {
        try? readToken(for: accountID)
    }

    func saveToken(_ token: GmailOAuth.Token, for accountID: UUID) throws {
        let data = try JSONEncoder().encode(token)
        guard let encoded = String(bytes: data, encoding: .utf8) else {
            throw KeychainSecretStore.StoreError.invalidEncoding
        }
        try keychain.setSecret(encoded, for: accountID.uuidString)
    }

    func removeToken(for accountID: UUID) throws {
        try keychain.removeSecret(for: accountID.uuidString)
    }
}
