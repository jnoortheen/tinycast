import Foundation
import os
import Testing

@testable import Tinycast

private final class StubGmailAPI: GmailAPI, Sendable {
    struct State: Sendable {
        var exchangeCodeCalls = 0
        var refreshTokenCalls = 0
        var fetchProfileCalls = 0
        var fetchInboxUnreadCountCalls = 0
        var fetchInboxMessageIDsCalls = 0
        var fetchMessageCalls = 0
        var setUnreadCalls = 0
        var trashMessageCalls = 0

        var exchangeCodeHandler:
            @Sendable (GmailOAuth.ClientCredentials, String, String, String) async throws ->
            GmailOAuth.Token = { _, _, _, _ in throw GmailAPIClient.APIError.network }
        var refreshTokenHandler:
            @Sendable (GmailOAuth.ClientCredentials, String) async throws -> GmailOAuth.Token =
                { _, _ in throw GmailOAuth.Failure.reauthRequired }
        var fetchProfileHandler:
            @Sendable (Int, String) async throws -> GmailAPIParser.Profile = { _, _ in
                GmailAPIParser.Profile(emailAddress: "user@gmail.com")
            }
        var fetchInboxUnreadCountHandler: @Sendable (String) async throws -> Int = { _ in 0 }
        var fetchInboxMessageIDsHandler: @Sendable (String, Int) async throws -> [String] =
            { _, _ in [] }
        var fetchMessageHandler:
            @Sendable (String, UUID, String, String, String) async throws -> GmailMessage =
                { _, _, _, _, _ in throw GmailAPIClient.APIError.httpStatus(404) }
        var setUnreadHandler: @Sendable (String, Bool, String) async throws -> Void = { _, _, _ in }
        var trashMessageHandler: @Sendable (String, String) async throws -> Void = { _, _ in }
        var fetchChatSpacesHandler:
            @Sendable (String, Int) async throws -> [GmailAPIParser.ChatSpace] = { _, _ in [] }
        var fetchSpaceReadTimeHandler: @Sendable (String, String) async throws -> Date? = { _, _ in
            nil
        }
        var fetchChatMessagesHandler:
            @Sendable (String, String, Int) async throws -> [GmailAPIParser.ChatMessage] =
                { _, _, _ in [] }
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func configure(_ update: @Sendable (inout State) -> Void) {
        state.withLock { update(&$0) }
    }

    var exchangeCodeCalls: Int { state.withLock { $0.exchangeCodeCalls } }
    var refreshTokenCalls: Int { state.withLock { $0.refreshTokenCalls } }
    var fetchProfileCalls: Int { state.withLock { $0.fetchProfileCalls } }
    var fetchInboxUnreadCountCalls: Int { state.withLock { $0.fetchInboxUnreadCountCalls } }
    var fetchInboxMessageIDsCalls: Int { state.withLock { $0.fetchInboxMessageIDsCalls } }
    var fetchMessageCalls: Int { state.withLock { $0.fetchMessageCalls } }
    var setUnreadCalls: Int { state.withLock { $0.setUnreadCalls } }
    var trashMessageCalls: Int { state.withLock { $0.trashMessageCalls } }

    func exchangeCode(
        credentials: GmailOAuth.ClientCredentials,
        code: String,
        verifier: String,
        redirectURI: String
    ) async throws -> GmailOAuth.Token {
        let handler = state.withLock { state in
            state.exchangeCodeCalls += 1
            return state.exchangeCodeHandler
        }
        return try await handler(credentials, code, verifier, redirectURI)
    }

    func refreshToken(
        credentials: GmailOAuth.ClientCredentials,
        refreshToken: String
    ) async throws -> GmailOAuth.Token {
        let handler = state.withLock { state in
            state.refreshTokenCalls += 1
            return state.refreshTokenHandler
        }
        return try await handler(credentials, refreshToken)
    }

    func fetchProfile(accessToken: String) async throws -> GmailAPIParser.Profile {
        let (call, handler) = state.withLock { state in
            state.fetchProfileCalls += 1
            return (state.fetchProfileCalls, state.fetchProfileHandler)
        }
        return try await handler(call, accessToken)
    }

    func fetchInboxUnreadCount(accessToken: String) async throws -> Int {
        let handler = state.withLock { state in
            state.fetchInboxUnreadCountCalls += 1
            return state.fetchInboxUnreadCountHandler
        }
        return try await handler(accessToken)
    }

    func fetchInboxMessageIDs(
        accessToken: String,
        maxResults: Int
    ) async throws -> [String] {
        let handler = state.withLock { state in
            state.fetchInboxMessageIDsCalls += 1
            return state.fetchInboxMessageIDsHandler
        }
        return try await handler(accessToken, maxResults)
    }

    func fetchMessage(
        id: String,
        accountID: UUID,
        accountEmail: String,
        accessToken: String,
        format: String
    ) async throws -> GmailMessage {
        let handler = state.withLock { state in
            state.fetchMessageCalls += 1
            return state.fetchMessageHandler
        }
        return try await handler(id, accountID, accountEmail, accessToken, format)
    }

    func setUnread(
        messageID: String,
        unread: Bool,
        accessToken: String
    ) async throws {
        let handler = state.withLock { state in
            state.setUnreadCalls += 1
            return state.setUnreadHandler
        }
        try await handler(messageID, unread, accessToken)
    }

    func trashMessage(
        messageID: String,
        accessToken: String
    ) async throws {
        let handler = state.withLock { state in
            state.trashMessageCalls += 1
            return state.trashMessageHandler
        }
        try await handler(messageID, accessToken)
    }

    func fetchChatSpaces(
        accessToken: String,
        pageSize: Int
    ) async throws -> [GmailAPIParser.ChatSpace] {
        let handler = state.withLock { $0.fetchChatSpacesHandler }
        return try await handler(accessToken, pageSize)
    }

    func fetchSpaceReadTime(
        spaceID: String,
        accessToken: String
    ) async throws -> Date? {
        let handler = state.withLock { $0.fetchSpaceReadTimeHandler }
        return try await handler(spaceID, accessToken)
    }

    func fetchChatMessages(
        spaceID: String,
        accessToken: String,
        pageSize: Int
    ) async throws -> [GmailAPIParser.ChatMessage] {
        let handler = state.withLock { $0.fetchChatMessagesHandler }
        return try await handler(spaceID, accessToken, pageSize)
    }
}

private final class KeychainGuard: Sendable {
    let store: KeychainSecretStore

    init(scope: String) {
        store = KeychainSecretStore(scope: scope)
    }

    deinit {
        try? store.removeAllSecrets()
    }
}

@MainActor
struct GmailCoordinatorTests {
    private final class StubMenuBar: GmailMenuBarControlling {
        var isRemoved = false
        func remove() { isRemoved = true }
    }

    private final class Recorder {
        var menuBars: [StubMenuBar] = []
        var openedURLs: [URL] = []
        var messages: [(String, DialogTone)] = []
    }

    private final class ClockBox {
        var now: Date

        init(_ now: Date) {
            self.now = now
        }
    }

    private let defaults: ScratchDefaults
    private let scratchDir: ScratchDirectory
    private let settings: AppSettings
    private let session: GmailSession
    private let accountStore: GmailAccountStore
    private let appIndex: AppIndex
    private let keychainGuard: KeychainGuard
    private let secrets: GmailSecretStore
    private let api = StubGmailAPI()
    private let recorder = Recorder()

    init() throws {
        defaults = try ScratchDefaults("gmail")
        scratchDir = try ScratchDirectory("gmail")
        settings = AppSettings(defaults: defaults.defaults, domain: defaults.name)
        session = GmailSession()
        accountStore = GmailAccountStore(defaults: defaults.defaults)
        let ranking = LauncherRankingStore(
            fileURL: scratchDir.url.appendingPathComponent("ranking.json"))
        appIndex = AppIndex(ranking: ranking, aliases: AliasStore())
        keychainGuard = KeychainGuard(scope: "gmail-test-\(UUID().uuidString)")
        secrets = GmailSecretStore(keychain: keychainGuard.store)
    }

    private func makeCoordinator(
        palette: PaletteState = PaletteState(),
        windowController: PaletteWindowController? = nil,
        clock: @escaping @MainActor () -> Date = { Date() }
    ) -> GmailCoordinator {
        let controller = windowController ?? PaletteWindowController(core: AppCore.shared)
        let paletteCoordinator = PaletteCoordinator(
            palette: palette, settings: settings, appIndex: appIndex,
            fileSearch: FileSearchSession(searchOperation: { _, _ in [] }),
            menuSearch: MenuSearchSession(), windowSwitch: WindowSwitchSession(),
            windowController: controller)
        return GmailCoordinator(
            session: session,
            accounts: accountStore,
            settings: settings,
            appIndex: appIndex,
            paletteCoordinator: paletteCoordinator,
            core: AppCore.shared,
            secrets: secrets,
            api: api,
            wakeDelay: .zero,
            clock: clock,
            makeMenuBar: { [recorder] _ in
                let bar = StubMenuBar()
                recorder.menuBars.append(bar)
                return bar
            },
            showMessage: { [recorder] text, tone in
                recorder.messages.append((text, tone))
            },
            openURL: { [recorder] url in
                recorder.openedURLs.append(url)
                return true
            })
    }

    private func seedAccount(
        email: String = "user@gmail.com",
        token: GmailOAuth.Token? = GmailOAuth.Token(
            accessToken: "access-token",
            refreshToken: "refresh-token",
            expiresAt: Date().addingTimeInterval(3600))
    ) throws -> GmailAccount {
        try secrets.saveClientCredentials(
            GmailOAuth.ClientCredentials(clientID: "cid-test", clientSecret: "sec-test"))
        let account = accountStore.upsert(email: email)
        if let token {
            try secrets.saveToken(token, for: account.id)
        }
        return account
    }

    private func makeMessage(
        id: String,
        account: GmailAccount,
        subject: String = "Subject",
        date: Date = Date(timeIntervalSince1970: 1_700_000_000),
        isUnread: Bool = true
    ) -> GmailMessage {
        GmailMessage(
            messageID: id,
            accountID: account.id,
            accountEmail: account.email,
            threadID: "thread-\(id)",
            subject: subject,
            senderName: "Sam",
            senderEmail: "sam@example.com",
            snippet: "Hello",
            date: date,
            isUnread: isUnread,
            labelIDs: isUnread ? ["INBOX", "UNREAD"] : ["INBOX"],
            bodyText: "Body \(id)")
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ predicate: @MainActor () -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !predicate() {
            if clock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    @Test func accountStorePersistsAndDeduplicatesByEmail() {
        let first = accountStore.upsert(email: "user@gmail.com")
        let duplicate = accountStore.upsert(email: "USER@gmail.com", displayName: "Primary")
        #expect(first.id == duplicate.id)
        #expect(accountStore.accounts.count == 1)
        #expect(accountStore.accounts[0].displayName == "Primary")

        let reloaded = GmailAccountStore(defaults: defaults.defaults)
        #expect(reloaded.accounts.count == 1)
        #expect(reloaded.accounts[0].id == first.id)

        accountStore.remove(id: first.id)
        #expect(accountStore.accounts.isEmpty)
    }

    @Test func menuBarMirrorsAccountsAndPreferences() {
        let coordinator = makeCoordinator()
        coordinator.applyEnabled()
        #expect(recorder.menuBars.isEmpty)

        let account = accountStore.upsert(email: "work@gmail.com")
        coordinator.applyMenuBarSetting()
        #expect(recorder.menuBars.isEmpty)

        session.unreadCounts[account.id] = 2
        coordinator.applyMenuBarSetting()
        #expect(recorder.menuBars.count == 1)
        #expect(!recorder.menuBars[0].isRemoved)

        settings.gmailShowInMenuBar = false
        coordinator.applyMenuBarSetting()
        #expect(recorder.menuBars[0].isRemoved)

        settings.gmailShowInMenuBar = true
        coordinator.applyMenuBarSetting()
        #expect(recorder.menuBars.count == 2)
        #expect(!recorder.menuBars[1].isRemoved)

        session.unreadCounts[account.id] = 0
        coordinator.applyMenuBarSetting()
        #expect(recorder.menuBars[1].isRemoved)

        session.unreadCounts[account.id] = 1
        coordinator.applyMenuBarSetting()
        #expect(recorder.menuBars.count == 3)

        settings.gmailEnabled = false
        coordinator.applyEnabled()
        #expect(recorder.menuBars[2].isRemoved)
        #expect(!appIndex.isCommandEnabled(.gmail))
        #expect(!appIndex.isCommandEnabled(.refreshGmail))
    }

    @Test func totalUnreadAggregatesEnabledAccountsOnly() {
        let coordinator = makeCoordinator()
        let first = accountStore.upsert(email: "one@gmail.com")
        let second = accountStore.upsert(email: "two@gmail.com")
        session.unreadCounts[first.id] = 4
        session.unreadCounts[second.id] = 7
        #expect(coordinator.totalUnreadCount == 11)

        coordinator.setAccountEnabled(false, for: second.id)
        #expect(coordinator.totalUnreadCount == 4)
    }

    @Test func openInBrowserUsesAuthUserURL() {
        let coordinator = makeCoordinator()
        let message = GmailMessage(
            messageID: "abc", accountID: UUID(), accountEmail: "me@gmail.com", threadID: "t1",
            subject: "Hi", senderName: "Sam", senderEmail: "sam@example.com", snippet: "Hello",
            date: Date(), isUnread: true, labelIDs: ["INBOX", "UNREAD"], bodyText: "Body")
        coordinator.openInBrowser(message)
        #expect(recorder.openedURLs.count == 1)
        #expect(
            recorder.openedURLs[0].absoluteString
                == "https://mail.google.com/mail/?authuser=me@gmail.com#inbox/abc")
    }

    @Test func refreshAccountRetriesAfter401WithValidRefreshToken() async throws {
        let account = try seedAccount(
            email: "retry@gmail.com",
            token: GmailOAuth.Token(
                accessToken: "stale",
                refreshToken: "ref-1",
                expiresAt: Date().addingTimeInterval(3600)))
        let msg = makeMessage(id: "m1", account: account)
        api.configure { state in
            state.fetchProfileHandler = { call, token in
                if call == 1 {
                    guard token == "stale" else { throw GmailAPIClient.APIError.network }
                    throw GmailAPIClient.APIError.unauthorized
                }
                guard token == "fresh" else { throw GmailAPIClient.APIError.unauthorized }
                return GmailAPIParser.Profile(emailAddress: account.email, historyId: "h-1")
            }
            state.refreshTokenHandler = { _, refreshToken in
                guard refreshToken == "ref-1" else { throw GmailOAuth.Failure.reauthRequired }
                return GmailOAuth.Token(
                    accessToken: "fresh",
                    refreshToken: "ref-1",
                    expiresAt: Date().addingTimeInterval(3600))
            }
            state.fetchInboxUnreadCountHandler = { _ in 3 }
            state.fetchInboxMessageIDsHandler = { _, _ in ["m1"] }
            state.fetchMessageHandler = { _, _, _, _, _ in msg }
        }

        let coordinator = makeCoordinator()
        await coordinator.refreshAccount(account.id)

        #expect(api.fetchProfileCalls == 2)
        #expect(api.refreshTokenCalls == 1)
        #expect(session.unreadCounts[account.id] == 3)
        #expect(session.messages == [msg])
        #expect(session.authStatuses[account.id] == .signedIn)
        #expect(session.lastErrors[account.id] == nil)
        #expect(try secrets.readToken(for: account.id)?.accessToken == "fresh")
    }

    @Test func refreshAccountMarksReauthRequiredWhenRefreshReturnsInvalidGrant() async throws {
        let account = try seedAccount(
            email: "expired@gmail.com",
            token: GmailOAuth.Token(
                accessToken: "stale",
                refreshToken: "ref-1",
                expiresAt: Date().addingTimeInterval(3600)))
        api.configure { state in
            state.fetchProfileHandler = { _, _ in throw GmailAPIClient.APIError.unauthorized }
            state.refreshTokenHandler = { _, _ in throw GmailOAuth.Failure.reauthRequired }
        }

        let coordinator = makeCoordinator()
        await coordinator.refreshAccount(account.id)

        #expect(api.refreshTokenCalls == 1)
        #expect(session.authStatuses[account.id] == .reauthRequired)
        #expect(session.lastErrors[account.id] != nil)
    }

    @Test func refreshAccountSkipsFetchWhenHistoryIDUnchanged() async throws {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t2.addingTimeInterval(60)
        let clock = ClockBox(t1)
        let account = try seedAccount(email: "history@gmail.com")
        let msg = makeMessage(id: "m1", account: account, date: t1)
        api.configure { state in
            state.fetchProfileHandler = { call, _ in
                let historyID = call < 3 ? "h-1" : "h-2"
                return GmailAPIParser.Profile(emailAddress: account.email, historyId: historyID)
            }
            state.fetchInboxUnreadCountHandler = { _ in 1 }
            state.fetchInboxMessageIDsHandler = { _, _ in ["m1"] }
            state.fetchMessageHandler = { _, _, _, _, _ in msg }
        }

        let coordinator = makeCoordinator(clock: { clock.now })
        await coordinator.refreshAccount(account.id)
        #expect(session.messages == [msg])
        #expect(session.lastSyncedAt[account.id] == t1)
        #expect(api.fetchInboxUnreadCountCalls == 1)
        #expect(api.fetchInboxMessageIDsCalls == 1)
        #expect(api.fetchMessageCalls == 1)

        clock.now = t2
        await coordinator.refreshAccount(account.id)
        #expect(api.fetchProfileCalls == 2)
        #expect(api.fetchInboxUnreadCountCalls == 1)
        #expect(api.fetchInboxMessageIDsCalls == 1)
        #expect(api.fetchMessageCalls == 1)
        #expect(session.lastSyncedAt[account.id] == t2)

        clock.now = t3
        await coordinator.refreshAccount(account.id)
        #expect(api.fetchProfileCalls == 3)
        #expect(api.fetchInboxUnreadCountCalls == 2)
        #expect(api.fetchInboxMessageIDsCalls == 2)
        #expect(api.fetchMessageCalls == 2)
        #expect(session.lastSyncedAt[account.id] == t3)
    }

    @Test func refreshAccountToleratesPerMessage404() async throws {
        let account = try seedAccount(email: "partial@gmail.com")
        let msg2 = makeMessage(id: "m2", account: account)
        api.configure { state in
            state.fetchProfileHandler = { _, _ in
                GmailAPIParser.Profile(emailAddress: account.email, historyId: "h-1")
            }
            state.fetchInboxUnreadCountHandler = { _ in 1 }
            state.fetchInboxMessageIDsHandler = { _, _ in ["m1", "m2"] }
            state.fetchMessageHandler = { id, _, _, _, _ in
                if id == "m1" { throw GmailAPIClient.APIError.httpStatus(404) }
                return msg2
            }
        }

        let coordinator = makeCoordinator()
        await coordinator.refreshAccount(account.id)

        #expect(session.messages == [msg2])
        #expect(session.unreadCounts[account.id] == 1)
        #expect(session.lastErrors[account.id] == nil)
        #expect(session.authStatuses[account.id] == .signedIn)
    }

    @Test func setUnreadConcurrentFailureRollsBackByInverseDelta() async throws {
        let account = try seedAccount(email: "concurrent@gmail.com")
        let m1 = makeMessage(id: "m1", account: account, isUnread: true)
        let m2 = makeMessage(id: "m2", account: account, isUnread: true)
        session.messages = [m1, m2]
        session.unreadCounts[account.id] = 2

        let (m2Done, m2DoneContinuation) = AsyncStream<Void>.makeStream()
        api.configure { state in
            state.setUnreadHandler = { messageID, _, _ in
                if messageID == "m1" {
                    var iterator = m2Done.makeAsyncIterator()
                    _ = await iterator.next()
                    throw GmailAPIClient.APIError.network
                }
                m2DoneContinuation.finish()
            }
        }

        let coordinator = makeCoordinator()
        coordinator.setUnread(false, for: m1)
        coordinator.setUnread(false, for: m2)

        let settled = await waitUntil { recorder.messages.count == 2 }
        #expect(settled)
        #expect(session.unreadCounts[account.id] == 1)
        #expect(session.messages.first(where: { $0.messageID == "m1" })?.isUnread == true)
        #expect(session.messages.first(where: { $0.messageID == "m2" })?.isUnread == false)
    }

    @Test func setUnreadFailureDoesNotResurrectRemovedAccountState() async throws {
        let account = try seedAccount(email: "removed@gmail.com")
        let m1 = makeMessage(id: "m1", account: account, isUnread: true)
        session.messages = [m1]
        session.unreadCounts[account.id] = 1

        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let (release, releaseContinuation) = AsyncStream<Void>.makeStream()
        api.configure { state in
            state.setUnreadHandler = { _, _, _ in
                startedContinuation.finish()
                var iterator = release.makeAsyncIterator()
                _ = await iterator.next()
                throw GmailAPIClient.APIError.network
            }
        }

        let coordinator = makeCoordinator()
        coordinator.setUnread(false, for: m1)

        var startedIterator = started.makeAsyncIterator()
        _ = await startedIterator.next()

        try coordinator.removeAccount(account.id)
        releaseContinuation.finish()

        let settled = await waitUntil { recorder.messages.count == 1 }
        #expect(settled)
        #expect(session.unreadCounts[account.id] == nil)
        #expect(session.messages.isEmpty)
        #expect(session.authStatuses[account.id] == nil)
        #expect(session.lastErrors[account.id] == nil)
    }

    @Test func setAccountEnabledFalseClearsErrorsSyncedAtAndFilter() {
        let coordinator = makeCoordinator()
        let account = accountStore.upsert(email: "disabled@gmail.com")
        session.messages = [makeMessage(id: "m1", account: account)]
        session.unreadCounts[account.id] = 5
        session.lastErrors[account.id] = "Failed"
        session.lastSyncedAt[account.id] = Date(timeIntervalSince1970: 1_700_000_000)
        session.accountFilter = .account(account.id)

        coordinator.setAccountEnabled(false, for: account.id)

        #expect(accountStore.account(id: account.id)?.isEnabled == false)
        #expect(session.messages.isEmpty)
        #expect(session.unreadCounts[account.id] == nil)
        #expect(session.lastErrors[account.id] == nil)
        #expect(session.lastSyncedAt[account.id] == nil)
        #expect(session.accountFilter == .all)
    }

    @Test func showKeepsPaletteInGmailModeAndAppliesFilterAndSelection() {
        let palette = AppCore.shared.palette
        let originalMode = palette.mode
        let originalQuery = palette.query
        let originalSelection = palette.selection
        let windowController = PaletteWindowController(core: AppCore.shared)
        defer {
            windowController.hide(restoreFocus: false)
            palette.mode = originalMode
            palette.query = originalQuery
            palette.selection = originalSelection
        }

        let now = Date(timeIntervalSince1970: 1_700_000_500)
        let first = accountStore.upsert(email: "one@gmail.com")
        let second = accountStore.upsert(email: "two@gmail.com")
        let newer = makeMessage(id: "m-new", account: first, date: now.addingTimeInterval(-100))
        let older = makeMessage(id: "m-old", account: first, date: now.addingTimeInterval(-200))
        let other = makeMessage(id: "m-other", account: second, date: now.addingTimeInterval(-50))
        session.messages = [other, newer, older]
        session.lastSyncedAt[first.id] = now
        palette.query = ""

        let coordinator = makeCoordinator(
            palette: palette, windowController: windowController, clock: { now })
        coordinator.show()
        #expect(windowController.isVisible)
        #expect(palette.mode == .gmail)

        coordinator.show(accountFilter: .account(first.id), selecting: older.id)
        #expect(windowController.isVisible)
        #expect(palette.mode == .gmail)
        #expect(session.accountFilter == .account(first.id))
        #expect(palette.selection == 1)
    }

    @Test func saveAndClearOAuthClientUpdatesSessionCache() throws {
        let coordinator = makeCoordinator()

        try coordinator.saveOAuthClient(clientID: "cid-1", clientSecret: "sec-1")
        #expect(session.hasOAuthClient)
        #expect(session.oauthClientID == "cid-1")
        #expect(session.hasOAuthClientSecret)

        try coordinator.saveOAuthClient(clientID: "cid-2", clientSecret: "")
        #expect(session.hasOAuthClient)
        #expect(session.oauthClientID == "cid-2")
        #expect(session.hasOAuthClientSecret)
        #expect(try secrets.readClientCredentials().clientSecret == "sec-1")

        try coordinator.clearOAuthClient()
        #expect(!session.hasOAuthClient)
        #expect(session.oauthClientID.isEmpty)
        #expect(!session.hasOAuthClientSecret)
    }

    @Test func refreshIncludesUnreadGoogleChatsWhenEnabledAndClearsWhenDisabled() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_500)
        let coordinator = makeCoordinator(clock: { now })
        let account = try seedAccount(email: "me@workspace.com")
        settings.gmailCheckChats = true

        let space = GmailAPIParser.ChatSpace(
            name: "spaces/ENG",
            displayName: "Engineering",
            spaceType: "SPACE",
            lastActiveTime: now,
            spaceURI: "https://chat.google.com/room/ENG")
        api.configure { state in
            state.fetchInboxUnreadCountHandler = { _ in 0 }
            state.fetchInboxMessageIDsHandler = { _, _ in [] }
            state.fetchChatSpacesHandler = { _, _ in [space] }
            state.fetchSpaceReadTimeHandler = { _, _ in now.addingTimeInterval(-300) }
            state.fetchChatMessagesHandler = { _, _, _ in
                [
                    GmailAPIParser.ChatMessage(
                        name: "spaces/ENG/messages/1",
                        senderName: "Alice",
                        text: "Ship it!",
                        createTime: now)
                ]
            }
        }

        await coordinator.refreshAccount(account.id)
        #expect(coordinator.totalUnreadCount == 1)
        #expect(session.messages.count == 1)
        #expect(session.messages[0].isChat)
        #expect(recorder.menuBars.count == 1)
        #expect(!recorder.menuBars[0].isRemoved)

        settings.gmailCheckChats = false
        coordinator.applyCheckChatsSetting()
        #expect(coordinator.totalUnreadCount == 0)
        #expect(session.messages.isEmpty)
        #expect(recorder.menuBars[0].isRemoved)
    }
}
