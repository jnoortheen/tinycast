# Gmail

Multi-account Gmail integration (`Gmail` and `Refresh Gmail`) with a menu bar unread counter and a
palette screen for searching, reading, toggling read status, and moving emails to Trash. Optionally
checks unread Google Chat spaces on Google Workspace accounts (`gmailCheckChats`) and surfaces them
alongside emails in the same palette screen and menu bar unread count.

## Invariants

- **`Model/` stays Foundation-only.** `GmailAccount`, `GmailMessage`, `GmailOAuth`, `GmailAPIParser`,
  `GmailFilter`, and `GmailMenuBarFormat` take `Date` and raw payloads as parameters and import only
  `Foundation`.
- **OAuth credentials and tokens live in Keychain, never `UserDefaults` or `settings.json`.**
  `GmailSecretStore` stores the user's Google Desktop OAuth client credentials and per-account tokens
  under `KeychainSecretStore.gmailSecrets`. `GmailAccountStore` persists only non-secret account
  metadata (`id`, `email`, `displayName`, `addedAt`, `isEnabled`).
- **Private ephemeral network session.** `GmailAPIClient` uses a dedicated `.ephemeral`,
  `urlCache = nil`, `httpCookieStorage = nil` `URLSession`, never `URLSession.shared`.
- **Menu bar visibility mirrors configuration, connected accounts, and unread mail.** `GmailCoordinator` creates
  `GmailMenuBarController` (`NSStatusItem`) when `settings.gmailEnabled && settings.gmailShowInMenuBar && !accounts.accounts.isEmpty && totalUnreadCount > 0`
  and removes it immediately when disabled, hidden, unread count drops to zero, or when the last account is removed.
- **Disabling Gmail stops polling and clears live state.** Turning off `gmailEnabled` hides its
  commands from `AppIndex`, cancels background polling and refresh tasks, removes the menu bar item,
  and resets `GmailSession`.
