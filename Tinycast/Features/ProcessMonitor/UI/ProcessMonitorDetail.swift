import SwiftUI

struct ProcessMonitorDetail: View {
    @Environment(\.metrics) private var metrics
    let row: ProcessMonitorRow?
    let inspection: ProcessInspection?
    let parentProcess: ProcessEntry?
    let isAutoRefreshEnabled: Bool
    let onCopyCommand: (ProcessEntry) -> Void
    let onCopyWorkingDirectory: (String) -> Void
    let onCopyPort: (Int) -> Void
    let onExpandGroup: (String) -> Void

    private struct InfoRow: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    var body: some View {
        switch row {
        case .process(let process):
            processBody(process)
        case .group(let group):
            groupBody(group)
        case nil:
            Color.clear
        }
    }

    private func processBody(_ process: ProcessEntry) -> some View {
        let matchingInspection = inspection?.pid == process.pid ? inspection : nil
        let sockets = matchingInspection?.sockets ?? process.sockets
        return ScrollView {
            VStack(alignment: .leading, spacing: metrics.spacing.xl) {
                header(process)
                metricsGrid(process)
                commandSection(process)
                if !sockets.isEmpty {
                    socketsSection(sockets)
                }
                informationSection(process, inspection: matchingInspection)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(metrics.spacing.xl)
        }
        .id(process.id)
        .edgeDissolve()
        .thinScrollbar()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func groupBody(_ group: ProcessAppGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.spacing.xl) {
                HStack(alignment: .center, spacing: metrics.spacing.lg) {
                    groupIcon(group)
                        .frame(width: metrics.size.dialogIcon, height: metrics.size.dialogIcon)
                    VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                        HStack(spacing: metrics.spacing.sm) {
                            Text(group.title)
                                .font(metrics.typography.panelTitle)
                                .lineLimit(1)
                            badge("\(group.processCount) processes", color: Theme.Colors.textSecondary)
                        }
                        if let bundleID = group.bundleID {
                            Text(bundleID)
                                .font(metrics.typography.keyCap)
                                .foregroundStyle(Theme.Colors.textTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button {
                        onExpandGroup(group.id)
                    } label: {
                        Text("Expand")
                            .font(metrics.typography.compactKeyCap)
                            .foregroundStyle(Theme.Colors.textPrimary)
                            .padding(.horizontal, metrics.spacing.md)
                            .padding(.vertical, metrics.spacing.xs)
                            .background(
                                RoundedRectangle(cornerRadius: metrics.radius.keyCap, style: .continuous)
                                    .fill(Theme.Colors.controlSurface)
                            )
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: metrics.spacing.sm) {
                    metricCard(
                        title: String(localized: "Total CPU"),
                        value: ProcessMetricsFormat.cpu(group.totalCPUPercent),
                        color: cpuColor(group.totalCPUPercent))
                    metricCard(
                        title: String(localized: "Total Memory"),
                        value: ProcessMetricsFormat.memory(group.totalMemoryBytes),
                        color: Theme.Colors.textPrimary)
                    metricCard(
                        title: String(localized: "Processes"),
                        value: String(group.processCount),
                        color: Theme.Colors.textPrimary)
                }
                VStack(alignment: .leading, spacing: metrics.spacing.sm) {
                    Text("Processes")
                        .font(metrics.typography.sectionHeader)
                        .foregroundStyle(Theme.Colors.textSecondary)
                    VStack(spacing: 0) {
                        ForEach(group.processes.prefix(20)) { member in
                            if member.id != group.processes.first?.id { Divider() }
                            HStack(spacing: metrics.spacing.sm) {
                                Text(member.name)
                                    .lineLimit(1)
                                Text("PID \(member.pid)")
                                    .foregroundStyle(Theme.Colors.textTertiary)
                                Spacer(minLength: metrics.spacing.md)
                                Text(ProcessMetricsFormat.cpu(member.cpuPercent))
                                    .foregroundStyle(cpuColor(member.cpuPercent))
                                    .monospacedDigit()
                                Text(ProcessMetricsFormat.memory(member.memoryBytes))
                                    .foregroundStyle(Theme.Colors.textSecondary)
                                    .monospacedDigit()
                            }
                            .font(metrics.typography.keyCap)
                            .padding(.vertical, metrics.spacing.xs)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(metrics.spacing.xl)
        }
        .id("group:\(group.id)")
        .edgeDissolve()
        .thinScrollbar()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ process: ProcessEntry) -> some View {
        HStack(alignment: .center, spacing: metrics.spacing.lg) {
            processIcon(process)
                .frame(width: metrics.size.dialogIcon, height: metrics.size.dialogIcon)
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                HStack(spacing: metrics.spacing.sm) {
                    Text(process.name)
                        .font(metrics.typography.panelTitle)
                        .lineLimit(1)
                    badge("PID \(process.pid)", color: Theme.Colors.textSecondary)
                    badge(process.state.label, color: stateColor(process.state))
                    if process.isTranslated {
                        badge("Rosetta", color: Theme.Colors.warning)
                    }
                    badge(
                        isAutoRefreshEnabled ? String(localized: "Live") : String(localized: "Paused"),
                        color: isAutoRefreshEnabled ? Theme.Colors.success : Theme.Colors.textTertiary)
                }
                if let appName = process.appName {
                    Text(
                        process.appBundleID.map { "\(appName) · \($0)" } ?? appName
                    )
                    .font(metrics.typography.keyCap)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                } else if !process.executablePath.isEmpty {
                    Text(process.executablePath)
                        .font(metrics.typography.keyCap.monospaced())
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
        }
    }

    private func metricsGrid(_ process: ProcessEntry) -> some View {
        let combinedIO = process.diskReadBytesPerSec + process.diskWriteBytesPerSec
        return HStack(spacing: metrics.spacing.sm) {
            metricCard(
                title: String(localized: "CPU"),
                value: ProcessMetricsFormat.cpu(process.cpuPercent),
                color: cpuColor(process.cpuPercent))
            metricCard(
                title: String(localized: "Memory"),
                value: ProcessMetricsFormat.memory(process.memoryBytes),
                color: Theme.Colors.textPrimary)
            metricCard(
                title: String(localized: "Disk I/O"),
                value: ProcessMetricsFormat.rate(combinedIO),
                color: Theme.Colors.textPrimary)
            metricCard(
                title: String(localized: "Threads"),
                value: String(process.threadCount),
                color: Theme.Colors.textPrimary)
            metricCard(
                title: String(localized: "Uptime"),
                value: ProcessMetricsFormat.uptime(since: process.startDate, now: Date()) ?? "—",
                color: Theme.Colors.textPrimary)
        }
    }

    private func metricCard(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
            Text(title)
                .font(metrics.typography.compactKeyCap)
                .foregroundStyle(Theme.Colors.textTertiary)
            Text(value)
                .font(metrics.typography.rowTitle.monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(metrics.spacing.md)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                .fill(Theme.Colors.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                .strokeBorder(Theme.Colors.cardStroke, lineWidth: Theme.Size.hairline)
        )
    }

    private func commandSection(_ process: ProcessEntry) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.sm) {
            HStack {
                Text("Command Line")
                    .font(metrics.typography.sectionHeader)
                    .foregroundStyle(Theme.Colors.textSecondary)
                Spacer()
                Button {
                    onCopyCommand(process)
                } label: {
                    Label(String(localized: "Copy"), systemImage: "doc.on.doc")
                        .font(metrics.typography.compactKeyCap)
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
                .buttonStyle(.plain)
            }
            Text(process.commandLine)
                .font(metrics.typography.keyCap.monospaced())
                .foregroundStyle(Theme.Colors.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(metrics.spacing.md)
                .background(
                    RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                        .fill(Theme.Colors.cardFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                        .strokeBorder(Theme.Colors.cardStroke, lineWidth: Theme.Size.hairline)
                )
        }
    }

    private func socketsSection(_ sockets: [ProcessSocket]) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.sm) {
            Text("Ports & Network")
                .font(metrics.typography.sectionHeader)
                .foregroundStyle(Theme.Colors.textSecondary)
            VStack(spacing: 0) {
                let shown = Array(sockets.prefix(12))
                ForEach(shown) { socket in
                    if socket.id != shown.first?.id { Divider() }
                    HStack(spacing: metrics.spacing.sm) {
                        badge(
                            socket.kind.badge,
                            color: socket.kind == .tcpListen ? Theme.Colors.success : Theme.Colors.textSecondary)
                        Text(socketEndpoint(socket))
                            .font(metrics.typography.keyCap.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: metrics.spacing.sm)
                        if socket.localPort > 0 {
                            Button {
                                onCopyPort(socket.localPort)
                            } label: {
                                Text(":\(socket.localPort)")
                                    .font(metrics.typography.compactKeyCap.monospacedDigit())
                                    .foregroundStyle(Theme.Colors.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, metrics.spacing.xs)
                }
            }
        }
    }

    private func socketEndpoint(_ socket: ProcessSocket) -> String {
        switch socket.kind {
        case .tcpListen:
            return "\(socket.localAddress):\(socket.localPort)"
        case .tcpEstablished:
            return "\(socket.localAddress):\(socket.localPort) → \(socket.remoteAddress):\(socket.remotePort)"
        case .udp:
            return "\(socket.localAddress):\(socket.localPort)"
        }
    }

    private func informationSection(
        _ process: ProcessEntry, inspection: ProcessInspection?
    ) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.sm) {
            Text("Details")
                .font(metrics.typography.sectionHeader)
                .foregroundStyle(Theme.Colors.textSecondary)
            VStack(spacing: 0) {
                if let cwd = inspection?.workingDirectory {
                    HStack(spacing: metrics.spacing.sm) {
                        Text("Working Directory").foregroundStyle(Theme.Colors.textSecondary)
                        Spacer(minLength: metrics.spacing.lg)
                        Text(cwd)
                            .font(metrics.typography.keyCap.monospaced())
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Button {
                            onCopyWorkingDirectory(cwd)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.Colors.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    .font(metrics.typography.keyCap)
                    .padding(.vertical, metrics.spacing.xs)
                    Divider()
                }
                let rows = infoRows(process)
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider() }
                    HStack(spacing: metrics.spacing.sm) {
                        Text(row.label).foregroundStyle(Theme.Colors.textSecondary)
                        Spacer(minLength: metrics.spacing.lg)
                        Text(row.value)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(metrics.typography.keyCap)
                    .padding(.vertical, metrics.spacing.xs)
                }
            }
        }
    }

    private func infoRows(_ process: ProcessEntry) -> [InfoRow] {
        var rows: [InfoRow] = [
            InfoRow(label: String(localized: "User"), value: "\(process.user) (\(process.uid))"),
            InfoRow(
                label: String(localized: "Parent PID"),
                value: parentProcess.map { "\($0.name) (\($0.pid))" } ?? "\(process.ppid)"),
            InfoRow(label: String(localized: "Architecture"), value: process.architecture.label),
            InfoRow(
                label: String(localized: "CPU Time"),
                value: ProcessMetricsFormat.cpuTime(process.cpuTimeSeconds)),
            InfoRow(
                label: String(localized: "Resident Memory"),
                value: ProcessMetricsFormat.memory(process.residentBytes)),
            InfoRow(
                label: String(localized: "Disk Read"),
                value:
                    "\(ProcessMetricsFormat.memory(process.diskReadBytes)) (\(ProcessMetricsFormat.rate(process.diskReadBytesPerSec)))"),
            InfoRow(
                label: String(localized: "Disk Write"),
                value:
                    "\(ProcessMetricsFormat.memory(process.diskWriteBytes)) (\(ProcessMetricsFormat.rate(process.diskWriteBytesPerSec)))"),
            InfoRow(label: String(localized: "Idle Wakeups"), value: "\(process.idleWakeups)"),
            InfoRow(label: String(localized: "Page Ins"), value: "\(process.pageIns)")
        ]
        if let start = process.startDate {
            rows.append(
                InfoRow(
                    label: String(localized: "Started"),
                    value: start.formatted(date: .abbreviated, time: .standard)))
        }
        if !process.executablePath.isEmpty {
            rows.append(
                InfoRow(label: String(localized: "Executable"), value: process.executablePath))
        }
        return rows
    }

    @ViewBuilder
    private func processIcon(_ process: ProcessEntry) -> some View {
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

    @ViewBuilder
    private func groupIcon(_ group: ProcessAppGroup) -> some View {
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

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(metrics.typography.compactKeyCap.monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, metrics.spacing.sm)
            .padding(.vertical, metrics.spacing.xxs)
            .background(
                RoundedRectangle(cornerRadius: metrics.radius.keyCap, style: .continuous)
                    .fill(Theme.Colors.controlSurface)
            )
    }

    private func cpuColor(_ cpu: Double) -> Color {
        if cpu >= 80 { return Theme.Colors.destructive }
        if cpu >= 25 { return Theme.Colors.warning }
        return Theme.Colors.textPrimary
    }

    private func stateColor(_ state: ProcessEntry.State) -> Color {
        switch state {
        case .running: Theme.Colors.success
        case .stopped, .zombie: Theme.Colors.destructive
        default: Theme.Colors.textSecondary
        }
    }
}
