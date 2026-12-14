import SwiftUI

struct PomodoroView: View {
    @Environment(\.metrics) private var metrics
    let session: PomodoroSession
    let configuration: PomodoroConfiguration
    let rows: [PomodoroScreen.Row]
    let selectedID: String?
    let scroll: ScrollIntent
    let onActivate: (PomodoroScreen.Row) -> Void
    let onActions: (PomodoroScreen.Row) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    PomodoroStatusCard(session: session, configuration: configuration)
                        .padding(.bottom, metrics.spacing.xs)

                    if rows.isEmpty {
                        Text("No matching actions")
                            .font(metrics.typography.rowTitle)
                            .foregroundStyle(Theme.Colors.textTertiary)
                            .padding(.vertical, metrics.spacing.xxl)
                    } else {
                        SectionHeader(title: String(localized: "Actions"), isFirst: false)
                        ForEach(rows) { row in
                            PomodoroActionRow(row: row, selected: row.id == selectedID)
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

private struct PomodoroStatusCard: View {
    @Environment(\.metrics) private var metrics
    let session: PomodoroSession
    let configuration: PomodoroConfiguration

    private var state: PomodoroTimerState { session.state }

    private var displayedCountdown: String {
        state.isActive
            ? session.formattedRemaining
            : PomodoroFormat.countdown(configuration.duration(for: .work))
    }

    private var accentColor: Color {
        state.phase.isBreak ? Theme.Colors.success : Theme.Colors.destructive
    }

    private var statusSubtitle: String {
        if state.isActive {
            return PomodoroFormat.sessionSummary(state: state, configuration: configuration)
        }
        return String(
            localized: """
                \(configuration.workMinutes)m focus · \(configuration.shortBreakMinutes)m break · \
                \(configuration.longBreakMinutes)m long break after \
                \(configuration.sessionsBeforeLongBreak)
                """)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.md) {
            HStack(spacing: metrics.spacing.lg) {
                IconTile(
                    symbol: state.phase.symbol,
                    tint: state.phase.isBreak ? .green : SettingsTab.pomodoro.tint,
                    extent: IconCache.appIconBody
                )
                .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)

                VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                    HStack(spacing: metrics.spacing.sm) {
                        Text(state.phase.title)
                            .font(metrics.typography.panelTitle)
                        if state.isPaused {
                            Text("Paused")
                                .font(metrics.typography.keyCap)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, metrics.spacing.sm)
                                .padding(.vertical, metrics.spacing.xxs)
                                .background(
                                    RoundedRectangle(
                                        cornerRadius: metrics.radius.keyCap, style: .continuous
                                    )
                                    .fill(Theme.Colors.controlSurface)
                                )
                        }
                    }
                    Text(statusSubtitle)
                        .font(metrics.typography.rowTrailing)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: metrics.spacing.lg)

                VStack(alignment: .trailing, spacing: metrics.spacing.xs) {
                    Text(displayedCountdown)
                        .font(metrics.typography.calcResult.monospacedDigit().weight(.semibold))
                    sessionDots
                }
            }

            if state.isActive {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Theme.Colors.controlSurface)
                        Capsule()
                            .fill(accentColor)
                            .frame(width: proxy.size.width * session.progress)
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

    private var sessionDots: some View {
        let target = configuration.sessionsBeforeLongBreak
        let completed = state.completedDots(configuration: configuration)
        return HStack(spacing: metrics.spacing.xs) {
            ForEach(0..<target, id: \.self) { index in
                Circle()
                    .fill(index < completed ? accentColor : Theme.Colors.controlSurface)
                    .frame(width: metrics.size.colorDot, height: metrics.size.colorDot)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PomodoroActionRow: View {
    @Environment(\.metrics) private var metrics
    let row: PomodoroScreen.Row
    let selected: Bool
    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            IconTile(
                symbol: row.symbol,
                tint: SettingsTab.pomodoro.tint,
                extent: IconCache.appIconBody
            )
            .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)

            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                Text(row.title)
                    .font(metrics.typography.rowTitle)
                    .lineLimit(1)
                if !row.subtitle.isEmpty {
                    Text(row.subtitle)
                        .font(metrics.typography.rowTrailing)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: metrics.spacing.xl)

            if let trailing = row.trailing {
                Text(trailing)
                    .font(metrics.typography.rowTrailing.monospacedDigit())
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, metrics.spacing.md)
        .padding(.vertical, metrics.spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .fill(fill)
        )
        .armedHover($hovered)
    }
}
