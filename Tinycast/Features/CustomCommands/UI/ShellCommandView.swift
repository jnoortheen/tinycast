import SwiftUI

struct ShellCommandView: View {
    @Environment(\.metrics) private var metrics
    let session: ShellCommandRunnerSession
    let rows: [ShellCommandScreen.Row]
    let selectedID: String?
    let scroll: ScrollIntent
    let onActivate: (ShellCommandScreen.Row) -> Void
    let onActions: (ShellCommandScreen.Row) -> Void
    let onCopyOutput: (String) -> Void
    let onPopOut: () -> Void
    let onClearOutput: () -> Void

    var body: some View {
        if let run = session.run {
            ShellCommandOutputCard(
                run: run,
                onCopy: { onCopyOutput(run.log) },
                onStop: { session.stop() },
                onRerun: { session.execute(run.commandText) },
                onPopOut: onPopOut,
                onClear: onClearOutput)
        } else if rows.isEmpty {
            EmptyResults(text: String(localized: "Type a shell command and press ↵"))
        } else {
            historyList
        }
    }

    private var historyList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if case .runTyped? = rows.first {
                        ForEach(rows) { row in
                            if case .history = row, row.id == rows.dropFirst().first?.id {
                                SectionHeader(
                                    title: String(localized: "Recent Commands"), isFirst: false)
                            }
                            rowView(row)
                        }
                    } else {
                        SectionHeader(title: String(localized: "Recent Commands"), isFirst: true)
                        ForEach(rows) { row in
                            rowView(row)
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

    private func rowView(_ row: ShellCommandScreen.Row) -> some View {
        ShellCommandRow(row: row, selected: row.id == selectedID)
            .selectionFrame(row.id == selectedID)
            .contentShape(Rectangle())
            .onTapGesture { onActivate(row) }
            .onRightClick { onActions(row) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(row.id == selectedID ? [.isButton, .isSelected] : [.isButton])
    }
}

private struct ShellCommandOutputCard: View {
    @Environment(\.metrics) private var metrics
    let run: CommandRun
    let onCopy: () -> Void
    let onStop: () -> Void
    let onRerun: () -> Void
    let onPopOut: () -> Void
    let onClear: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle()
                .fill(Theme.Colors.separator)
                .frame(height: Theme.Size.hairline)
            ZStack {
                TerminalLogView(run: run)
                if run.log.isEmpty, !run.isRunning {
                    Text("No output")
                        .font(metrics.typography.rowTitle)
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle()
                .fill(Theme.Colors.separator)
                .frame(height: Theme.Size.hairline)
            footer
        }
        .background(shape.fill(Theme.Colors.cardFill))
        .overlay(shape.stroke(Theme.Colors.cardStroke, lineWidth: Theme.Size.hairline))
        .clipShape(shape)
        .padding(.horizontal, metrics.spacing.md)
        .padding(.vertical, metrics.spacing.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: metrics.spacing.sm) {
            Text(verbatim: "$")
                .font(Theme.Typography.code.weight(.semibold))
                .foregroundStyle(Theme.Colors.textTertiary)
            Text(run.commandText)
                .font(Theme.Typography.code)
                .foregroundStyle(Theme.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: metrics.spacing.md)
            HStack(spacing: metrics.spacing.xxs) {
                if !run.log.isEmpty {
                    toolbarButton("doc.on.doc", help: String(localized: "Copy Output"), action: onCopy)
                }
                if run.isRunning {
                    toolbarButton("stop.fill", help: String(localized: "Stop"), action: onStop)
                } else {
                    toolbarButton(
                        "arrow.clockwise", help: String(localized: "Run Again"), action: onRerun)
                }
                toolbarButton(
                    "macwindow", help: String(localized: "Open in Output Window"), action: onPopOut)
                toolbarButton("xmark", help: String(localized: "Clear Output"), action: onClear)
            }
        }
        .padding(.horizontal, metrics.spacing.lg)
        .padding(.vertical, metrics.spacing.sm)
    }

    private func toolbarButton(
        _ symbol: String, help: String, action: @escaping () -> Void
    ) -> some View {
        BarButton(chrome: .rounded, isCompact: true, action: action) {
            Image(systemName: symbol)
                .font(metrics.typography.bar)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .tooltip(help, edge: .bottom)
        .accessibilityLabel(help)
    }

    private var footer: some View {
        HStack(spacing: metrics.spacing.sm) {
            Circle()
                .fill(statusColor)
                .frame(width: metrics.size.colorDot, height: metrics.size.colorDot)
            if let outcome = run.outcome {
                Text(outcome.summary)
                Text(verbatim: "·")
                    .foregroundStyle(Theme.Colors.textTertiary)
                Text(CommandDuration.text(from: run.startedAt, to: outcome.finishedAt))
                    .monospacedDigit()
            } else {
                Text("Running")
                Text(verbatim: "·")
                    .foregroundStyle(Theme.Colors.textTertiary)
                TimelineView(.periodic(from: run.startedAt, by: 1)) { context in
                    Text(CommandDuration.text(from: run.startedAt, to: context.date))
                        .monospacedDigit()
                }
            }
            Spacer(minLength: metrics.spacing.md)
            Text("Type a new command or press ↑ to edit")
                .foregroundStyle(Theme.Colors.textTertiary)
        }
        .font(metrics.typography.keyCap)
        .foregroundStyle(Theme.Colors.textSecondary)
        .padding(.horizontal, metrics.spacing.lg)
        .padding(.vertical, metrics.spacing.sm)
    }

    private var statusColor: Color {
        guard let outcome = run.outcome else { return Theme.Colors.progress }
        return outcome.succeeded ? Theme.Colors.success : Theme.Colors.destructive
    }
}

private struct ShellCommandRow: View {
    @Environment(\.metrics) private var metrics
    let row: ShellCommandScreen.Row
    let selected: Bool
    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    private var title: String {
        switch row {
        case .runTyped(let command): String(localized: "Run “\(command)”")
        case .history(let command): command
        case .output(_, let command): command
        }
    }

    private var trailing: String? {
        switch row {
        case .runTyped: String(localized: "Run Command")
        case .history: String(localized: "Recent")
        case .output: nil
        }
    }

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            IconTile(
                symbol: CommandID.runShellCommand.sfSymbol,
                tint: CommandID.runShellCommand.tint,
                extent: IconCache.appIconBody
            )
            .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)

            Text(title)
                .font(row.isHistory ? Theme.Typography.code : metrics.typography.rowTitle)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: metrics.spacing.xl)

            if let trailing {
                Text(trailing)
                    .font(metrics.typography.rowTrailing)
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

private extension ShellCommandScreen.Row {
    var isHistory: Bool {
        if case .history = self { return true }
        return false
    }
}
