import SwiftUI

struct GmailList: View {
    @Environment(\.metrics) private var metrics
    let results: [GmailMessage]
    let selectedID: GmailMessage.ID?
    let showAccountTag: Bool
    let scroll: ScrollIntent
    let onSelect: (GmailMessage) -> Void
    let onActivate: () -> Void
    let onActions: (GmailMessage) -> Void

    private enum Row: Identifiable {
        case header(String)
        case message(GmailMessage)

        var id: String {
            switch self {
            case .header(let title): return "header-\(title)"
            case .message(let message): return message.id
            }
        }
    }

    private var firstRowSelected: Bool {
        selectedID != nil && selectedID == results.first?.id
    }

    private var rows: [Row] {
        var rows: [Row] = []
        var currentTitle: String?
        for message in results {
            let title = DateBucket(for: message.date).title
            if title != currentTitle {
                rows.append(.header(title))
                currentTitle = title
            }
            rows.append(.message(message))
        }
        return rows
    }

    var body: some View {
        let rows = rows
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        switch row {
                        case .header(let title):
                            SectionHeader(title: title, isFirst: row.id == rows.first?.id)
                        case .message(let message):
                            GmailRow(
                                message: message,
                                selected: message.id == selectedID,
                                showAccountTag: showAccountTag
                            )
                            .selectionFrame(message.id == selectedID)
                            .contentShape(Rectangle())
                            .onRightClick { onActions(message) }
                            .onRowClick(
                                select: { onSelect(message) },
                                activate: {
                                    onSelect(message)
                                    onActivate()
                                })
                        }
                    }
                }
                .padding(.horizontal, metrics.spacing.md)
                .padding(.top, metrics.spacing.xs)
                .padding(.bottom, metrics.spacing.md)
                .hideNativeScrollers()
                .scrollOriginAnchor()
            }
            .edgeDissolve()
            .thinScrollbar()
            .scrollFollowsSelection(
                scroll, row: selectedID, atOrigin: firstRowSelected, proxy: proxy)
        }
    }
}

private struct GmailRow: View {
    @Environment(\.metrics) private var metrics
    let message: GmailMessage
    let selected: Bool
    let showAccountTag: Bool
    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    var body: some View {
        HStack(alignment: .top, spacing: metrics.spacing.sm) {
            Circle()
                .fill(message.isUnread ? Theme.Colors.brand : .clear)
                .frame(width: 7, height: 7)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                HStack(spacing: metrics.spacing.xs) {
                    if message.isChat {
                        Image(systemName: "bubble.left.fill")
                            .font(.caption2)
                            .foregroundStyle(Theme.Colors.brand)
                    }
                    Text(message.senderDisplay)
                        .font(metrics.typography.menuRow)
                        .fontWeight(message.isUnread ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text(Self.shortDate(message.date))
                        .font(.caption2)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .monospacedDigit()
                }
                Text(message.displaySubject)
                    .font(.caption)
                    .foregroundStyle(
                        message.isUnread ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if showAccountTag {
                    Text(message.accountEmail)
                        .font(.caption2)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, metrics.spacing.md)
        .padding(.vertical, metrics.spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .fill(fill)
        )
        .armedHover($hovered)
        .accessibilityElement(children: .combine)
    }

    private static func shortDate(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

struct GmailPreviewPane: View {
    @Environment(\.metrics) private var metrics
    let message: GmailMessage?
    let onToggleRead: (GmailMessage) -> Void
    let onDelete: (GmailMessage) -> Void
    let onOpenInBrowser: (GmailMessage) -> Void

    var body: some View {
        if let message {
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.spacing.lg) {
                    header(for: message)
                    Rectangle()
                        .fill(Theme.Colors.separator)
                        .frame(height: 1)
                    Text(bodyContent(for: message))
                        .font(metrics.typography.rowTitle)
                        .foregroundStyle(Theme.Colors.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, metrics.spacing.xxl)
                .padding(.vertical, metrics.spacing.lg)
                .hideNativeScrollers()
                .scrollOriginAnchor()
            }
            .edgeDissolve()
            .thinScrollbar()
        } else {
            EmptyResults(text: String(localized: "Select an email to read"))
        }
    }

    private func header(for message: GmailMessage) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
            HStack(alignment: .top, spacing: metrics.spacing.sm) {
                Text(message.displaySubject)
                    .font(.headline)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                if message.isUnread {
                    Text("Unread")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, metrics.spacing.sm)
                        .padding(.vertical, metrics.spacing.xxs)
                        .background(Capsule().fill(Theme.Colors.brand))
                }
            }

            HStack(spacing: metrics.spacing.xs) {
                Text(message.senderDisplay)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.Colors.textPrimary)
                if !message.senderName.isEmpty, !message.senderEmail.isEmpty {
                    Text(verbatim: "<\(message.senderEmail)>")
                        .font(.caption)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            HStack(spacing: metrics.spacing.sm) {
                Text(message.accountEmail)
                    .font(.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
                Text(verbatim: "·")
                    .font(.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                Text(message.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }

            HStack(spacing: metrics.spacing.sm) {
                if !message.isChat {
                    BarButton(isCompact: false) {
                        onToggleRead(message)
                    } label: {
                        Label(
                            message.isUnread
                                ? String(localized: "Mark as Read")
                                : String(localized: "Mark as Unread"),
                            systemImage: message.isUnread ? "envelope.open" : "envelope.badge"
                        )
                        .font(.caption)
                    }
                    BarButton(isCompact: false) {
                        onDelete(message)
                    } label: {
                        Label(String(localized: "Delete"), systemImage: "trash")
                            .font(.caption)
                            .foregroundStyle(Theme.Colors.destructive)
                    }
                }
                BarButton(isCompact: false) {
                    onOpenInBrowser(message)
                } label: {
                    Label(
                        message.isChat
                            ? String(localized: "Open in Google Chat")
                            : String(localized: "Open in Gmail"),
                        systemImage: message.isChat ? "bubble.left.and.bubble.right" : "safari"
                    )
                    .font(.caption)
                }
            }
            .padding(.top, metrics.spacing.xs)
        }
    }

    private func bodyContent(for message: GmailMessage) -> String {
        if let body = message.bodyText, !body.isEmpty {
            return body
        }
        if !message.snippet.isEmpty {
            return message.snippet
        }
        return String(localized: "(Empty message)")
    }
}
