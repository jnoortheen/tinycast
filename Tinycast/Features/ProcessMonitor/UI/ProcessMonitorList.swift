import SwiftUI

struct ProcessMonitorList: View {
    @Environment(\.metrics) private var metrics
    let isGrouped: Bool
    let groups: [ProcessAppGroup]
    let flatProcesses: [ProcessEntry]
    let collapsedGroupIDs: Set<String>
    let isSearching: Bool
    let selectedID: ProcessMonitorRow.ID?
    let scroll: ScrollIntent
    let onSelectRow: (ProcessMonitorRow) -> Void
    let onActivateRow: (ProcessMonitorRow) -> Void
    let onActionsRow: (ProcessMonitorRow) -> Void
    let onToggleGroup: (String) -> Void

    private var firstRowID: ProcessMonitorRow.ID? {
        if !isGrouped { return flatProcesses.first?.id }
        guard let first = groups.first else { return nil }
        if !isSearching && collapsedGroupIDs.contains(first.id) {
            return "group:\(first.id)"
        }
        return first.processes.first?.id
    }

    private var firstRowSelected: Bool {
        selectedID != nil && selectedID == firstRowID
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if !isGrouped {
                        ForEach(flatProcesses) { process in
                            let row = ProcessMonitorRow.process(process)
                            ProcessMonitorRowView(process: process, selected: row.id == selectedID)
                                .selectionFrame(row.id == selectedID)
                                .contentShape(Rectangle())
                                .onTapGesture { onSelectRow(row) }
                                .simultaneousGesture(
                                    TapGesture(count: 2).onEnded {
                                        onSelectRow(row)
                                        onActivateRow(row)
                                    }
                                )
                                .onRightClick { onActionsRow(row) }
                        }
                    } else {
                        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                            let isCollapsed = !isSearching && collapsedGroupIDs.contains(group.id)
                            if isCollapsed {
                                let row = ProcessMonitorRow.group(group)
                                CollapsedGroupRow(
                                    group: group, selected: row.id == selectedID,
                                    onToggle: { onToggleGroup(group.id) }
                                )
                                .selectionFrame(row.id == selectedID)
                                .contentShape(Rectangle())
                                .onTapGesture { onSelectRow(row) }
                                .simultaneousGesture(
                                    TapGesture(count: 2).onEnded {
                                        onSelectRow(row)
                                        onActivateRow(row)
                                    }
                                )
                                .onRightClick { onActionsRow(row) }
                            } else {
                                ProcessGroupHeader(
                                    title: sectionTitle(for: group),
                                    isFirst: index == 0,
                                    canCollapse: !isSearching,
                                    onCollapse: { onToggleGroup(group.id) })
                                ForEach(group.processes) { process in
                                    let row = ProcessMonitorRow.process(process)
                                    ProcessMonitorRowView(
                                        process: process, selected: row.id == selectedID)
                                        .selectionFrame(row.id == selectedID)
                                        .contentShape(Rectangle())
                                        .onTapGesture { onSelectRow(row) }
                                        .simultaneousGesture(
                                            TapGesture(count: 2).onEnded {
                                                onSelectRow(row)
                                                onActivateRow(row)
                                            }
                                        )
                                        .onRightClick { onActionsRow(row) }
                                }
                            }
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

    private func sectionTitle(for group: ProcessAppGroup) -> String {
        let cpu = ProcessMetricsFormat.cpu(group.totalCPUPercent)
        let mem = ProcessMetricsFormat.memory(group.totalMemoryBytes)
        return "\(group.title) (\(group.processCount)) · \(cpu) · \(mem)"
    }
}

private struct ProcessGroupHeader: View {
    @Environment(\.metrics) private var metrics
    let title: String
    let isFirst: Bool
    let canCollapse: Bool
    let onCollapse: () -> Void

    var body: some View {
        HStack(spacing: metrics.spacing.sm) {
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 0)
            if canCollapse {
                Button(action: onCollapse) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Collapse Group"))
            }
        }
        .font(metrics.typography.sectionHeader)
        .foregroundStyle(.secondary)
        .padding(.horizontal, metrics.spacing.md)
        .padding(.top, isFirst ? metrics.spacing.xs : metrics.spacing.sectionSpacing)
        .padding(.bottom, metrics.spacing.sectionHeaderBottom)
    }
}

private struct CollapsedGroupRow: View {
    @Environment(\.metrics) private var metrics
    let group: ProcessAppGroup
    let selected: Bool
    let onToggle: () -> Void
    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    private var cpuColor: Color {
        if group.totalCPUPercent >= 80 { return Theme.Colors.destructive }
        if group.totalCPUPercent >= 25 { return Theme.Colors.warning }
        return Theme.Colors.textSecondary
    }

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            groupIcon
                .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: metrics.spacing.xs) {
                    Text(group.title)
                        .font(metrics.typography.rowTitle)
                        .lineLimit(1)
                    Button(action: onToggle) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.Colors.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
                Text("\(group.processCount) processes")
                    .font(metrics.typography.keyCap)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: metrics.spacing.sm)
            VStack(alignment: .trailing, spacing: 1) {
                Text(ProcessMetricsFormat.cpu(group.totalCPUPercent))
                    .font(metrics.typography.rowTrailing.monospacedDigit())
                    .foregroundStyle(cpuColor)
                    .lineLimit(1)
                Text(ProcessMetricsFormat.memory(group.totalMemoryBytes))
                    .font(metrics.typography.compactKeyCap.monospacedDigit())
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.title), \(group.processCount) processes")
        .accessibilityValue(
            "\(ProcessMetricsFormat.cpu(group.totalCPUPercent)) CPU, \(ProcessMetricsFormat.memory(group.totalMemoryBytes))"
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var groupIcon: some View {
        if let bundlePath = group.appBundlePath {
            EntryIconView(
                source: .file(stamp: group.iconStamp),
                fileURL: URL(fileURLWithPath: bundlePath))
        } else {
            IconTile(
                symbol: "gearshape.2.fill",
                tint: .graphite,
                extent: IconCache.appIconBody)
        }
    }
}

private struct ProcessMonitorRowView: View {
    @Environment(\.metrics) private var metrics
    let process: ProcessEntry
    let selected: Bool
    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    private var cpuColor: Color {
        if process.cpuPercent >= 80 { return Theme.Colors.destructive }
        if process.cpuPercent >= 25 { return Theme.Colors.warning }
        return Theme.Colors.textSecondary
    }

    private var listeningPortLabel: String? {
        let ports = process.listeningPorts
        guard let first = ports.first else { return nil }
        return ports.count > 1 ? ":\(first) +\(ports.count - 1)" : ":\(first)"
    }

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            processIcon
                .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: metrics.spacing.xs) {
                    Text(process.name)
                        .font(metrics.typography.rowTitle)
                        .lineLimit(1)
                    if let portLabel = listeningPortLabel {
                        Text(portLabel)
                            .font(metrics.typography.compactKeyCap.monospacedDigit())
                            .foregroundStyle(Theme.Colors.success)
                            .padding(.horizontal, metrics.spacing.xs)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: metrics.radius.keyCap, style: .continuous)
                                    .fill(Theme.Colors.controlSurface)
                            )
                            .lineLimit(1)
                    }
                }
                Text(process.commandLine)
                    .font(metrics.typography.keyCap.monospaced())
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .layoutPriority(1)
            Spacer(minLength: metrics.spacing.sm)
            VStack(alignment: .trailing, spacing: 1) {
                Text(ProcessMetricsFormat.cpu(process.cpuPercent))
                    .font(metrics.typography.rowTrailing.monospacedDigit())
                    .foregroundStyle(cpuColor)
                    .lineLimit(1)
                Text(ProcessMetricsFormat.memory(process.memoryBytes))
                    .font(metrics.typography.compactKeyCap.monospacedDigit())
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(process.name), PID \(process.pid)")
        .accessibilityValue(
            "\(ProcessMetricsFormat.cpu(process.cpuPercent)) CPU, \(ProcessMetricsFormat.memory(process.memoryBytes))"
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var processIcon: some View {
        if let bundlePath = process.appBundlePath {
            EntryIconView(
                source: .file(stamp: process.appIconStamp),
                fileURL: URL(fileURLWithPath: bundlePath))
        } else {
            IconTile(
                symbol: "terminal.fill",
                tint: .graphite,
                extent: IconCache.appIconBody)
        }
    }
}
