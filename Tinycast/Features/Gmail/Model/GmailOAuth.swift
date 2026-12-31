import Foundation

enum GmailOAuth {
    static let authorizeEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    static let tokenEndpoint = "https://oauth2.googleapis.com/token"
    static let scope = "https://www.googleapis.com/auth/gmail.modify"
    static let chatScopes = [
        "https://www.googleapis.com/auth/chat.spaces.readonly",
        "https://www.googleapis.com/auth/chat.messages.readonly",
        "https://www.googleapis.com/auth/chat.users.readstate.readonly"
    ]
    static let redirectURI = "http://127.0.0.1:4963/callback"
    static let callbackPort: UInt16 = 4963
    static let consoleGmailAPIURL = URL(
        string: "https://console.cloud.google.com/apis/library/gmail.googleapis.com")!
    static let consoleChatAPIURL = URL(
        string: "https://console.cloud.google.com/apis/library/chat.googleapis.com")!
    static let consoleConsentURL = URL(
        string: "https://console.cloud.google.com/auth/audience")!
    static let consoleCredentialsURL = URL(
        string: "https://console.cloud.google.com/apis/credentials")!

    static func scope(includeChats: Bool) -> String {
        includeChats ? ([scope] + chatScopes).joined(separator: " ") : scope
    }

    static func redirectURI(port: UInt16) -> String {
        "http://127.0.0.1:\(port)/callback"
    }

    struct ClientCredentials: Codable, Equatable, Sendable {
        var clientID: String
        var clientSecret: String

        var isConfigured: Bool {
            !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        var trimmedClientID: String {
            clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var trimmedClientSecret: String {
            clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    struct Token: Codable, Equatable, Sendable {
        let accessToken: String
        let refreshToken: String?
        let expiresAt: Date?

        func needsRefresh(now: Date = Date()) -> Bool {
            guard let expiresAt else { return false }
            return expiresAt <= now.addingTimeInterval(60)
        }
    }

    enum Failure: LocalizedError, Equatable, Sendable {
        case clientNotConfigured
        case invalidCredentialsFile
        case signInInProgress
        case listenerUnavailable
        case timedOut
        case denied
        case invalidCallback
        case tokenExchange(String)
        case reauthRequired
        case network

        var errorDescription: String? {
            switch self {
            case .clientNotConfigured:
                return String(localized: "Configure a Google OAuth Client ID first.")
            case .invalidCredentialsFile:
                return String(localized: "The selected file is not a valid Google OAuth client JSON.")
            case .signInInProgress:
                return String(localized: "Another Google sign-in is already in progress.")
            case .listenerUnavailable:
                return String(localized: "Could not open the local sign-in callback port.")
            case .timedOut:
                return String(localized: "Google sign-in timed out.")
            case .denied:
                return String(localized: "Google sign-in was cancelled.")
            case .invalidCallback:
                return String(localized: "Received an invalid Google sign-in response.")
            case .tokenExchange(let detail):
                return detail.isEmpty
                    ? String(localized: "Could not complete Google sign-in.")
                    : detail
            case .reauthRequired:
                return String(localized: "Session expired. Sign in again.")
            case .network:
                return String(localized: "Could not reach Google.")
            }
        }
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func authorizeURL(
        clientID: String,
        redirectURI: String = Self.redirectURI,
        challenge: String,
        state: String,
        loginHint: String? = nil,
        includeChats: Bool = false
    ) throws -> URL {
        guard var components = URLComponents(string: authorizeEndpoint) else {
            throw Failure.network
        }
        var items = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope(includeChats: includeChats)),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent select_account")
        ]
        if let loginHint, !loginHint.isEmpty {
            items.append(URLQueryItem(name: "login_hint", value: loginHint))
        }
        components.queryItems = items
        guard let url = components.url else { throw Failure.network }
        return url
    }

    static func callback(_ target: String, expectedState: String) throws -> String {
        guard let components = URLComponents(string: "http://127.0.0.1\(target)"),
            components.path == "/callback"
        else { throw Failure.invalidCallback }
        let items = Dictionary(
            (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        if items["error"] == "access_denied" { throw Failure.denied }
        if items["error"] != nil { throw Failure.invalidCallback }
        guard items["state"] == expectedState,
            let code = items["code"], !code.isEmpty
        else { throw Failure.invalidCallback }
        return code
    }

    static func tokenExchangeBody(
        credentials: ClientCredentials,
        code: String,
        verifier: String,
        redirectURI: String = Self.redirectURI
    ) -> Data {
        var params: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("client_id", credentials.trimmedClientID),
            ("code", code),
            ("code_verifier", verifier),
            ("redirect_uri", redirectURI)
        ]
        if !credentials.trimmedClientSecret.isEmpty {
            params.append(("client_secret", credentials.trimmedClientSecret))
        }
        return formEncoded(params)
    }

    static func refreshTokenBody(
        credentials: ClientCredentials,
        refreshToken: String
    ) -> Data {
        var params: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("client_id", credentials.trimmedClientID),
            ("refresh_token", refreshToken)
        ]
        if !credentials.trimmedClientSecret.isEmpty {
            params.append(("client_secret", credentials.trimmedClientSecret))
        }
        return formEncoded(params)
    }

    static func parseTokenResponse(
        _ data: Data,
        now: Date = Date(),
        previousRefreshToken: String? = nil
    ) throws -> Token {
        struct Response: Decodable {
            let access_token: String?
            let refresh_token: String?
            let expires_in: Double?
            let error: String?
            let error_description: String?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw Failure.tokenExchange("")
        }
        if let error = response.error {
            if error == "invalid_grant" { throw Failure.reauthRequired }
            throw Failure.tokenExchange(response.error_description ?? error)
        }
        guard let accessToken = response.access_token, !accessToken.isEmpty else {
            throw Failure.tokenExchange("")
        }
        let expiresAt = response.expires_in.map { now.addingTimeInterval($0) }
        return Token(
            accessToken: accessToken,
            refreshToken: response.refresh_token ?? previousRefreshToken,
            expiresAt: expiresAt)
    }

    static func parseClientCredentialsJSON(_ data: Data) throws -> ClientCredentials {
        struct Entry: Decodable {
            let client_id: String?
            let client_secret: String?
        }
        struct Wrapper: Decodable {
            let installed: Entry?
            let web: Entry?
            let client_id: String?
            let client_secret: String?
        }
        guard let wrapper = try? JSONDecoder().decode(Wrapper.self, from: data) else {
            throw Failure.invalidCredentialsFile
        }
        let entry = wrapper.installed ?? wrapper.web
        let clientID = (entry?.client_id ?? wrapper.client_id ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clientSecret = (entry?.client_secret ?? wrapper.client_secret ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let credentials = ClientCredentials(clientID: clientID, clientSecret: clientSecret)
        guard credentials.isConfigured else { throw Failure.invalidCredentialsFile }
        return credentials
    }

    private static func formEncoded(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = pairs.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }
}
