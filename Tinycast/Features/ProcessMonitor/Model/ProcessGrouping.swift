import Foundation

enum ProcessGrouping {
    private static let backgroundGroupID = "__background__"

    static func group(
        _ processes: [ProcessEntry], currentUID: UInt32, query: String, filter: ProcessMonitorFilter,
        sort: ProcessMonitorSort
    ) -> [ProcessAppGroup] {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        let filtered = processes.filter { entry in
            matchesFilter(entry, filter: filter, currentUID: currentUID)
                && matchesQuery(entry, tokens: tokens)
        }

        var buckets: [String: [ProcessEntry]] = [:]
        for entry in filtered {
            buckets[groupKey(for: entry), default: []].append(entry)
        }

        let groups = buckets.map { key, members in
            let sortedMembers = sortProcesses(members, by: sort)
            let isApplication = key != backgroundGroupID
            let representative = sortedMembers.first(where: \.isRunningApp) ?? sortedMembers.first
            let bundlePath = isApplication ? sortedMembers.compactMap(\.appBundlePath).first : nil
            let bundleID = isApplication ? sortedMembers.compactMap(\.appBundleID).first : nil
            let iconStamp = isApplication ? (representative?.appIconStamp ?? 0) : 0
            let title: String
            if isApplication {
                title = sortedMembers.compactMap(\.appName).first
                    ?? bundlePath.map {
                        (($0 as NSString).lastPathComponent as NSString).deletingPathExtension
                    }
                    ?? representative?.name
                    ?? String(localized: "Application")
            } else {
                title = String(localized: "System & Background")
            }
            let totalCPU = sortedMembers.reduce(0) { $0 + $1.cpuPercent }
            let totalMemory = sortedMembers.reduce(UInt64(0)) { $0 + $1.memoryBytes }
            return ProcessAppGroup(
                id: key, title: title, bundleID: bundleID, appBundlePath: bundlePath,
                iconStamp: iconStamp, isApplication: isApplication,
                totalCPUPercent: totalCPU, totalMemoryBytes: totalMemory,
                processCount: sortedMembers.count, processes: sortedMembers)
        }

        return sortGroups(groups, by: sort)
    }

    static func flatProcesses(
        _ processes: [ProcessEntry], currentUID: UInt32, query: String, filter: ProcessMonitorFilter,
        sort: ProcessMonitorSort
    ) -> [ProcessEntry] {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        let filtered = processes.filter { entry in
            matchesFilter(entry, filter: filter, currentUID: currentUID)
                && matchesQuery(entry, tokens: tokens)
        }
        return sortProcesses(filtered, by: sort)
    }

    static func rows(
        from groups: [ProcessAppGroup], collapsedGroupIDs: Set<String>, query: String
    ) -> [ProcessMonitorRow] {
        let isSearching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return groups.flatMap { group -> [ProcessMonitorRow] in
            if !isSearching, collapsedGroupIDs.contains(group.id) {
                return [.group(group)]
            }
            return group.processes.map(ProcessMonitorRow.process)
        }
    }

    private static func matchesFilter(
        _ entry: ProcessEntry, filter: ProcessMonitorFilter, currentUID: UInt32
    ) -> Bool {
        switch filter {
        case .all: true
        case .applications: entry.isApplicationProcess
        case .myProcesses: entry.uid == currentUID
        case .listeningPorts: entry.sockets.contains { $0.kind == .tcpListen }
        case .openPorts: !entry.sockets.isEmpty
        case .background: !entry.isApplicationProcess
        }
    }

    private static func matchesQuery(_ entry: ProcessEntry, tokens: [String]) -> Bool {
        guard !tokens.isEmpty else { return true }
        let pidString = String(entry.pid)
        return tokens.allSatisfy { token in
            if let portPrefix = explicitPortPrefix(from: token) {
                return portPrefix.isEmpty
                    ? !entry.sockets.isEmpty : hasPort(in: entry.sockets, prefix: portPrefix)
            }
            return entry.name.localizedCaseInsensitiveContains(token)
                || entry.commandLine.localizedCaseInsensitiveContains(token)
                || entry.executablePath.localizedCaseInsensitiveContains(token)
                || (entry.appName?.localizedCaseInsensitiveContains(token) ?? false)
                || (entry.appBundleID?.localizedCaseInsensitiveContains(token) ?? false)
                || entry.user.localizedCaseInsensitiveContains(token)
                || pidString == token
                || hasPort(in: entry.sockets, exact: token)
        }
    }

    private static func explicitPortPrefix(from token: String) -> String? {
        if token.hasPrefix(":") {
            let digits = String(token.dropFirst())
            guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber) else {
                return nil
            }
            return digits
        }
        let lower = token.lowercased()
        if lower.hasPrefix("port:") {
            let digits = String(token.dropFirst(5))
            guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return digits
        }
        return nil
    }

    private static func hasPort(in sockets: [ProcessSocket], prefix: String) -> Bool {
        sockets.contains { socket in
            (socket.localPort > 0 && String(socket.localPort).hasPrefix(prefix))
                || (socket.remotePort > 0 && String(socket.remotePort).hasPrefix(prefix))
        }
    }

    private static func hasPort(in sockets: [ProcessSocket], exact token: String) -> Bool {
        guard let target = Int(token), target > 0 else { return false }
        return sockets.contains { $0.localPort == target || $0.remotePort == target }
    }

    private static func groupKey(for entry: ProcessEntry) -> String {
        guard entry.isApplicationProcess else { return backgroundGroupID }
        return entry.appBundlePath ?? entry.appBundleID ?? entry.appName ?? backgroundGroupID
    }

    private static func sortProcesses(
        _ processes: [ProcessEntry], by sort: ProcessMonitorSort
    ) -> [ProcessEntry] {
        processes.sorted { lhs, rhs in
            switch sort {
            case .cpu:
                if abs(lhs.cpuPercent - rhs.cpuPercent) > 0.05 { return lhs.cpuPercent > rhs.cpuPercent }
                if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
            case .memory:
                if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
                if abs(lhs.cpuPercent - rhs.cpuPercent) > 0.05 { return lhs.cpuPercent > rhs.cpuPercent }
            case .port:
                let lhsPort = lowestPort(in: lhs)
                let rhsPort = lowestPort(in: rhs)
                if lhsPort != rhsPort { return lhsPort < rhsPort }
                if abs(lhs.cpuPercent - rhs.cpuPercent) > 0.05 { return lhs.cpuPercent > rhs.cpuPercent }
            case .name:
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if order != .orderedSame { return order == .orderedAscending }
            case .pid:
                break
            }
            return lhs.pid < rhs.pid
        }
    }

    private static func sortGroups(
        _ groups: [ProcessAppGroup], by sort: ProcessMonitorSort
    ) -> [ProcessAppGroup] {
        groups.sorted { lhs, rhs in
            switch sort {
            case .cpu:
                if abs(lhs.totalCPUPercent - rhs.totalCPUPercent) > 0.05 {
                    return lhs.totalCPUPercent > rhs.totalCPUPercent
                }
                if lhs.totalMemoryBytes != rhs.totalMemoryBytes {
                    return lhs.totalMemoryBytes > rhs.totalMemoryBytes
                }
            case .memory:
                if lhs.totalMemoryBytes != rhs.totalMemoryBytes {
                    return lhs.totalMemoryBytes > rhs.totalMemoryBytes
                }
                if abs(lhs.totalCPUPercent - rhs.totalCPUPercent) > 0.05 {
                    return lhs.totalCPUPercent > rhs.totalCPUPercent
                }
            case .port:
                let lhsPort = lhs.processes.map(lowestPort(in:)).min() ?? Int.max
                let rhsPort = rhs.processes.map(lowestPort(in:)).min() ?? Int.max
                if lhsPort != rhsPort { return lhsPort < rhsPort }
                if lhs.isApplication != rhs.isApplication { return lhs.isApplication }
            case .name:
                if lhs.isApplication != rhs.isApplication { return lhs.isApplication }
                let order = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if order != .orderedSame { return order == .orderedAscending }
            case .pid:
                if lhs.isApplication != rhs.isApplication { return lhs.isApplication }
                let lhsMin = lhs.processes.map(\.pid).min() ?? Int32.max
                let rhsMin = rhs.processes.map(\.pid).min() ?? Int32.max
                if lhsMin != rhsMin { return lhsMin < rhsMin }
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private static func lowestPort(in entry: ProcessEntry) -> Int {
        if let listen = entry.listeningPorts.min() { return listen }
        return entry.sockets.compactMap { $0.localPort > 0 ? $0.localPort : nil }.min() ?? Int.max
    }
}
