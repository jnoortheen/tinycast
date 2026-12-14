import SwiftUI

struct CleanKeyboardView: View {
    @Environment(\.metrics) private var metrics
    let session: CleanKeyboardSession
    let rows: [CleanKeyboardScreen.Row]
    let selectedID: String?
    let scroll: ScrollIntent
    let onActivate: (CleanKeyboardScreen.Row) -> Void
    let onActions: (CleanKeyboardScreen.Row) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    CleanKeyboardBannerCard(session: session)
                        .padding(.bottom, metrics.spacing.xs)

                    if rows.isEmpty {
                        Text("Type a duration (for example 30s, 90, or 2m)")
                            .font(metrics.typography.rowTitle)
                            .foregroundStyle(Theme.Colors.textTertiary)
                            .padding(.vertical, metrics.spacing.xxl)
                    } else {
                        SectionHeader(
                            title: session.state.isLocked
                                ? String(localized: "Active Lock")
                                : String(localized: "Durations"),
                            isFirst: false)
                        ForEach(rows) { row in
                            CleanKeyboardRowView(row: row, selected: row.id == selectedID)
                                .selectionFrame(row.id == selectedID)
                                .contentShape(Rectangle())
                                .onTapGesture { onActivate(row) }
                                .onRightClick { onActions(row) }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(
                                    row.id == selectedID ? [.isButton, .isSelected] : [.isButton])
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
                scroll, row: selectedID, atOrigin: selectedID == rows.first?.id, proxy: proxy)
        }
    }
}

private struct CleanKeyboardBannerCard: View {
    @Environment(\.metrics) private var metrics
    let session: CleanKeyboardSession

    private var isLocked: Bool { session.state.isLocked }

    private var displayedCountdown: String {
        CleanKeyboardDuration.countdown(isLocked ? session.remaining : session.lastDuration)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.md) {
            HStack(spacing: metrics.spacing.lg) {
                IconTile(
                    symbol: CommandID.cleanKeyboard.sfSymbol,
                    tint: CommandID.cleanKeyboard.tint,
                    extent: IconCache.appIconBody
                )
                .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)

                VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                    HStack(spacing: metrics.spacing.sm) {
                        Text(
                            isLocked
                                ? String(localized: "Keyboard Locked")
                                : String(localized: "Clean Keyboard")
                        )
                        .font(metrics.typography.panelTitle)

                        if isLocked {
                            Text("Locked")
                                .font(metrics.typography.keyCap)
                                .foregroundStyle(Theme.Colors.progress)
                                .padding(.horizontal, metrics.spacing.sm)
                                .padding(.vertical, metrics.spacing.xxs)
                                .background(
                                    RoundedRectangle(
                                        cornerRadius: metrics.radius.keyCap, style: .continuous
                                    )
                                    .fill(Theme.Colors.progress.opacity(0.15))
                                )
                        }
                    }

                    Text(
                        isLocked
                            ? String(localized: "Key presses are blocked. Mouse and trackpad remain active.")
                            : String(localized: "Lock your keyboard for a set time so you can wipe keys safely.")
                    )
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .lineLimit(1)
                }

                Spacer(minLength: metrics.spacing.lg)

                Text(displayedCountdown)
                    .font(metrics.typography.calcResult.monospacedDigit().weight(.semibold))
                    .foregroundStyle(isLocked ? Theme.Colors.progress : .primary)
            }

            if isLocked {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Theme.Colors.controlSurface)
                        Capsule()
                            .fill(Theme.Colors.progress)
                            .frame(width: proxy.size.width * session.remainingFraction)
                    }
                }
                .frame(height: metrics.scaled(4))
            }
        }
        .padding(.horizontal, metrics.spacing.lg)
        .padding(.vertical, metrics.spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                .fill(Theme.Colors.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                .stroke(Theme.Colors.cardStroke, lineWidth: Theme.Size.hairline)
        )
    }
}

private struct CleanKeyboardRowView: View {
    @Environment(\.metrics) private var metrics
    let row: CleanKeyboardScreen.Row
    let selected: Bool
    @State private var hovered = false

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            IconTile(
                symbol: row.symbol,
                tint: row.isUnlock ? .green : CommandID.cleanKeyboard.tint,
                extent: IconCache.appIconBody
            )
            .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)

            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                Text(row.title)
                    .font(metrics.typography.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(row.subtitle)
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: metrics.spacing.md)

            if let badge = row.badge {
                Text(badge)
                    .font(metrics.typography.keyCap)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .padding(.horizontal, metrics.spacing.sm)
                    .padding(.vertical, metrics.spacing.xxs)
                    .background(
                        RoundedRectangle(cornerRadius: metrics.radius.keyCap, style: .continuous)
                            .fill(Theme.Colors.controlSurface)
                    )
            }

            Text(row.trailing)
                .font(metrics.typography.rowTrailing.monospacedDigit())
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .padding(.horizontal, metrics.spacing.md)
        .padding(.vertical, metrics.spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .fill(selected ? Theme.Colors.selection : hovered ? Theme.Colors.rowHover : .clear)
        )
        .armedHover($hovered)
    }
}
