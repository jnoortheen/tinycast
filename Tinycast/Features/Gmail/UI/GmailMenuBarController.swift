import AppKit
import SwiftUI

@MainActor
final class GmailMenuBarController: NSObject, NSMenuDelegate, GmailMenuBarControlling {
    private unowned let coordinator: GmailCoordinator
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var isOpen = false
    private var isRemoved = false
    private var observeGeneration = 0

    init(coordinator: GmailCoordinator) {
        self.coordinator = coordinator
        super.init()
        status.autosaveName = "Gmail"
        menu.delegate = self
        menu.autoenablesItems = false
        if let button = status.button {
            button.target = self
            button.action = #selector(click(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        observe()
    }

    func remove() {
        isRemoved = true
        menu.cancelTracking()
        NSStatusBar.system.removeStatusItem(status)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        observe()
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
    }

    private func observe() {
        guard !isRemoved else { return }
        observeGeneration += 1
        let generation = observeGeneration
        withObservationTracking {
            updateButton()
            if isOpen { rebuildMenu() }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.observeGeneration == generation, !self.isRemoved else { return }
                self.observe()
            }
        }
    }

    private func updateButton() {
        guard let button = status.button else { return }
        let unread = coordinator.totalUnreadCount
        let accountCount = coordinator.accounts.accounts.filter(\.isEnabled).count
        let symbolName = GmailMenuBarFormat.symbolName(unreadCount: unread)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading

        let badge = GmailMenuBarFormat.badgeText(unreadCount: unread)
        if badge.isEmpty {
            button.attributedTitle = NSAttributedString(string: "")
        } else {
            button.attributedTitle = NSAttributedString(
                string: " \(badge)",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(
                        ofSize: NSFont.systemFontSize, weight: .medium)
                ])
        }
        let description = GmailMenuBarFormat.accessibilityDescription(
            unreadCount: unread, accountCount: accountCount)
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let summaries = coordinator.accountSummaries.filter(\.isEnabled)
        let totalUnread = coordinator.totalUnreadCount

        menu.addItem(headerItem(totalUnread: totalUnread, accountCount: summaries.count))
        menu.addItem(.separator())

        if !summaries.isEmpty {
            for summary in summaries {
                let title =
                    summary.unreadCount > 0
                    ? "\(summary.label) (\(summary.unreadCount))"
                    : summary.label
                let menuItem = item(
                    title,
                    systemImage: summary.unreadCount > 0 ? "envelope.badge" : "envelope",
                    action: #selector(openAccount(_:)))
                menuItem.representedObject = summary.id
                menu.addItem(menuItem)
            }
            menu.addItem(.separator())
        }

        let recentUnread = coordinator.session.messages
            .filter(\.isUnread)
            .prefix(5)
        if !recentUnread.isEmpty {
            let header = NSMenuItem(
                title: String(localized: "Recent Unread"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for message in recentUnread {
                let preview = "\(message.senderDisplay) — \(message.displaySubject)"
                let truncated = preview.count > 52 ? String(preview.prefix(51)) + "…" : preview
                let menuItem = item(
                    truncated,
                    systemImage: "circle.fill",
                    action: #selector(openMessage(_:)))
                menuItem.representedObject = message.id
                menu.addItem(menuItem)
            }
            menu.addItem(.separator())
        }

        menu.addItem(
            item(
                String(localized: "Open Gmail"),
                systemImage: "envelope.open",
                action: #selector(openGmail)))
        menu.addItem(
            item(
                String(localized: "Refresh Now"),
                systemImage: "arrow.clockwise",
                action: #selector(refreshNow)))
        menu.addItem(
            item(
                String(localized: "Gmail Settings…"),
                systemImage: "gearshape",
                action: #selector(openSettings)))
    }

    private func headerItem(totalUnread: Int, accountCount: Int) -> NSMenuItem {
        let host = NSHostingView(
            rootView: GmailMenuHeaderView(
                totalUnread: totalUnread,
                accountCount: accountCount,
                isRefreshing: coordinator.session.isRefreshing,
                lastSyncedAt: coordinator.session.lastSyncedAt.values.max()
            ).motionScope())
        host.frame.size = host.fittingSize
        let item = NSMenuItem()
        item.view = host
        return item
    }

    private func item(_ title: String, systemImage: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)
        return item
    }

    @objc private func click(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent,
            event.type == .rightMouseUp || !event.modifierFlags.isDisjoint(with: [.control, .option])
        else { return coordinator.show() }
        // Attached only for this click, so a plain click stays free to open Gmail directly.
        status.menu = menu
        sender.performClick(nil)
        status.menu = nil
    }

    @objc private func openAccount(_ sender: NSMenuItem) {
        guard let accountID = sender.representedObject as? UUID else { return }
        coordinator.show(accountFilter: .account(accountID))
    }

    @objc private func openMessage(_ sender: NSMenuItem) {
        guard let messageID = sender.representedObject as? String else { return }
        coordinator.show(accountFilter: .all, selecting: messageID)
    }

    @objc private func openGmail() {
        coordinator.show()
    }

    @objc private func refreshNow() {
        coordinator.triggerRefresh()
    }

    @objc private func openSettings() {
        coordinator.openSettings()
    }
}
