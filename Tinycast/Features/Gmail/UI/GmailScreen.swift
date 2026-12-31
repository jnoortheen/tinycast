import SwiftUI

struct GmailScreen: PaletteScreen {
    let session: GmailSession
    let accounts: GmailAccountStore
    let core: AppCore
    let vm: PaletteState

    private var metrics: InterfaceMetrics { core.settings.interfaceSize.metrics }
    let openActions: () -> Void

    var rows: [GmailMessage] {
        GmailFilter.filter(
            session.messages,
            query: vm.query,
            readFilter: session.readFilter,
            accountFilter: session.accountFilter)
    }

    var actsWithoutRows: Bool { true }

    var primaryActionTitle: String {
        guard let message = item(at: vm.selection) else {
            return accounts.accounts.isEmpty
                ? String(localized: "Open Gmail Settings")
                : String(localized: "Refresh")
        }
        return message.isChat
            ? String(localized: "Open in Google Chat")
            : String(localized: "Open in Gmail")
    }

    func hasPrimaryAction(at selection: Int) -> Bool { true }

    func hasActions(at selection: Int) -> Bool {
        item(at: selection) != nil || !accounts.accounts.isEmpty
    }

    private func item(at selection: Int) -> GmailMessage? {
        let rows = rows
        return rows.indices.contains(selection) ? rows[selection] : nil
    }

    func activate(at selection: Int) {
        if let message = item(at: selection) {
            core.gmailCoordinator.openInBrowser(message)
        } else if accounts.accounts.isEmpty {
            core.gmailCoordinator.openSettings()
        } else {
            core.gmailCoordinator.triggerRefresh()
        }
    }

    /// ⌘↵ — toggle read / unread on the selected email.
    func secondary(at selection: Int) -> Bool {
        guard let message = item(at: selection), !message.isChat else { return false }
        core.gmailCoordinator.toggleRead(message)
        return true
    }

    func perform(_ shortcut: PaletteShortcut, at selection: Int) -> Bool {
        switch shortcut {
        case .commandDelete, .delete:
            guard let message = item(at: selection), !message.isChat else { return false }
            core.gmailCoordinator.deleteMessage(message)
            return true
        case .restart:
            core.gmailCoordinator.triggerRefresh()
            return true
        default:
            return false
        }
    }

    func actions(at selection: Int) -> PopoverMenuContent? {
        var items: [PopoverMenuItem] = []
        if let message = item(at: selection) {
            items.append(
                PopoverMenuItem(
                    title: message.isChat
                        ? String(localized: "Open in Google Chat")
                        : String(localized: "Open in Gmail"),
                    systemImage: message.isChat ? "bubble.left.and.bubble.right" : "safari",
                    shortcut: "↵"
                ) {
                    core.gmailCoordinator.openInBrowser(message)
                })
            if !message.isChat {
                items.append(
                    PopoverMenuItem(
                        title: message.isUnread
                            ? String(localized: "Mark as Read")
                            : String(localized: "Mark as Unread"),
                        systemImage: message.isUnread ? "envelope.open" : "envelope.badge",
                        shortcut: "⌘↵"
                    ) {
                        core.gmailCoordinator.toggleRead(message)
                    })
                items.append(
                    PopoverMenuItem(
                        title: String(localized: "Move to Trash"),
                        systemImage: "trash",
                        shortcut: "⌘⌫",
                        isDestructive: true
                    ) {
                        core.gmailCoordinator.deleteMessage(message)
                    })
                items.append(
                    PopoverMenuItem(
                        title: String(localized: "Copy Sender Address"),
                        systemImage: "person.crop.circle",
                        startsSection: true
                    ) {
                        core.gmailCoordinator.copySender(message)
                    })
                items.append(
                    PopoverMenuItem(
                        title: String(localized: "Copy Subject"),
                        systemImage: "doc.on.doc"
                    ) {
                        core.gmailCoordinator.copySubject(message)
                    })
            }
        }
        items.append(
            PopoverMenuItem(
                title: String(localized: "Refresh"),
                systemImage: "arrow.clockwise",
                startsSection: !items.isEmpty,
                shortcut: "⌘R"
            ) {
                core.gmailCoordinator.triggerRefresh()
            })
        items.append(
            PopoverMenuItem(
                title: String(localized: "Gmail Settings…"),
                systemImage: "gearshape"
            ) {
                core.gmailCoordinator.openSettings()
            })
        return PopoverMenuContent(header: item(at: selection)?.displaySubject, items: items)
    }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(content(selection: selection, scroll: scroll))
    }

    @ViewBuilder
    private func content(selection: Int, scroll: ScrollIntent) -> some View {
        let rows = rows
        if accounts.accounts.isEmpty {
            EmptyResults(
                text: String(
                    localized: "No Gmail accounts connected. Press ↵ to open Gmail Settings."))
        } else if rows.isEmpty {
            let emptyText =
                session.isRefreshing
                ? String(localized: "Loading emails…")
                : session.readFilter == .unread
                    ? String(localized: "No unread emails")
                    : String(localized: "No matching emails")
            EmptyResults(text: emptyText)
        } else {
            let selected = item(at: selection)
            let multipleAccounts = accounts.accounts.filter(\.isEnabled).count > 1
            HStack(spacing: 0) {
                GmailList(
                    results: rows,
                    selectedID: selected?.id,
                    showAccountTag: multipleAccounts,
                    scroll: scroll,
                    onSelect: { message in vm.selection = rows.firstIndex(of: message) ?? 0 },
                    onActivate: { activate(at: vm.selection) },
                    onActions: { message in
                        if let index = rows.firstIndex(of: message) { vm.selection = index }
                        openActions()
                    }
                )
                .frame(width: metrics.size.clipboardListWidth)
                Rectangle()
                    .fill(Theme.Colors.separator)
                    .frame(width: 1)
                GmailPreviewPane(
                    message: selected,
                    onToggleRead: { message in core.gmailCoordinator.toggleRead(message) },
                    onDelete: { message in core.gmailCoordinator.deleteMessage(message) },
                    onOpenInBrowser: { message in core.gmailCoordinator.openInBrowser(message) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
