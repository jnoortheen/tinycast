import AppKit
import OSLog

@MainActor
protocol GmailMenuBarControlling {
    func remove()
}

@MainActor
@Observable
final class GmailCoordinator {
    let session: GmailSession
    let accounts: GmailAccountStore
    let settings: AppSettings
    private let appIndex: AppIndex
    private let paletteCoordinator: PaletteCoordinator
    private unowned let core: AppCore
    @ObservationIgnored private let secrets: GmailSecretStore
    @ObservationIgnored private let api: any GmailAPI
    @ObservationIgnored private let wakeDelay: Duration
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let makeMenuBar:
        @MainActor (GmailCoordinator) -> (any GmailMenuBarControlling)?
    @ObservationIgnored private let showMessage: @MainActor (String, DialogTone) -> Void
    @ObservationIgnored private let openURL: @MainActor (URL) -> Bool
    @ObservationIgnored private let logger = Logger(subsystem: "com.abueammar.tinycast", category: "Gmail")

    @ObservationIgnored private var menuBarController: (any GmailMenuBarControlling)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var wakeRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTaskID = UUID()
    @ObservationIgnored private var accountRefreshTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var accountRefreshTaskIDs: [UUID: UUID] = [:]
    @ObservationIgnored private var mutationTasks: [UUID: [UUID: Task<Void, Never>]] = [:]
    @ObservationIgnored private var tokenRefreshes: [UUID: Task<String, Error>] = [:]
    @ObservationIgnored private var lastHistoryIDs: [UUID: String] = [:]
    @ObservationIgnored private var listener: GmailOAuthListener?
    @ObservationIgnored private var wakeToken: NotificationToken?

    init(
        session: GmailSession,
        accounts: GmailAccountStore,
        settings: AppSettings,
        appIndex: AppIndex,
        paletteCoordinator: PaletteCoordinator,
        core: AppCore,
        secrets: GmailSecretStore = GmailSecretStore(),
        api: any GmailAPI = LiveGmailAPI(),
        wakeDelay: Duration = .seconds(3),
        clock: @escaping @MainActor () -> Date = { Date() },
        makeMenuBar: @escaping @MainActor (GmailCoordinator) -> (any GmailMenuBarControlling)? = {
            GmailMenuBarController(coordinator: $0)
        },
        showMessage: (@MainActor (String, DialogTone) -> Void)? = nil,
        openURL: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.session = session
        self.accounts = accounts
        self.settings = settings
        self.appIndex = appIndex
        self.paletteCoordinator = paletteCoordinator
        self.core = core
        self.secrets = secrets
        self.api = api
        self.wakeDelay = wakeDelay
        self.clock = clock
        self.makeMenuBar = makeMenuBar
        self.showMessage = showMessage ?? { [weak core] message, tone in
            core?.showMessage(message, tone: tone)
        }
        self.openURL = openURL
    }

    var totalUnreadCount: Int {
        session.totalUnreadCount(for: accounts.accounts)
    }

    var accountSummaries: [GmailAccountSummary] {
        session.accountSummaries(for: accounts.accounts)
    }

    var oauthClientID: String {
        session.oauthClientID
    }

    var hasOAuthClientSecret: Bool {
        session.hasOAuthClientSecret
    }

    func start() {
        syncAuthStateFromKeychain()
        applyEnabled()
        let token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.wakeRefreshTask?.cancel()
                self.wakeRefreshTask = Task { [weak self] in
                    guard let self else { return }
                    if self.wakeDelay > .zero {
                        do {
                            try await Task.sleep(for: self.wakeDelay)
                        } catch {
                            return
                        }
                    }
                    guard !Task.isCancelled, self.settings.gmailEnabled, !self.accounts.accounts.isEmpty else {
                        return
                    }
                    self.wakeRefreshTask = nil
                    self.triggerRefresh()
                }
            }
        }
        wakeToken = NotificationToken(token, center: NSWorkspace.shared.notificationCenter)
    }

    func stop() {
        wakeToken = nil
        wakeRefreshTask?.cancel()
        wakeRefreshTask = nil
        pollTask?.cancel()
        pollTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        for task in accountRefreshTasks.values { task.cancel() }
        accountRefreshTasks.removeAll()
        accountRefreshTaskIDs.removeAll()
        for tasks in mutationTasks.values {
            for task in tasks.values { task.cancel() }
        }
        mutationTasks.removeAll()
        for task in tokenRefreshes.values { task.cancel() }
        tokenRefreshes.removeAll()
        listener?.cancel()
        listener = nil
        removeMenuBar()
    }

    func applyEnabled() {
        let commands = Set(SettingsTab.gmail.ownedCommands)
        appIndex.setCommandsVisible(commands, settings.gmailEnabled)
        syncMenuBar()
        syncPolling()
        if settings.gmailEnabled {
            if !accounts.accounts.isEmpty {
                triggerRefresh()
            }
        } else {
            wakeRefreshTask?.cancel()
            wakeRefreshTask = nil
            refreshTask?.cancel()
            refreshTask = nil
            for task in accountRefreshTasks.values { task.cancel() }
            accountRefreshTasks.removeAll()
            accountRefreshTaskIDs.removeAll()
            for tasks in mutationTasks.values {
                for task in tasks.values { task.cancel() }
            }
            mutationTasks.removeAll()
            lastHistoryIDs.removeAll()
            session.reset()
        }
    }

    func applyMenuBarSetting() {
        syncMenuBar()
    }

    func applyCheckChatsSetting() {
        if settings.gmailCheckChats {
            if settings.gmailEnabled, !accounts.accounts.isEmpty {
                triggerRefresh()
            }
        } else {
            session.clearChatMessages()
            syncMenuBar()
        }
    }

    func applyPollInterval() {
        syncPolling()
    }

    func show(accountFilter: GmailAccountFilter? = nil, selecting messageID: String? = nil) {
        guard settings.gmailEnabled else { return }
        if let accountFilter {
            session.accountFilter = accountFilter
        }
        paletteCoordinator.showPalette(mode: .gmail)
        if let messageID {
            let filtered = GmailFilter.filter(
                session.messages,
                query: core.palette.query,
                readFilter: session.readFilter,
                accountFilter: session.accountFilter)
            if let index = filtered.firstIndex(where: { $0.id == messageID }) {
                core.palette.selection = index
            }
        }
        if !accounts.accounts.isEmpty, shouldRefreshOnOpen() {
            triggerRefresh()
        }
    }

    func openSettings() {
        paletteCoordinator.hidePalette(restoreFocus: false)
        core.settingsCoordinator.show(SettingsRequest(tab: .gmail))
    }

    func saveOAuthClient(clientID: String, clientSecret: String) throws {
        let existing = try secrets.readClientCredentials()
        let finalSecret = clientSecret.isEmpty ? existing.clientSecret : clientSecret
        let updated = GmailOAuth.ClientCredentials(
            clientID: clientID,
            clientSecret: clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "" : finalSecret)
        try secrets.saveClientCredentials(updated)
        applyCredentialSummary(updated)
    }

    func clearOAuthClient() throws {
        let empty = GmailOAuth.ClientCredentials(clientID: "", clientSecret: "")
        try secrets.saveClientCredentials(empty)
        applyCredentialSummary(empty)
    }

    @discardableResult
    func addAccount(loginHint: String? = nil) async throws -> GmailAccount {
        let credentials = try secrets.readClientCredentials()
        guard credentials.isConfigured else { throw GmailOAuth.Failure.clientNotConfigured }
        guard !session.isSigningIn else { throw GmailOAuth.Failure.signInInProgress }

        session.isSigningIn = true
        let callback = GmailOAuthListener()
        listener = callback
        defer {
            callback.cancel()
            listener = nil
            session.isSigningIn = false
        }

        let pkce = try GmailAPIClient.pkce()
        let state = GmailOAuth.base64URL(try GmailAPIClient.randomBytes())
        let port = try await callback.start(state: state)
        let redirectURI = GmailOAuth.redirectURI(port: port)
        let authURL = try GmailOAuth.authorizeURL(
            clientID: credentials.trimmedClientID,
            redirectURI: redirectURI,
            challenge: pkce.challenge,
            state: state,
            loginHint: loginHint,
            includeChats: settings.gmailCheckChats)
        guard openURL(authURL) else { throw GmailOAuth.Failure.network }

        let code = try await callback.code()
        let token = try await api.exchangeCode(
            credentials: credentials, code: code, verifier: pkce.verifier, redirectURI: redirectURI)
        let profile = try await api.fetchProfile(accessToken: token.accessToken)
        let account = accounts.upsert(email: profile.emailAddress, now: clock())
        try secrets.saveToken(token, for: account.id)
        session.authStatuses[account.id] = .signedIn
        session.lastErrors.removeValue(forKey: account.id)
        syncMenuBar()
        syncPolling()
        await refreshAccount(account.id)
        return account
    }

    func reauthenticateAccount(_ accountID: UUID) async throws {
        guard let account = accounts.account(id: accountID) else { return }
        session.authStatuses[accountID] = .signingIn
        do {
            let signedIn = try await addAccount(loginHint: account.email)
            if signedIn.id != accountID {
                syncAuthStateFromKeychain()
            }
        } catch {
            if error is CancellationError {
                syncAuthStateFromKeychain()
            } else {
                session.authStatuses[accountID] = .failed(error.localizedDescription)
            }
            throw error
        }
    }

    func cancelSignIn() {
        listener?.cancel()
    }

    func setAccountEnabled(_ enabled: Bool, for accountID: UUID) {
        accountRefreshTasks.removeValue(forKey: accountID)?.cancel()
        accountRefreshTaskIDs.removeValue(forKey: accountID)
        accounts.setEnabled(enabled, for: accountID)
        if enabled {
            let taskID = UUID()
            accountRefreshTaskIDs[accountID] = taskID
            accountRefreshTasks[accountID] = Task { [weak self] in
                guard let self else { return }
                await self.refreshAccount(accountID)
                if self.accountRefreshTaskIDs[accountID] == taskID {
                    self.accountRefreshTaskIDs.removeValue(forKey: accountID)
                    self.accountRefreshTasks.removeValue(forKey: accountID)
                }
            }
        } else {
            session.messages.removeAll { $0.accountID == accountID }
            session.unreadCounts.removeValue(forKey: accountID)
            session.unreadChatCounts.removeValue(forKey: accountID)
            session.lastErrors.removeValue(forKey: accountID)
            session.lastSyncedAt.removeValue(forKey: accountID)
            lastHistoryIDs.removeValue(forKey: accountID)
            if case .account(accountID) = session.accountFilter {
                session.accountFilter = .all
            }
            syncMenuBar()
        }
    }

    func removeAccount(_ accountID: UUID) throws {
        tokenRefreshes.removeValue(forKey: accountID)?.cancel()
        accountRefreshTasks.removeValue(forKey: accountID)?.cancel()
        accountRefreshTaskIDs.removeValue(forKey: accountID)
        if let tasks = mutationTasks.removeValue(forKey: accountID) {
            for task in tasks.values { task.cancel() }
        }
        lastHistoryIDs.removeValue(forKey: accountID)
        try secrets.removeToken(for: accountID)
        accounts.remove(id: accountID)
        session.removeAccountState(accountID)
        syncMenuBar()
        syncPolling()
    }

    func triggerRefresh() {
        guard settings.gmailEnabled else { return }
        refreshTask?.cancel()
        _ = startRefreshTask()
    }

    func refreshAll() async {
        if let existing = refreshTask {
            await existing.value
            return
        }
        await startRefreshTask().value
    }

    private func startRefreshTask() -> Task<Void, Never> {
        let id = UUID()
        refreshTaskID = id
        let task = Task<Void, Never> { [weak self] in
            await self?.runRefreshAll(id: id)
        }
        refreshTask = task
        return task
    }

    private func runRefreshAll(id: UUID) async {
        defer {
            if refreshTaskID == id {
                session.isRefreshing = false
                refreshTask = nil
            }
        }
        guard !Task.isCancelled, settings.gmailEnabled else { return }
        let enabledAccounts = accounts.accounts.filter(\.isEnabled)
        guard !enabledAccounts.isEmpty else { return }
        session.isRefreshing = true

        await withTaskGroup(of: Void.self) { group in
            for account in enabledAccounts {
                group.addTask { [weak self] in
                    guard !Task.isCancelled else { return }
                    await self?.refreshAccount(account.id)
                }
            }
        }
    }

    func refreshAccount(_ accountID: UUID) async {
        guard settings.gmailEnabled, let account = accounts.account(id: accountID), account.isEnabled else {
            return
        }
        let api = self.api
        do {
            let profile = try await withAuthorizedToken(for: accountID) { token in
                try await api.fetchProfile(accessToken: token)
            }
            try Task.checkCancellation()

            let emailHistoryMatched =
                profile.historyId != nil
                && profile.historyId == lastHistoryIDs[accountID]
                && session.messages.contains(where: { $0.accountID == accountID && !$0.isChat })

            if !emailHistoryMatched {
                let existingByID = Dictionary(
                    uniqueKeysWithValues: session.messages
                        .filter { $0.accountID == accountID && !$0.isChat }
                        .map { ($0.messageID, $0) })

                let (unreadCount, fetched) = try await withAuthorizedToken(for: accountID) { token in
                    async let unreadTask = api.fetchInboxUnreadCount(accessToken: token)
                    async let idsTask = api.fetchInboxMessageIDs(
                        accessToken: token, maxResults: GmailConfiguration.maxMessagesPerAccount)
                    let (unreadCount, ids) = try await (unreadTask, idsTask)
                    try Task.checkCancellation()
                    let fetched = try await Self.fetchMessages(
                        api: api,
                        ids: ids,
                        account: account,
                        accessToken: token,
                        cached: existingByID)
                    return (unreadCount, fetched)
                }
                try Task.checkCancellation()

                guard accounts.account(id: accountID)?.isEnabled == true else { return }
                session.unreadCounts[accountID] = unreadCount
                session.replaceMessages(fetched, kind: .email, for: accountID)
                lastHistoryIDs[accountID] = profile.historyId
            }

            if settings.gmailCheckChats {
                let (chatUnread, chatMessages) = await refreshChats(for: account)
                try Task.checkCancellation()
                guard accounts.account(id: accountID)?.isEnabled == true else { return }
                session.unreadChatCounts[accountID] = chatUnread
                session.replaceMessages(chatMessages, kind: .chat, for: accountID)
            } else {
                session.unreadChatCounts.removeValue(forKey: accountID)
                session.replaceMessages([], kind: .chat, for: accountID)
            }

            guard accounts.account(id: accountID)?.isEnabled == true else { return }
            session.authStatuses[accountID] = .signedIn
            session.lastSyncedAt[accountID] = clock()
            session.lastErrors.removeValue(forKey: accountID)
            syncMenuBar()
        } catch is CancellationError {
            return
        } catch GmailOAuth.Failure.reauthRequired, GmailAPIClient.APIError.unauthorized {
            guard accounts.account(id: accountID) != nil else { return }
            session.authStatuses[accountID] = .reauthRequired
            session.lastErrors[accountID] = GmailOAuth.Failure.reauthRequired.localizedDescription
        } catch {
            logger.error("Gmail refresh failed for \(account.email, privacy: .private): \(error.localizedDescription)")
            guard accounts.account(id: accountID) != nil else { return }
            session.lastErrors[accountID] = error.localizedDescription
        }
    }

    func toggleRead(_ message: GmailMessage) {
        setUnread(!message.isUnread, for: message)
    }

    func setUnread(_ unread: Bool, for message: GmailMessage) {
        guard !message.isChat, message.isUnread != unread else { return }
        var updated = message
        updated.isUnread = unread
        if unread {
            if !updated.labelIDs.contains("UNREAD") { updated.labelIDs.append("UNREAD") }
        } else {
            updated.labelIDs.removeAll { $0 == "UNREAD" }
        }
        let delta = unread ? 1 : -1
        lastHistoryIDs.removeValue(forKey: message.accountID)
        session.updateMessage(updated)
        session.unreadCounts[message.accountID] = max(0, (session.unreadCounts[message.accountID] ?? 0) + delta)
        syncMenuBar()

        let taskID = UUID()
        let api = self.api
        mutationTasks[message.accountID, default: [:]][taskID] = Task { [weak self] in
            guard let self else { return }
            defer { self.removeMutationTask(taskID, for: message.accountID) }
            do {
                try await self.withAuthorizedToken(for: message.accountID) { token in
                    try await api.setUnread(
                        messageID: message.messageID, unread: unread, accessToken: token)
                }
                guard !Task.isCancelled else { return }
                self.showMessage(
                    unread
                        ? String(localized: "Marked as unread")
                        : String(localized: "Marked as read"),
                    .success)
            } catch is CancellationError {
                return
            } catch {
                if Self.isAuthError(error), self.accounts.account(id: message.accountID) != nil {
                    self.session.authStatuses[message.accountID] = .reauthRequired
                    self.session.lastErrors[message.accountID] = GmailOAuth.Failure.reauthRequired.localizedDescription
                }
                if self.accounts.account(id: message.accountID)?.isEnabled == true {
                    self.session.updateMessage(message)
                    self.session.unreadCounts[message.accountID] = max(
                        0, (self.session.unreadCounts[message.accountID] ?? 0) - delta)
                    self.syncMenuBar()
                }
                self.showMessage(String(localized: "Couldn't update email"), .danger)
            }
        }
    }

    func deleteMessage(_ message: GmailMessage) {
        guard !message.isChat else { return }
        lastHistoryIDs.removeValue(forKey: message.accountID)
        session.removeMessage(id: message.id)
        if message.isUnread {
            session.unreadCounts[message.accountID] = max(0, (session.unreadCounts[message.accountID] ?? 0) - 1)
            syncMenuBar()
        }

        let taskID = UUID()
        let api = self.api
        mutationTasks[message.accountID, default: [:]][taskID] = Task { [weak self] in
            guard let self else { return }
            defer { self.removeMutationTask(taskID, for: message.accountID) }
            do {
                try await self.withAuthorizedToken(for: message.accountID) { token in
                    try await api.trashMessage(messageID: message.messageID, accessToken: token)
                }
                guard !Task.isCancelled else { return }
                self.showMessage(String(localized: "Moved to Trash"), .success)
            } catch is CancellationError {
                return
            } catch {
                if Self.isAuthError(error), self.accounts.account(id: message.accountID) != nil {
                    self.session.authStatuses[message.accountID] = .reauthRequired
                    self.session.lastErrors[message.accountID] = GmailOAuth.Failure.reauthRequired.localizedDescription
                }
                self.showMessage(String(localized: "Couldn't delete email"), .danger)
                if self.accounts.account(id: message.accountID)?.isEnabled == true {
                    await self.refreshAccount(message.accountID)
                }
            }
        }
    }

    func openInBrowser(_ message: GmailMessage) {
        guard let url = message.webURL else { return }
        _ = openURL(url)
        paletteCoordinator.hidePalette(restoreFocus: false)
    }

    func copySender(_ message: GmailMessage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(message.senderEmail, forType: .string)
        showMessage(String(localized: "Copied sender address"), .success)
    }

    func copySubject(_ message: GmailMessage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(message.displaySubject, forType: .string)
        showMessage(String(localized: "Copied subject"), .success)
    }

    func syncAuthStateFromKeychain() {
        try? secrets.preload(accountIDs: accounts.accounts.map(\.id))
        if let credentials = try? secrets.readClientCredentials() {
            applyCredentialSummary(credentials)
        }
        let now = clock()
        for account in accounts.accounts {
            do {
                if let token = try secrets.readToken(for: account.id) {
                    let needsSignIn = token.needsRefresh(now: now) && token.refreshToken == nil
                    session.authStatuses[account.id] = needsSignIn ? .reauthRequired : .signedIn
                } else {
                    session.authStatuses[account.id] = .reauthRequired
                }
            } catch {
                logger.error("Failed to read Gmail token for \(account.email, privacy: .private): \(error.localizedDescription)")
            }
        }
    }

    private func applyCredentialSummary(_ credentials: GmailOAuth.ClientCredentials) {
        session.hasOAuthClient = credentials.isConfigured
        session.oauthClientID = credentials.trimmedClientID
        session.hasOAuthClientSecret = !credentials.trimmedClientSecret.isEmpty
    }

    private func removeMutationTask(_ taskID: UUID, for accountID: UUID) {
        mutationTasks[accountID]?[taskID] = nil
        if mutationTasks[accountID]?.isEmpty == true {
            mutationTasks.removeValue(forKey: accountID)
        }
    }

    private static func isAuthError(_ error: Error) -> Bool {
        if case GmailOAuth.Failure.reauthRequired = error { return true }
        if case GmailAPIClient.APIError.unauthorized = error { return true }
        return false
    }

    private func withAuthorizedToken<T: Sendable>(
        for accountID: UUID,
        _ operation: @Sendable (String) async throws -> T
    ) async throws -> T {
        let token = try await validAccessToken(for: accountID, forceRefresh: false)
        do {
            return try await operation(token)
        } catch GmailAPIClient.APIError.unauthorized {
            let refreshed = try await validAccessToken(for: accountID, forceRefresh: true)
            return try await operation(refreshed)
        }
    }

    private func validAccessToken(for accountID: UUID, forceRefresh: Bool = false) async throws -> String {
        guard let token = try secrets.readToken(for: accountID) else {
            throw GmailOAuth.Failure.reauthRequired
        }
        if !forceRefresh && !token.needsRefresh(now: clock()) {
            return token.accessToken
        }
        if let existing = tokenRefreshes[accountID] {
            return try await existing.value
        }
        guard let refreshToken = token.refreshToken, !refreshToken.isEmpty else {
            throw GmailOAuth.Failure.reauthRequired
        }
        let credentials = try secrets.readClientCredentials()
        guard credentials.isConfigured else {
            throw GmailOAuth.Failure.clientNotConfigured
        }
        let api = self.api
        let secrets = self.secrets
        let task = Task<String, Error> {
            let refreshed = try await api.refreshToken(
                credentials: credentials, refreshToken: refreshToken)
            try secrets.saveToken(refreshed, for: accountID)
            return refreshed.accessToken
        }
        tokenRefreshes[accountID] = task
        defer { tokenRefreshes.removeValue(forKey: accountID) }
        return try await task.value
    }

    nonisolated private static func fetchMessages(
        api: any GmailAPI,
        ids: [String],
        account: GmailAccount,
        accessToken: String,
        cached: [String: GmailMessage]
    ) async throws -> [GmailMessage] {
        guard !ids.isEmpty else { return [] }
        let maxConcurrent = 5
        return try await withThrowingTaskGroup(of: (Int, GmailMessage?).self) { group in
            var results: [GmailMessage?] = Array(repeating: nil, count: ids.count)
            var nextIndex = 0

            func enqueue(_ index: Int) {
                let id = ids[index]
                let cachedBody = cached[id]?.bodyText
                let format = cachedBody != nil ? "metadata" : "full"
                group.addTask {
                    do {
                        var message = try await api.fetchMessage(
                            id: id,
                            accountID: account.id,
                            accountEmail: account.email,
                            accessToken: accessToken,
                            format: format)
                        if message.bodyText == nil {
                            message.bodyText = cachedBody
                        }
                        return (index, message)
                    } catch GmailAPIClient.APIError.httpStatus(404) {
                        return (index, nil)
                    }
                }
            }

            while nextIndex < min(maxConcurrent, ids.count) {
                enqueue(nextIndex)
                nextIndex += 1
            }

            while let (index, message) = try await group.next() {
                results[index] = message
                if nextIndex < ids.count {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }
            return results.compactMap { $0 }
        }
    }

    private func refreshChats(for account: GmailAccount) async -> (Int, [GmailMessage]) {
        let api = self.api
        do {
            return try await withAuthorizedToken(for: account.id) { token in
                let spaces = try await api.fetchChatSpaces(accessToken: token, pageSize: 50)
                let recent = spaces
                    .sorted { ($0.lastActiveTime ?? .distantPast) > ($1.lastActiveTime ?? .distantPast) }
                    .prefix(25)
                return try await Self.fetchUnreadChats(
                    api: api,
                    spaces: Array(recent),
                    account: account,
                    accessToken: token)
            }
        } catch is CancellationError {
            return (0, [])
        } catch {
            logger.debug(
                "Google Chat refresh skipped for \(account.email, privacy: .private): \(error.localizedDescription)")
            return (0, [])
        }
    }

    nonisolated private static func fetchUnreadChats(
        api: any GmailAPI,
        spaces: [GmailAPIParser.ChatSpace],
        account: GmailAccount,
        accessToken: String
    ) async throws -> (Int, [GmailMessage]) {
        guard !spaces.isEmpty else { return (0, []) }
        let maxConcurrent = 5
        return try await withThrowingTaskGroup(of: (GmailMessage, Int)?.self) { group in
            var results: [(GmailMessage, Int)] = []
            var nextIndex = 0

            func enqueue(_ index: Int) {
                let space = spaces[index]
                group.addTask {
                    do {
                        let lastRead = try await api.fetchSpaceReadTime(
                            spaceID: space.spaceID, accessToken: accessToken)
                        if let lastRead, let active = space.lastActiveTime, active <= lastRead {
                            return nil
                        }
                        if lastRead != nil, space.lastActiveTime == nil {
                            return nil
                        }
                        let messages = try await api.fetchChatMessages(
                            spaceID: space.spaceID, accessToken: accessToken, pageSize: 10)
                        return GmailAPIParser.makeUnreadChatMessage(
                            space: space,
                            messages: messages,
                            lastReadTime: lastRead,
                            accountID: account.id,
                            accountEmail: account.email)
                    } catch GmailAPIClient.APIError.httpStatus(403),
                        GmailAPIClient.APIError.httpStatus(404)
                    {
                        return nil
                    }
                }
            }

            while nextIndex < min(maxConcurrent, spaces.count) {
                enqueue(nextIndex)
                nextIndex += 1
            }

            while let item = try await group.next() {
                if let item { results.append(item) }
                if nextIndex < spaces.count {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }

            let totalUnread = results.reduce(0) { $0 + $1.1 }
            let messages = results.map(\.0)
            return (totalUnread, messages)
        }
    }

    private func shouldRefreshOnOpen() -> Bool {
        let now = clock()
        let latest = session.lastSyncedAt.values.max()
        guard let latest else { return true }
        return now.timeIntervalSince(latest) >= 30
    }

    private func syncMenuBar() {
        let shouldShow =
            settings.gmailEnabled && settings.gmailShowInMenuBar && !accounts.accounts.isEmpty
            && totalUnreadCount > 0
        if shouldShow {
            if menuBarController == nil {
                menuBarController = makeMenuBar(self)
            }
        } else {
            removeMenuBar()
        }
    }

    private func removeMenuBar() {
        menuBarController?.remove()
        menuBarController = nil
    }

    private func syncPolling() {
        pollTask?.cancel()
        pollTask = nil
        guard settings.gmailEnabled, !accounts.accounts.isEmpty else { return }
        let minutes = max(1, settings.gmailPollIntervalMinutes)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(minutes * 60))
                } catch {
                    return
                }
                guard let self, self.settings.gmailEnabled else { return }
                await self.refreshAll()
            }
        }
    }
}
