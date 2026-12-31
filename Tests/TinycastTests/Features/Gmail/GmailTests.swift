import Foundation
import Testing

@testable import Tinycast

@Suite("Gmail")
struct GmailTests {
    @Test func authorizeURLContainsPKCEAndOfflineAccess() throws {
        let url = try GmailOAuth.authorizeURL(
            clientID: "client-123.apps.googleusercontent.com",
            challenge: "challenge-abc",
            state: "state-xyz",
            loginHint: "user@gmail.com")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["client_id"] == "client-123.apps.googleusercontent.com")
        #expect(items["response_type"] == "code")
        #expect(items["scope"] == GmailOAuth.scope)
        #expect(items["code_challenge"] == "challenge-abc")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["state"] == "state-xyz")
        #expect(items["access_type"] == "offline")
        #expect(items["login_hint"] == "user@gmail.com")
    }

    @Test func callbackValidatesStateAndExtractsCode() throws {
        let code = try GmailOAuth.callback(
            "/callback?state=expected&code=auth-code-123", expectedState: "expected")
        #expect(code == "auth-code-123")

        #expect(throws: GmailOAuth.Failure.denied) {
            _ = try GmailOAuth.callback("/callback?error=access_denied", expectedState: "expected")
        }
        #expect(throws: GmailOAuth.Failure.invalidCallback) {
            _ = try GmailOAuth.callback("/callback?state=wrong&code=abc", expectedState: "expected")
        }
        #expect(throws: GmailOAuth.Failure.invalidCallback) {
            _ = try GmailOAuth.callback("/other?state=expected&code=abc", expectedState: "expected")
        }
    }

    @Test func tokenParsingHandlesRefreshAndInvalidGrant() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let okJSON = Data(
            """
            {"access_token":"tok-1","expires_in":3600}
            """.utf8)
        let token = try GmailOAuth.parseTokenResponse(
            okJSON, now: now, previousRefreshToken: "ref-prev")
        #expect(token.accessToken == "tok-1")
        #expect(token.refreshToken == "ref-prev")
        #expect(!token.needsRefresh(now: now))
        #expect(token.needsRefresh(now: now.addingTimeInterval(3550)))

        let invalidGrant = Data(#"{"error":"invalid_grant"}"#.utf8)
        #expect(throws: GmailOAuth.Failure.reauthRequired) {
            _ = try GmailOAuth.parseTokenResponse(invalidGrant, now: now)
        }
    }

    @Test func parseSenderHandlesQuotedAndBareAddresses() {
        let quoted = GmailAPIParser.parseSender(#""Alice Smith" <alice@example.com>"#)
        #expect(quoted.name == "Alice Smith")
        #expect(quoted.email == "alice@example.com")

        let plain = GmailAPIParser.parseSender("Bob Jones <bob@example.com>")
        #expect(plain.name == "Bob Jones")
        #expect(plain.email == "bob@example.com")

        let bare = GmailAPIParser.parseSender("noreply@example.com")
        #expect(bare.name.isEmpty)
        #expect(bare.email == "noreply@example.com")
    }

    @Test func parseMessageExtractsMultipartPlainBodyAndEntities() throws {
        let accountID = UUID()
        let plainBody = GmailOAuth.base64URL(Data("Hello world!\nLine two.".utf8))
        let htmlBody = GmailOAuth.base64URL(Data("<p>Ignored HTML</p>".utf8))
        let json = Data(
            """
            {
              "id": "msg-42",
              "threadId": "thr-42",
              "labelIds": ["INBOX", "UNREAD"],
              "snippet": "Hello &amp; welcome &#39;friend&#39;",
              "internalDate": "1700000000000",
              "payload": {
                "mimeType": "multipart/alternative",
                "headers": [
                  {"name": "Subject", "value": "Quarterly Update"},
                  {"name": "From", "value": "\\"Jane Doe\\" <jane@acme.com>"}
                ],
                "parts": [
                  {"mimeType": "text/plain", "body": {"data": "\(plainBody)"}},
                  {"mimeType": "text/html", "body": {"data": "\(htmlBody)"}}
                ]
              }
            }
            """.utf8)
        let message = try GmailAPIParser.parseMessage(
            json, accountID: accountID, accountEmail: "me@gmail.com")
        #expect(message.messageID == "msg-42")
        #expect(message.subject == "Quarterly Update")
        #expect(message.senderName == "Jane Doe")
        #expect(message.senderEmail == "jane@acme.com")
        #expect(message.snippet == "Hello & welcome 'friend'")
        #expect(message.isUnread)
        #expect(message.bodyText == "Hello world!\nLine two.")
        #expect(
            message.webURL?.absoluteString
                == "https://mail.google.com/mail/?authuser=me@gmail.com#inbox/msg-42")
    }

    @Test func parseMessageFallsBackToStrippedHTML() throws {
        let htmlBody = GmailOAuth.base64URL(
            Data("<html><head><style>p{color:red}</style></head><body><p>First &amp; line</p><br>Second</body></html>".utf8))
        let json = Data(
            """
            {
              "id": "msg-html",
              "labelIds": ["INBOX"],
              "internalDate": "1700000000000",
              "payload": {
                "mimeType": "text/html",
                "headers": [{"name": "Subject", "value": "HTML Only"}],
                "body": {"data": "\(htmlBody)"}
              }
            }
            """.utf8)
        let message = try GmailAPIParser.parseMessage(
            json, accountID: UUID(), accountEmail: "work@company.com")
        #expect(!message.isUnread)
        #expect(message.bodyText == "First & line\n\nSecond")
    }

    @Test func filterByAccountReadStatusAndQuery() {
        let workID = UUID()
        let personalID = UUID()
        let older = GmailMessage(
            messageID: "1", accountID: workID, accountEmail: "work@gmail.com", threadID: "t1",
            subject: "Deploy status", senderName: "CI Bot", senderEmail: "ci@corp.com",
            snippet: "Build green", date: Date(timeIntervalSince1970: 100), isUnread: false,
            labelIDs: ["INBOX"], bodyText: nil)
        let newer = GmailMessage(
            messageID: "2", accountID: personalID, accountEmail: "me@gmail.com", threadID: "t2",
            subject: "Dinner plans", senderName: "Alex", senderEmail: "alex@gmail.com",
            snippet: "Pizza at 7?", date: Date(timeIntervalSince1970: 200), isUnread: true,
            labelIDs: ["INBOX", "UNREAD"], bodyText: nil)

        let all = GmailFilter.filter([older, newer], query: "", readFilter: .all, accountFilter: .all)
        #expect(all.map(\.messageID) == ["2", "1"])

        let unread = GmailFilter.filter(
            [older, newer], query: "", readFilter: .unread, accountFilter: .all)
        #expect(unread.map(\.messageID) == ["2"])

        let workOnly = GmailFilter.filter(
            [older, newer], query: "", readFilter: .all, accountFilter: .account(workID))
        #expect(workOnly.map(\.messageID) == ["1"])

        let searched = GmailFilter.filter(
            [older, newer], query: "alex pizza", readFilter: .all, accountFilter: .all)
        #expect(searched.map(\.messageID) == ["2"])
    }

    @Test(arguments: [(0, ""), (5, "5"), (999, "999"), (1200, "999+")])
    func menuBarBadgeFormatting(_ count: Int, _ expected: String) {
        #expect(GmailMenuBarFormat.badgeText(unreadCount: count) == expected)
    }

    @Test func decodeHTMLEntitiesDoesNotDoubleDecodeAmpersand() {
        #expect(GmailAPIParser.decodeHTMLEntities("&amp;lt;") == "&lt;")
        #expect(GmailAPIParser.decodeHTMLEntities("&amp;#39;") == "&#39;")
        #expect(GmailAPIParser.decodeHTMLEntities("&amp;#x20;") == "&#x20;")
        #expect(GmailAPIParser.decodeHTMLEntities("&amp;amp;") == "&amp;")
        #expect(
            GmailAPIParser.decodeHTMLEntities("&lt;tag&gt; &amp; &#x41; &#66;") == "<tag> & A B")
    }

    @Test func parseMessageDistinguishesEmptyBodyFromUnfetched() throws {
        let json = Data(
            """
            {
              "id": "msg-attachment",
              "threadId": "thr-attachment",
              "labelIds": ["INBOX"],
              "internalDate": "1700000000000",
              "payload": {
                "mimeType": "multipart/mixed",
                "headers": [{"name": "Subject", "value": "Invoice"}],
                "parts": [
                  {"mimeType": "application/pdf", "body": {"data": ""}}
                ]
              }
            }
            """.utf8)
        let fetched = try GmailAPIParser.parseMessage(
            json, accountID: UUID(), accountEmail: "me@gmail.com", includeBody: true)
        #expect(fetched.bodyText == "")

        let unfetched = try GmailAPIParser.parseMessage(
            json, accountID: UUID(), accountEmail: "me@gmail.com", includeBody: false)
        #expect(unfetched.bodyText == nil)
    }

    @Test func parseProfileInfoExtractsEmailAndHistoryID() throws {
        let withHistory = Data(
            """
            {"emailAddress":"me@gmail.com","historyId":"12345"}
            """.utf8)
        let parsedWithHistory = try GmailAPIParser.parseProfileInfo(withHistory)
        #expect(parsedWithHistory.emailAddress == "me@gmail.com")
        #expect(parsedWithHistory.historyId == "12345")

        let withoutHistory = Data(
            """
            {"emailAddress":"me@gmail.com"}
            """.utf8)
        let parsedWithoutHistory = try GmailAPIParser.parseProfileInfo(withoutHistory)
        #expect(parsedWithoutHistory.emailAddress == "me@gmail.com")
        #expect(parsedWithoutHistory.historyId == nil)
    }

    @Test func redirectURIUsesGivenPort() {
        #expect(GmailOAuth.redirectURI(port: 54321) == "http://127.0.0.1:54321/callback")
    }

    @Test func menuBarAccessibilityDescriptionHandlesSingularAndPlural() {
        #expect(
            GmailMenuBarFormat.accessibilityDescription(unreadCount: 0, accountCount: 0)
                == "Gmail — No accounts connected")
        #expect(
            GmailMenuBarFormat.accessibilityDescription(unreadCount: 0, accountCount: 1)
                == "Gmail — No unread emails")
        #expect(
            GmailMenuBarFormat.accessibilityDescription(unreadCount: 1, accountCount: 1)
                == "Gmail — 1 unread email")
        #expect(
            GmailMenuBarFormat.accessibilityDescription(unreadCount: 3, accountCount: 2)
                == "Gmail — 3 unread emails")
    }

    @Test func parseClientCredentialsJSONSupportsInstalledAndFlatFormats() throws {
        let installed = Data(
            """
            {"installed":{"client_id":"  id-1.apps.googleusercontent.com  ","client_secret":"  sec-1  "}}
            """.utf8)
        let parsedInstalled = try GmailOAuth.parseClientCredentialsJSON(installed)
        #expect(parsedInstalled.clientID == "id-1.apps.googleusercontent.com")
        #expect(parsedInstalled.clientSecret == "sec-1")

        let noSecret = Data(
            """
            {"installed":{"client_id":"id-2.apps.googleusercontent.com"}}
            """.utf8)
        let parsedNoSecret = try GmailOAuth.parseClientCredentialsJSON(noSecret)
        #expect(parsedNoSecret.clientID == "id-2.apps.googleusercontent.com")
        #expect(parsedNoSecret.clientSecret == "")

        let flat = Data(
            """
            {"client_id":"id-3.apps.googleusercontent.com","client_secret":"sec-3"}
            """.utf8)
        let parsedFlat = try GmailOAuth.parseClientCredentialsJSON(flat)
        #expect(parsedFlat.clientID == "id-3.apps.googleusercontent.com")
        #expect(parsedFlat.clientSecret == "sec-3")

        let emptyID = Data(#"{"installed":{"client_id":"   "}}"#.utf8)
        #expect(throws: GmailOAuth.Failure.invalidCredentialsFile) {
            _ = try GmailOAuth.parseClientCredentialsJSON(emptyID)
        }

        let malformed = Data("not json".utf8)
        #expect(throws: GmailOAuth.Failure.invalidCredentialsFile) {
            _ = try GmailOAuth.parseClientCredentialsJSON(malformed)
        }
    }
}

@MainActor
@Suite("GmailOAuthListener")
struct GmailOAuthListenerTests {
    @Test func listenerAcceptsValidCallbackAndIgnoresFavicon() async throws {
        let listener = GmailOAuthListener()
        let port = try await listener.start(state: "expected-state")
        #expect(port > 0)

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let faviconURL = try #require(URL(string: "http://127.0.0.1:\(port)/favicon.ico"))
        let (_, faviconResponse) = try await session.data(from: faviconURL)
        #expect((faviconResponse as? HTTPURLResponse)?.statusCode == 400)

        let callbackURL = try #require(
            URL(string: "http://127.0.0.1:\(port)/callback?state=expected-state&code=secret-code"))
        let (_, callbackResponse) = try await session.data(from: callbackURL)
        #expect((callbackResponse as? HTTPURLResponse)?.statusCode == 200)

        #expect(try await listener.code() == "secret-code")
        await listener.close()
    }

    @Test func listenerCancelThrowsCancellation() async throws {
        let listener = GmailOAuthListener()
        _ = try await listener.start(state: "expected-state")
        listener.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await listener.code()
        }
        await listener.close()
    }

    @Test func oauthScopeIncludesChatScopesOnlyWhenRequested() {
        #expect(GmailOAuth.scope(includeChats: false) == GmailOAuth.scope)
        let withChats = GmailOAuth.scope(includeChats: true)
        #expect(withChats.contains(GmailOAuth.scope))
        for chatScope in GmailOAuth.chatScopes {
            #expect(withChats.contains(chatScope))
        }
    }

    @Test func parseGoogleChatSpacesReadStateAndUnreadMessages() throws {
        let spacesData = Data(
            """
            {
              "spaces": [
                {
                  "name": "spaces/AAA123",
                  "displayName": "Engineering",
                  "spaceType": "SPACE",
                  "lastActiveTime": "2026-03-30T14:35:00.000Z",
                  "spaceUri": "https://chat.google.com/room/AAA123"
                }
              ]
            }
            """.utf8)
        let spaces = try GmailAPIParser.parseChatSpaces(spacesData)
        #expect(spaces.count == 1)
        #expect(spaces[0].spaceID == "AAA123")
        #expect(spaces[0].title == "Engineering")

        let readData = Data(#"{"lastReadTime":"2026-03-30T14:00:00Z"}"#.utf8)
        let lastRead = try GmailAPIParser.parseSpaceReadTime(readData)
        #expect(lastRead != nil)

        let messagesData = Data(
            """
            {
              "messages": [
                {
                  "name": "spaces/AAA123/messages/m2",
                  "sender": {"displayName": "Alice"},
                  "createTime": "2026-03-30T14:35:00Z",
                  "text": "Deploy is green"
                },
                {
                  "name": "spaces/AAA123/messages/m1",
                  "sender": {"displayName": "Bob"},
                  "createTime": "2026-03-30T13:50:00Z",
                  "text": "Earlier message"
                }
              ]
            }
            """.utf8)
        let chatMessages = try GmailAPIParser.parseChatMessages(messagesData)
        let accountID = UUID()
        let result = GmailAPIParser.makeUnreadChatMessage(
            space: spaces[0],
            messages: chatMessages,
            lastReadTime: lastRead,
            accountID: accountID,
            accountEmail: "me@workspace.com")
        #expect(result?.unreadCount == 1)
        #expect(result?.message.isChat == true)
        #expect(result?.message.senderDisplay == "Alice")
        #expect(result?.message.displaySubject == "Engineering")
        #expect(result?.message.snippet == "Deploy is green")
        #expect(
            result?.message.webURL?.absoluteString
                == "https://chat.google.com/room/AAA123?authuser=me@workspace.com")
        #expect(
            GmailAPIParser.chatWebURL(spaceURI: nil, accountEmail: "user2@workspace.com")?
                .absoluteString == "https://chat.google.com?authuser=user2@workspace.com")
    }
}
