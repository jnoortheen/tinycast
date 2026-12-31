import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GmailSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MainAppLink.self) private var mainApp
    @Environment(\.openURL) private var openURL

    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var hasLoadedClient = false
    @State private var isWorking = false
    @State private var oauthErrorMessage: String?
    @State private var errorMessage: String?
    @State private var accountToRemove: GmailAccountSummary?

    private var status: MainAppStatus.Gmail { mainApp.status.gmail }

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle(isOn: $settings.gmailEnabled) {
                    SettingsFeatureToggleLabel(
                        anchor: .gmailGmail,
                        title: "Enable Gmail",
                        subtitle: "Show unread counts in the menu bar and search emails in the palette.")
                }
            }
            .settingsAnchor(.gmailGmail)

            Group {
                menuBarSection(settings: $settings)
                oauthClientSection
                accountsSection
                FeatureCommandsSection(owner: .gmail, anchor: .gmailCommands)
            }
            .settingsEnabled(settings.gmailEnabled)
        }
        .formStyle(.grouped)
        .settingsScrollTarget(.gmail)
        .releasesFocusOnOutsideClick()
        .onAppear { syncClientFieldsIfNeeded() }
        .onChange(of: status.oauthClientID) { _, _ in syncClientFieldsIfNeeded() }
        .confirmationDialog(
            String(localized: "Remove Gmail account?"),
            isPresented: Binding(
                get: { accountToRemove != nil },
                set: { if !$0 { accountToRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let account = accountToRemove {
                Button(String(localized: "Remove"), role: .destructive) {
                    removeAccount(account.id)
                }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            if let account = accountToRemove {
                Text("Tinycast will sign out of \(account.email) and remove its stored tokens.")
            }
        }
    }

    private func menuBarSection(settings: Bindable<AppSettings>) -> some View {
        Section {
            Toggle(isOn: settings.gmailShowInMenuBar) {
                SettingsRowTitle(.gmailSync, "Show unread count in menu bar")
                Text("Displays a menu bar icon with the total unread count across enabled accounts.")
            }
            Toggle(isOn: settings.gmailCheckChats) {
                SettingsRowTitle(.gmailSync, "Include unread Google Chats")
                Text("Also check Google Chat spaces for unread messages on Google Workspace accounts. Re-sign in after enabling.")
            }
            GmailIntervalRow(
                anchor: .gmailSync,
                title: "Check for new emails",
                subtitle: String(localized: "How often Tinycast polls Gmail in the background."),
                range: GmailConfiguration.pollIntervalMinutesRange,
                value: settings.gmailPollIntervalMinutes)
        } header: {
            SettingsSectionHeader(.gmailSync)
        }
    }

    private var oauthClientSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: Theme.Spacing.sm) {
                    Button(String(localized: "Gmail API")) {
                        openURL(GmailOAuth.consoleGmailAPIURL)
                    }
                    Button(String(localized: "Google Chat API")) {
                        openURL(GmailOAuth.consoleChatAPIURL)
                    }
                    Button(String(localized: "Consent Screen")) {
                        openURL(GmailOAuth.consoleConsentURL)
                    }
                    Button(String(localized: "Credentials")) {
                        openURL(GmailOAuth.consoleCredentialsURL)
                    }
                }
                .controlSize(.small)
            } label: {
                SettingsRowTitle(.gmailOAuth, "Google Cloud Setup")
                Text("Enable Gmail API, add yourself as a test user, then create a Desktop App OAuth client.")
            }

            LabeledContent {
                TextField(
                    "",
                    text: $clientID,
                    prompt: Text(verbatim: "xxxx.apps.googleusercontent.com")
                )
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
            } label: {
                SettingsRowTitle(.gmailOAuth, "Google OAuth Client ID")
                Text("Desktop App OAuth 2.0 client from Google Cloud Console with Gmail API enabled.")
            }

            LabeledContent {
                SecureField(
                    status.hasOAuthClientSecret
                        ? String(localized: "Saved in Keychain")
                        : String(localized: "Optional"),
                    text: $clientSecret
                )
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
            } label: {
                SettingsRowTitle(.gmailOAuth, "Client Secret")
                Text("Stored in Keychain. Leave blank to keep the saved secret.")
            }

            if let oauthErrorMessage {
                Text(oauthErrorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                if status.hasOAuthClient {
                    Label(String(localized: "OAuth client configured"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(String(localized: "Import JSON…")) {
                    importOAuthClientJSON()
                }
                .disabled(isWorking || status.isSigningIn)
                if status.hasOAuthClient {
                    Button(String(localized: "Clear")) {
                        clearOAuthClient()
                    }
                    .disabled(isWorking || status.isSigningIn)
                }
                Button(String(localized: "Save Credentials")) {
                    saveOAuthClient()
                }
                .disabled(
                    isWorking || status.isSigningIn
                        || clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            SettingsSectionHeader(.gmailOAuth)
        }
    }

    private var accountsSection: some View {
        Section {
            if status.accounts.isEmpty {
                Text("No Gmail accounts connected yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(status.accounts) { account in
                    accountRow(account)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                if status.isSigningIn {
                    ProgressView()
                        .controlSize(.small)
                    Text("Waiting for Google sign-in in your browser…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(String(localized: "Cancel")) {
                        mainApp.send(.cancelGmailSignIn)
                    }
                } else {
                    Button(String(localized: "Add Gmail Account…")) {
                        addAccount()
                    }
                    .disabled(!status.hasOAuthClient || isWorking)
                    Spacer()
                    if !status.accounts.isEmpty {
                        Button(String(localized: "Refresh Now")) {
                            mainApp.send(.refreshGmail)
                        }
                        .disabled(status.isRefreshing)
                    }
                }
            }
        } header: {
            SettingsSectionHeader(.gmailAccounts)
        }
    }

    private func accountRow(_ account: GmailAccountSummary) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Toggle(
                "",
                isOn: Binding(
                    get: { account.isEnabled },
                    set: { setAccountEnabled(account.id, enabled: $0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.checkbox)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Theme.Spacing.xs) {
                    Text(account.email)
                        .font(.body)
                    if account.isEnabled, account.unreadCount > 0 {
                        Text("\(account.unreadCount) unread")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Text(accountSubtitle(account))
                    .font(.caption)
                    .foregroundStyle(account.lastError == nil ? Color.secondary : Color.red)
            }

            Spacer(minLength: 0)

            if case .reauthRequired = account.authStatus {
                Button(String(localized: "Sign In")) {
                    reauthenticate(account.id)
                }
                .disabled(status.isSigningIn || isWorking)
            }

            Button(role: .destructive) {
                accountToRemove = account
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Remove account"))
            .disabled(isWorking)
        }
    }

    private func accountSubtitle(_ account: GmailAccountSummary) -> String {
        if let error = account.lastError, !error.isEmpty {
            return error
        }
        if !account.isEnabled {
            return String(localized: "Paused")
        }
        if let synced = account.lastSyncedAt {
            return String(
                localized: "\(account.authStatus.label) · Updated \(synced.formatted(date: .omitted, time: .shortened))")
        }
        return account.authStatus.label
    }

    private func syncClientFieldsIfNeeded() {
        guard !hasLoadedClient, !status.oauthClientID.isEmpty else { return }
        clientID = status.oauthClientID
        hasLoadedClient = true
    }

    private func importOAuthClientJSON() {
        oauthErrorMessage = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = String(localized: "Import")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let credentials = try GmailOAuth.parseClientCredentialsJSON(data)
            clientID = credentials.trimmedClientID
            clientSecret = credentials.trimmedClientSecret
            saveOAuthClient()
        } catch {
            oauthErrorMessage = error.localizedDescription
        }
    }

    private func saveOAuthClient() {
        oauthErrorMessage = nil
        isWorking = true
        let id = clientID
        let secret = clientSecret
        Task {
            defer { isWorking = false }
            do {
                try await mainApp.callGmail(.saveOAuthClient(clientID: id, clientSecret: secret))
                clientSecret = ""
                hasLoadedClient = true
            } catch {
                oauthErrorMessage = error.localizedDescription
            }
        }
    }

    private func clearOAuthClient() {
        oauthErrorMessage = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await mainApp.callGmail(.clearOAuthClient)
                clientID = ""
                clientSecret = ""
            } catch {
                oauthErrorMessage = error.localizedDescription
            }
        }
    }

    private func addAccount() {
        errorMessage = nil
        Task {
            do {
                try await mainApp.callGmail(.addAccount)
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func reauthenticate(_ id: UUID) {
        errorMessage = nil
        Task {
            do {
                try await mainApp.callGmail(.reauthenticate(id))
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func setAccountEnabled(_ id: UUID, enabled: Bool) {
        errorMessage = nil
        Task {
            do {
                try await mainApp.callGmail(.setAccountEnabled(id, enabled))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func removeAccount(_ id: UUID) {
        errorMessage = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await mainApp.callGmail(.removeAccount(id))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct GmailIntervalRow: View {
    let anchor: SettingsAnchor
    let title: LocalizedStringResource
    let subtitle: String
    let range: ClosedRange<Int>
    @Binding var value: Int

    var body: some View {
        LabeledContent {
            HStack(spacing: Theme.Spacing.sm) {
                Text("\(value) min")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 52, alignment: .trailing)
                Stepper("", value: $value, in: range)
                    .labelsHidden()
                    .accessibilityLabel(title)
            }
        } label: {
            SettingsRowTitle(anchor, title)
            Text(subtitle)
        }
    }
}
