import Foundation
import os

final class GmailSecretStore: Sendable {
    private static let vaultKey = "vault"
    private static let legacyOAuthClientKey = "oauth-client"

    private struct Vault: Codable, Equatable, Sendable {
        var clientCredentials: GmailOAuth.ClientCredentials
        var tokens: [String: GmailOAuth.Token]

        static let empty = Vault(
            clientCredentials: GmailOAuth.ClientCredentials(clientID: "", clientSecret: ""),
            tokens: [:])
    }

    private let keychain: KeychainSecretStore
    private let cache = OSAllocatedUnfairLock<Vault?>(initialState: nil)

    init(keychain: KeychainSecretStore = .gmailSecrets) {
        self.keychain = keychain
    }

    /// Loads (and migrates once from legacy per-key items) into a single Keychain entry.
    func preload(accountIDs: [UUID]) throws {
        _ = try loadVault(legacyAccountIDs: accountIDs)
    }

    func readClientCredentials() throws -> GmailOAuth.ClientCredentials {
        try loadVault(legacyAccountIDs: []).clientCredentials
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
        var vault = try loadVault(legacyAccountIDs: [])
        vault.clientCredentials = normalized
        try persist(vault)
    }

    func readToken(for accountID: UUID) throws -> GmailOAuth.Token? {
        let vault = try loadVault(legacyAccountIDs: [accountID])
        return vault.tokens[accountID.uuidString]
    }

    func token(for accountID: UUID) -> GmailOAuth.Token? {
        try? readToken(for: accountID)
    }

    func saveToken(_ token: GmailOAuth.Token, for accountID: UUID) throws {
        var vault = try loadVault(legacyAccountIDs: [])
        vault.tokens[accountID.uuidString] = token
        try persist(vault)
    }

    func removeToken(for accountID: UUID) throws {
        var vault = try loadVault(legacyAccountIDs: [])
        vault.tokens.removeValue(forKey: accountID.uuidString)
        try persist(vault)
        try? keychain.removeSecret(for: accountID.uuidString)
    }

    private func loadVault(legacyAccountIDs: [UUID]) throws -> Vault {
        if let cached = cache.withLock({ $0 }) {
            let missingLegacy = legacyAccountIDs.filter { cached.tokens[$0.uuidString] == nil }
            if missingLegacy.isEmpty { return cached }
            if let migrated = try migrateLegacyKeys(into: cached, accountIDs: missingLegacy) {
                return migrated
            }
            return cached
        }

        if let stored = try keychain.secret(for: Self.vaultKey),
            let decoded = try? JSONDecoder().decode(Vault.self, from: Data(stored.utf8))
        {
            cache.withLock { $0 = decoded }
            let missingLegacy = legacyAccountIDs.filter { decoded.tokens[$0.uuidString] == nil }
            if !missingLegacy.isEmpty,
                let migrated = try migrateLegacyKeys(into: decoded, accountIDs: missingLegacy)
            {
                return migrated
            }
            return decoded
        }

        var vault = Vault.empty
        var migratedAny = false
        if let legacyClient = try keychain.secret(for: Self.legacyOAuthClientKey),
            let decoded = try? JSONDecoder().decode(
                GmailOAuth.ClientCredentials.self, from: Data(legacyClient.utf8))
        {
            vault.clientCredentials = decoded
            migratedAny = true
        }
        for accountID in legacyAccountIDs {
            if let legacyToken = try keychain.secret(for: accountID.uuidString),
                let decoded = try? JSONDecoder().decode(
                    GmailOAuth.Token.self, from: Data(legacyToken.utf8))
            {
                vault.tokens[accountID.uuidString] = decoded
                migratedAny = true
            }
        }
        if migratedAny {
            try persist(vault)
            try? keychain.removeSecret(for: Self.legacyOAuthClientKey)
            for accountID in legacyAccountIDs {
                try? keychain.removeSecret(for: accountID.uuidString)
            }
        } else {
            let snapshot = vault
            cache.withLock { $0 = snapshot }
        }
        return vault
    }

    private func migrateLegacyKeys(into existing: Vault, accountIDs: [UUID]) throws -> Vault? {
        var updated = existing
        var changed = false
        for accountID in accountIDs {
            guard try keychain.hasSecret(for: accountID.uuidString),
                let legacyToken = try keychain.secret(for: accountID.uuidString),
                let decoded = try? JSONDecoder().decode(
                    GmailOAuth.Token.self, from: Data(legacyToken.utf8))
            else { continue }
            updated.tokens[accountID.uuidString] = decoded
            changed = true
        }
        guard changed else { return nil }
        try persist(updated)
        for accountID in accountIDs {
            try? keychain.removeSecret(for: accountID.uuidString)
        }
        return updated
    }

    private func persist(_ vault: Vault) throws {
        if !vault.clientCredentials.isConfigured && vault.tokens.isEmpty {
            try keychain.removeSecret(for: Self.vaultKey)
            cache.withLock { $0 = vault }
            return
        }
        let data = try JSONEncoder().encode(vault)
        guard let encoded = String(bytes: data, encoding: .utf8) else {
            throw KeychainSecretStore.StoreError.invalidEncoding
        }
        try keychain.setSecret(encoded, for: Self.vaultKey)
        cache.withLock { $0 = vault }
    }
}
