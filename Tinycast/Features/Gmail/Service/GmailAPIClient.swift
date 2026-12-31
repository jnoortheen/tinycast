import CryptoKit
import Foundation
import Security

protocol GmailAPI: Sendable {
    func exchangeCode(
        credentials: GmailOAuth.ClientCredentials,
        code: String,
        verifier: String,
        redirectURI: String
    ) async throws -> GmailOAuth.Token

    func refreshToken(
        credentials: GmailOAuth.ClientCredentials,
        refreshToken: String
    ) async throws -> GmailOAuth.Token

    func fetchProfile(accessToken: String) async throws -> GmailAPIParser.Profile

    func fetchInboxUnreadCount(accessToken: String) async throws -> Int

    func fetchInboxMessageIDs(
        accessToken: String,
        maxResults: Int
    ) async throws -> [String]

    func fetchMessage(
        id: String,
        accountID: UUID,
        accountEmail: String,
        accessToken: String,
        format: String
    ) async throws -> GmailMessage

    func setUnread(
        messageID: String,
        unread: Bool,
        accessToken: String
    ) async throws

    func trashMessage(
        messageID: String,
        accessToken: String
    ) async throws

    func fetchChatSpaces(
        accessToken: String,
        pageSize: Int
    ) async throws -> [GmailAPIParser.ChatSpace]

    func fetchSpaceReadTime(
        spaceID: String,
        accessToken: String
    ) async throws -> Date?

    func fetchChatMessages(
        spaceID: String,
        accessToken: String,
        pageSize: Int
    ) async throws -> [GmailAPIParser.ChatMessage]
}

extension GmailAPI {
    func fetchChatSpaces(
        accessToken: String,
        pageSize: Int
    ) async throws -> [GmailAPIParser.ChatSpace] { [] }

    func fetchSpaceReadTime(
        spaceID: String,
        accessToken: String
    ) async throws -> Date? { nil }

    func fetchChatMessages(
        spaceID: String,
        accessToken: String,
        pageSize: Int
    ) async throws -> [GmailAPIParser.ChatMessage] { [] }
}

struct LiveGmailAPI: GmailAPI {
    func exchangeCode(
        credentials: GmailOAuth.ClientCredentials,
        code: String,
        verifier: String,
        redirectURI: String
    ) async throws -> GmailOAuth.Token {
        try await GmailAPIClient.exchangeCode(
            credentials: credentials,
            code: code,
            verifier: verifier,
            redirectURI: redirectURI)
    }

    func refreshToken(
        credentials: GmailOAuth.ClientCredentials,
        refreshToken: String
    ) async throws -> GmailOAuth.Token {
        try await GmailAPIClient.refreshToken(
            credentials: credentials,
            refreshToken: refreshToken)
    }

    func fetchProfile(accessToken: String) async throws -> GmailAPIParser.Profile {
        try await GmailAPIClient.fetchProfileInfo(accessToken: accessToken)
    }

    func fetchInboxUnreadCount(accessToken: String) async throws -> Int {
        try await GmailAPIClient.fetchInboxUnreadCount(accessToken: accessToken)
    }

    func fetchInboxMessageIDs(
        accessToken: String,
        maxResults: Int
    ) async throws -> [String] {
        try await GmailAPIClient.fetchInboxMessageIDs(
            accessToken: accessToken,
            maxResults: maxResults)
    }

    func fetchMessage(
        id: String,
        accountID: UUID,
        accountEmail: String,
        accessToken: String,
        format: String
    ) async throws -> GmailMessage {
        try await GmailAPIClient.fetchMessage(
            id: id,
            accountID: accountID,
            accountEmail: accountEmail,
            accessToken: accessToken,
            format: format)
    }

    func setUnread(
        messageID: String,
        unread: Bool,
        accessToken: String
    ) async throws {
        try await GmailAPIClient.setUnread(
            messageID: messageID,
            unread: unread,
            accessToken: accessToken)
    }

    func trashMessage(
        messageID: String,
        accessToken: String
    ) async throws {
        try await GmailAPIClient.trashMessage(
            messageID: messageID,
            accessToken: accessToken)
    }

    func fetchChatSpaces(
        accessToken: String,
        pageSize: Int
    ) async throws -> [GmailAPIParser.ChatSpace] {
        try await GmailAPIClient.fetchChatSpaces(
            accessToken: accessToken,
            pageSize: pageSize)
    }

    func fetchSpaceReadTime(
        spaceID: String,
        accessToken: String
    ) async throws -> Date? {
        try await GmailAPIClient.fetchSpaceReadTime(
            spaceID: spaceID,
            accessToken: accessToken)
    }

    func fetchChatMessages(
        spaceID: String,
        accessToken: String,
        pageSize: Int
    ) async throws -> [GmailAPIParser.ChatMessage] {
        try await GmailAPIClient.fetchChatMessages(
            spaceID: spaceID,
            accessToken: accessToken,
            pageSize: pageSize)
    }
}

enum GmailAPIClient {
    enum APIError: LocalizedError, Equatable, Sendable {
        case unauthorized
        case httpStatus(Int)
        case invalidURL
        case network

        var errorDescription: String? {
            switch self {
            case .unauthorized:
                return String(localized: "Gmail session expired. Sign in again.")
            case .httpStatus(let code):
                return String(localized: "Gmail request failed (HTTP \(code)).")
            case .invalidURL, .network:
                return String(localized: "Could not reach Gmail.")
            }
        }
    }

    private static let baseURL = "https://gmail.googleapis.com/gmail/v1/users/me"
    private static let chatBaseURL = "https://chat.googleapis.com/v1"

    /// Private ephemeral session so Gmail responses never touch the shared URL cache.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    static func pkce() throws -> (verifier: String, challenge: String) {
        let verifier = GmailOAuth.base64URL(try randomBytes(32))
        let challenge = GmailOAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        return (verifier, challenge)
    }

    static func randomBytes(_ count: Int = 32) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!)
        }
        guard status == errSecSuccess else { throw GmailOAuth.Failure.network }
        return data
    }

    static func exchangeCode(
        credentials: GmailOAuth.ClientCredentials,
        code: String,
        verifier: String,
        redirectURI: String = GmailOAuth.redirectURI
    ) async throws -> GmailOAuth.Token {
        guard let url = URL(string: GmailOAuth.tokenEndpoint) else {
            throw GmailOAuth.Failure.network
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = GmailOAuth.tokenExchangeBody(
            credentials: credentials, code: code, verifier: verifier, redirectURI: redirectURI)
        let (data, response) = try await send(request)
        do {
            return try GmailOAuth.parseTokenResponse(data)
        } catch {
            if response.statusCode >= 500 { throw GmailOAuth.Failure.network }
            throw error
        }
    }

    static func refreshToken(
        credentials: GmailOAuth.ClientCredentials,
        refreshToken: String
    ) async throws -> GmailOAuth.Token {
        guard let url = URL(string: GmailOAuth.tokenEndpoint) else {
            throw GmailOAuth.Failure.network
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = GmailOAuth.refreshTokenBody(
            credentials: credentials, refreshToken: refreshToken)
        let (data, response) = try await send(request)
        do {
            return try GmailOAuth.parseTokenResponse(data, previousRefreshToken: refreshToken)
        } catch {
            if response.statusCode >= 500 { throw GmailOAuth.Failure.network }
            throw error
        }
    }

    static func fetchProfileInfo(accessToken: String) async throws -> GmailAPIParser.Profile {
        let data = try await authorizedRequest(path: "/profile", accessToken: accessToken)
        return try GmailAPIParser.parseProfileInfo(data)
    }

    static func fetchProfile(accessToken: String) async throws -> String {
        try await fetchProfileInfo(accessToken: accessToken).emailAddress
    }

    static func fetchInboxUnreadCount(accessToken: String) async throws -> Int {
        let data = try await authorizedRequest(path: "/labels/INBOX", accessToken: accessToken)
        return try GmailAPIParser.parseUnreadCount(data)
    }

    static func fetchInboxMessageIDs(
        accessToken: String,
        maxResults: Int = GmailConfiguration.maxMessagesPerAccount
    ) async throws -> [String] {
        let query = [
            URLQueryItem(name: "labelIds", value: "INBOX"),
            URLQueryItem(name: "maxResults", value: String(maxResults))
        ]
        let data = try await authorizedRequest(
            path: "/messages", queryItems: query, accessToken: accessToken)
        return try GmailAPIParser.parseMessageIDs(data)
    }

    static func fetchMessage(
        id: String,
        accountID: UUID,
        accountEmail: String,
        accessToken: String,
        format: String = "full"
    ) async throws -> GmailMessage {
        let query = [URLQueryItem(name: "format", value: format)]
        let data = try await authorizedRequest(
            path: "/messages/\(id)", queryItems: query, accessToken: accessToken)
        return try GmailAPIParser.parseMessage(
            data, accountID: accountID, accountEmail: accountEmail, includeBody: format == "full")
    }

    static func setUnread(
        messageID: String,
        unread: Bool,
        accessToken: String
    ) async throws {
        struct ModifyBody: Encodable {
            let addLabelIds: [String]
            let removeLabelIds: [String]
        }
        let body = ModifyBody(
            addLabelIds: unread ? ["UNREAD"] : [],
            removeLabelIds: unread ? [] : ["UNREAD"])
        let encoded = try JSONEncoder().encode(body)
        _ = try await authorizedRequest(
            path: "/messages/\(messageID)/modify",
            method: "POST",
            body: encoded,
            accessToken: accessToken)
    }

    static func trashMessage(
        messageID: String,
        accessToken: String
    ) async throws {
        _ = try await authorizedRequest(
            path: "/messages/\(messageID)/trash",
            method: "POST",
            accessToken: accessToken)
    }

    static func fetchChatSpaces(
        accessToken: String,
        pageSize: Int = 50
    ) async throws -> [GmailAPIParser.ChatSpace] {
        let query = [URLQueryItem(name: "pageSize", value: String(pageSize))]
        let data = try await authorizedRequest(
            base: chatBaseURL,
            path: "/spaces",
            queryItems: query,
            accessToken: accessToken)
        return try GmailAPIParser.parseChatSpaces(data)
    }

    static func fetchSpaceReadTime(
        spaceID: String,
        accessToken: String
    ) async throws -> Date? {
        let data = try await authorizedRequest(
            base: chatBaseURL,
            path: "/users/me/spaces/\(spaceID)/spaceReadState",
            accessToken: accessToken)
        return try GmailAPIParser.parseSpaceReadTime(data)
    }

    static func fetchChatMessages(
        spaceID: String,
        accessToken: String,
        pageSize: Int = 10
    ) async throws -> [GmailAPIParser.ChatMessage] {
        let query = [
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "orderBy", value: "createTime DESC")
        ]
        let data = try await authorizedRequest(
            base: chatBaseURL,
            path: "/spaces/\(spaceID)/messages",
            queryItems: query,
            accessToken: accessToken)
        return try GmailAPIParser.parseChatMessages(data)
    }

    private static func authorizedRequest(
        base: String = baseURL,
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String = "GET",
        body: Data? = nil,
        accessToken: String
    ) async throws -> Data {
        guard var components = URLComponents(string: base + path) else {
            throw APIError.invalidURL
        }
        if !queryItems.isEmpty { components.queryItems = queryItems }
        guard let url = components.url else { throw APIError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await send(request)
        if response.statusCode == 401 { throw APIError.unauthorized }
        guard (200...299).contains(response.statusCode) else {
            throw APIError.httpStatus(response.statusCode)
        }
        return data
    }

    private static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw APIError.network
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.network }
        return (data, http)
    }
}
