import Darwin
import Foundation
import os
import Testing
@testable import Tinycast

struct ProcessMonitorTests {
    @Test func parsesProcArgs2BufferWithQuotedSpacesAndStopsAtArgc() throws {
        var bytes: [UInt8] = []
        var argc: Int32 = 3
        withUnsafeBytes(of: &argc) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: "/usr/bin/python3".utf8)
        bytes.append(0)
        bytes.append(contentsOf: [0, 0, 0])
        bytes.append(contentsOf: "python3".utf8)
        bytes.append(0)
        bytes.append(contentsOf: "my script.py".utf8)
        bytes.append(0)
        bytes.append(contentsOf: "--flag=it's".utf8)
        bytes.append(0)
        // Environment variable after argc must be ignored.
        bytes.append(contentsOf: "SECRET_ENV=ignored".utf8)
        bytes.append(0)

        let parsed = ProcessCommandLineParser.parseProcArgs2(Data(bytes))
        #expect(parsed.executablePath == "/usr/bin/python3")
        #expect(parsed.commandLine == "python3 'my script.py' '--flag=it'\\''s'")
    }

    @Test func rejectsTruncatedOrInvalidProcArgs2Buffers() {
        #expect(ProcessCommandLineParser.parseProcArgs2(Data([1, 2])).commandLine == nil)
        var zeroArgc: Int32 = 0
        let zeroData = withUnsafeBytes(of: &zeroArgc) { Data($0) }
        #expect(ProcessCommandLineParser.parseProcArgs2(zeroData).commandLine == nil)
    }

    @Test func resolvesOutermostAppBundleForNestedHelpers() {
        #expect(
            ProcessCommandLineParser.outermostAppBundlePath(
                forExecutablePath:
                    "/Applications/Tinycast Dev.app/Contents/Helpers/Tinycast Dev Dictation.app/Contents/MacOS/Tinycast Dev Dictation"
            ) == "/Applications/Tinycast Dev.app")
        #expect(
            ProcessCommandLineParser.outermostAppBundlePath(
                forExecutablePath: "/Applications/Safari.app/Contents/MacOS/Safari"
            ) == "/Applications/Safari.app")
        #expect(
            ProcessCommandLineParser.outermostAppBundlePath(forExecutablePath: "/usr/libexec/logd")
                == nil)
    }

    @Test func groupsProcessesPerApplicationFiltersByCommandLineAndSumsTotals() throws {
        let processes = [
            makeProcess(
                pid: 100, name: "Safari", command: "/Applications/Safari.app/Contents/MacOS/Safari",
                appName: "Safari", bundleID: "com.apple.Safari", bundlePath: "/Applications/Safari.app",
                isRunningApp: true, cpu: 4.5, memory: 200_000_000),
            makeProcess(
                pid: 101, name: "WebContent",
                command:
                    "/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/XPCServices/com.apple.WebKit.WebContent.xpc --type=renderer",
                appName: "Safari", bundleID: "com.apple.Safari", bundlePath: "/Applications/Safari.app",
                cpu: 12.0, memory: 400_000_000),
            makeProcess(
                pid: 200, uid: 501, name: "python3", command: "python3 -m http.server 8080",
                appName: nil, bundleID: nil, bundlePath: nil, cpu: 1.0, memory: 50_000_000),
            makeProcess(
                pid: 1, uid: 0, name: "launchd", command: "/sbin/launchd",
                appName: nil, bundleID: nil, bundlePath: nil, cpu: 0.5, memory: 20_000_000)
        ]

        let all = ProcessGrouping.group(
            processes, currentUID: 501, query: "", filter: .all, sort: .cpu)
        try #require(all.count == 2)
        #expect(all[0].title == "Safari")
        #expect(all[0].processCount == 2)
        #expect(all[0].totalCPUPercent == 16.5)
        #expect(all[0].totalMemoryBytes == 600_000_000)
        #expect(all[0].processes.map(\.pid) == [101, 100])
        #expect(all[1].title == String(localized: "System & Background"))
        #expect(all[1].processCount == 2)

        let byCommand = ProcessGrouping.group(
            processes, currentUID: 501, query: "http.server 8080", filter: .all, sort: .cpu)
        try #require(byCommand.count == 1)
        #expect(byCommand[0].processes.map(\.pid) == [200])

        let appsOnly = ProcessGrouping.group(
            processes, currentUID: 501, query: "", filter: .applications, sort: .memory)
        #expect(appsOnly.map(\.title) == ["Safari"])

        let myProcesses = ProcessGrouping.group(
            processes, currentUID: 501, query: "", filter: .myProcesses, sort: .pid)
        #expect(myProcesses.flatMap(\.processes).map(\.pid) == [100, 101, 200])

        let backgroundOnly = ProcessGrouping.group(
            processes, currentUID: 501, query: "", filter: .background, sort: .pid)
        #expect(backgroundOnly.flatMap(\.processes).map(\.pid) == [1, 200])
    }

    @Test func formatsMetricsCleanly() {
        #expect(ProcessMetricsFormat.memory(512) == "512 B")
        #expect(ProcessMetricsFormat.memory(2048) == "2 KB")
        #expect(ProcessMetricsFormat.memory(52_428_800) == "50.0 MB")
        #expect(ProcessMetricsFormat.memory(1_610_612_736) == "1.50 GB")
        #expect(ProcessMetricsFormat.cpu(12.34) == "12.3%")
        #expect(ProcessMetricsFormat.cpuTime(3665) == "1h 1m")
        let now = Date(timeIntervalSince1970: 10_000)
        #expect(ProcessMetricsFormat.uptime(since: Date(timeIntervalSince1970: 6_340), now: now) == "1h 1m")
        #expect(ProcessMetricsFormat.rate(0) == "0 B/s")
        #expect(ProcessMetricsFormat.rate(2048) == "2 KB/s")
    }

    @Test func collapsibleRowsShowGroupRowWhenCollapsedAndExpandDuringSearch() throws {
        let safari1 = makeProcess(
            pid: 100, name: "Safari", command: "/Applications/Safari.app/Contents/MacOS/Safari",
            appName: "Safari", bundleID: "com.apple.Safari", bundlePath: "/Applications/Safari.app",
            isRunningApp: true, cpu: 4.5, memory: 200_000_000)
        let safari2 = makeProcess(
            pid: 101, name: "WebContent", command: "com.apple.WebKit.WebContent --type=renderer",
            appName: "Safari", bundleID: "com.apple.Safari", bundlePath: "/Applications/Safari.app",
            cpu: 12.0, memory: 400_000_000)
        let cli = makeProcess(
            pid: 200, uid: 501, name: "python3", command: "python3 -m http.server",
            appName: nil, bundleID: nil, bundlePath: nil, cpu: 1.0, memory: 50_000_000)

        let groups = ProcessGrouping.group(
            [safari1, safari2, cli], currentUID: 501, query: "", filter: .all, sort: .cpu)
        let collapsed: Set<String> = ["/Applications/Safari.app"]
        let rows = ProcessGrouping.rows(from: groups, collapsedGroupIDs: collapsed, query: "")
        try #require(rows.count == 2)
        if case .group(let group) = rows[0] {
            #expect(group.title == "Safari")
            #expect(group.processCount == 2)
        } else {
            Issue.record("Expected collapsed group row for Safari")
        }
        #expect(rows[1] == .process(cli))

        let searched = ProcessGrouping.rows(
            from: groups, collapsedGroupIDs: collapsed, query: "WebContent")
        #expect(searched.contains(.process(safari2)))
    }

    @Test func filtersProcessesByOpenAndListeningPortsAndPortNumbers() throws {
        let vite = makeProcess(
            pid: 301, uid: 501, name: "node", command: "node server.js",
            appName: nil, bundleID: nil, bundlePath: nil, cpu: 2.0, memory: 80_000_000,
            sockets: [
                ProcessSocket(
                    kind: .tcpListen, localAddress: "127.0.0.1", localPort: 5173,
                    remoteAddress: "*", remotePort: 0)
            ])
        let api = makeProcess(
            pid: 302, uid: 501, name: "python3", command: "python3 app.py",
            appName: nil, bundleID: nil, bundlePath: nil, cpu: 1.0, memory: 40_000_000,
            sockets: [
                ProcessSocket(
                    kind: .tcpListen, localAddress: "*", localPort: 3000,
                    remoteAddress: "*", remotePort: 0)
            ])
        let browser = makeProcess(
            pid: 303, uid: 501, name: "Safari", command: "/Applications/Safari.app/Contents/MacOS/Safari",
            appName: "Safari", bundleID: "com.apple.Safari", bundlePath: "/Applications/Safari.app",
            cpu: 5.0, memory: 200_000_000,
            sockets: [
                ProcessSocket(
                    kind: .tcpEstablished, localAddress: "192.168.1.10", localPort: 54_321,
                    remoteAddress: "93.184.216.34", remotePort: 443)
            ])
        let idle = makeProcess(
            pid: 304, uid: 501, name: "sleep", command: "sleep 60",
            appName: nil, bundleID: nil, bundlePath: nil, cpu: 0, memory: 1_000_000)
        let all = [vite, api, browser, idle]

        let listening = ProcessGrouping.group(
            all, currentUID: 501, query: "", filter: .listeningPorts, sort: .port)
        #expect(listening.flatMap(\.processes).map(\.pid) == [302, 301])

        let open = ProcessGrouping.group(
            all, currentUID: 501, query: "", filter: .openPorts, sort: .cpu)
        #expect(Set(open.flatMap(\.processes).map(\.pid)) == [301, 302, 303])

        #expect(
            ProcessGrouping.group(all, currentUID: 501, query: ":3000", filter: .all, sort: .cpu)
                .flatMap(\.processes).map(\.pid) == [302])
        #expect(
            ProcessGrouping.group(all, currentUID: 501, query: ":51", filter: .all, sort: .cpu)
                .flatMap(\.processes).map(\.pid) == [301])
        #expect(
            ProcessGrouping.group(all, currentUID: 501, query: "port:443", filter: .all, sort: .cpu)
                .flatMap(\.processes).map(\.pid) == [303])
        #expect(
            ProcessGrouping.group(all, currentUID: 501, query: "3000", filter: .all, sort: .cpu)
                .flatMap(\.processes).map(\.pid) == [302])
        #expect(
            ProcessGrouping.group(all, currentUID: 501, query: "port:", filter: .all, sort: .cpu)
                .flatMap(\.processes).count == 3)
    }

    @Test @MainActor func sessionPopulatesCurrentProcessAndRespectsSortOrder() async throws {
        let now = Date()
        let first = makeProcess(
            pid: 10, name: "alpha", command: "alpha --run", appName: "Alpha",
            bundleID: "com.example.alpha", bundlePath: "/Applications/Alpha.app",
            cpu: 0, memory: 100)
        let second = makeProcess(
            pid: 20, name: "beta", command: "beta --serve", appName: "Beta",
            bundleID: "com.example.beta", bundlePath: "/Applications/Beta.app",
            cpu: 25, memory: 50)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let session = ProcessMonitorSession(
            environment: .init(
                currentUID: { 501 },
                sample: { _ in
                    let call = calls.withLock { state -> Int in
                        state += 1
                        return state
                    }
                    let entries = call == 1 ? [first] : [first, second]
                    return ProcessSampleSnapshot(
                        wallTimeTicks: UInt64(call * 1000), entries: entries, cpuTicksByPID: [:],
                        diskIOByPID: [:], identitiesByPID: [:])
                },
                inspect: { pid in
                    ProcessInspection(
                        pid: pid, workingDirectory: "/tmp/work",
                        sockets: [
                            ProcessSocket(
                                kind: .tcpListen, localAddress: "127.0.0.1", localPort: 3000,
                                remoteAddress: "*", remotePort: 0)
                        ])
                }))

        session.refresh(measureCPU: false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(session.processes.map(\.pid) == [10])
        #expect(session.loadState == .ready)
        #expect(now <= (session.lastUpdated ?? now))

        session.inspectIfNeeded(pid: 10)
        try await Task.sleep(for: .milliseconds(20))
        #expect(session.inspectedProcess?.workingDirectory == "/tmp/work")
        #expect(session.inspectedProcess?.sockets.first?.localPort == 3000)

        session.toggleGroupCollapsed("/Applications/Alpha.app")
        #expect(session.collapsedGroupIDs.contains("/Applications/Alpha.app"))
        session.expandAllGroups()
        #expect(session.collapsedGroupIDs.isEmpty)
    }

    @Test @MainActor func liveSamplerReadsCurrentTinycastProcessWithCommandLine() async throws {
        let apps = ProcessSampler.runningAppsByPID()
        let snapshot = await ProcessSampler.capture(runningApps: apps, previous: nil)
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let current = try #require(snapshot.entries.first { $0.pid == selfPID })
        #expect(!current.commandLine.isEmpty)
        #expect(current.memoryBytes > 0)
        #expect(current.threadCount > 0)
        let inspection = await ProcessSampler.inspect(pid: selfPID)
        #expect(inspection.pid == selfPID)
        #expect(inspection.workingDirectory != nil)
    }

    @Test @MainActor func liveSamplerCapturesBoundListeningPortOnCurrentProcess() async throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        try #require(fd >= 0)
        defer { Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        try #require(bound == 0)
        try #require(Darwin.listen(fd, 1) == 0)

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let gotName = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &addrLen)
            }
        }
        try #require(gotName == 0)
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        try #require(port > 0)

        let apps = ProcessSampler.runningAppsByPID()
        let snapshot = await ProcessSampler.capture(runningApps: apps, previous: nil)
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let current = try #require(snapshot.entries.first { $0.pid == selfPID })
        #expect(current.listeningPorts.contains(port))

        let inspection = await ProcessSampler.inspect(pid: selfPID)
        #expect(inspection.sockets.contains { $0.kind == .tcpListen && $0.localPort == port })
    }

    @Test func flatProcessesSortAcrossGroupsByCPU() {
        let lowApp = makeProcess(
            pid: 10, name: "Safari", command: "/Applications/Safari.app/Contents/MacOS/Safari",
            appName: "Safari", bundleID: "com.apple.Safari", bundlePath: "/Applications/Safari.app",
            cpu: 5, memory: 100)
        let highBg = makeProcess(
            pid: 20, name: "clang", command: "/usr/bin/clang", appName: nil, bundleID: nil,
            bundlePath: nil, cpu: 85, memory: 100)
        let midApp = makeProcess(
            pid: 30, name: "Xcode", command: "/Applications/Xcode.app/Contents/MacOS/Xcode",
            appName: "Xcode", bundleID: "com.apple.dt.Xcode", bundlePath: "/Applications/Xcode.app",
            cpu: 40, memory: 100)

        let flat = ProcessGrouping.flatProcesses(
            [lowApp, highBg, midApp], currentUID: 501, query: "", filter: .all, sort: .cpu)
        #expect(flat.map(\.pid) == [20, 30, 10])
    }

    @Test @MainActor func sessionAppliesPollingGroupingAndCollapseDefaults() {
        let entry1 = makeProcess(
            pid: 10, name: "Safari", command: "/Applications/Safari.app/Contents/MacOS/Safari",
            appName: "Safari", bundleID: "com.apple.Safari", bundlePath: "/Applications/Safari.app",
            cpu: 10, memory: 100)
        let entry2 = makeProcess(
            pid: 20, name: "node", command: "/usr/local/bin/node", appName: nil, bundleID: nil,
            bundlePath: nil, cpu: 50, memory: 200)
        let snapshot = ProcessSampleSnapshot(
            wallTimeTicks: 1, entries: [entry1, entry2], cpuTicksByPID: [:], diskIOByPID: [:],
            identitiesByPID: [:])
        let session = ProcessMonitorSession(
            environment: .init(
                currentUID: { 501 },
                sample: { _ in snapshot },
                inspect: { pid in ProcessInspection(pid: pid, workingDirectory: nil, sockets: []) }
            ))

        session.open(
            pollIntervalSeconds: 5, isGrouped: false, collapseGroupsByDefault: true,
            defaultSort: .memory)
        #expect(session.pollIntervalSeconds == 5)
        #expect(!session.isGrouped)
        #expect(session.sortOrder == ProcessMonitorSort.memory)

        session.updatePollInterval(99)
        #expect(
            session.pollIntervalSeconds
                == ProcessMonitorConfiguration.pollIntervalSecondsRange.upperBound)
        session.updatePollInterval(0)
        #expect(
            session.pollIntervalSeconds
                == ProcessMonitorConfiguration.pollIntervalSecondsRange.lowerBound)

        session.toggleGrouping()
        #expect(session.isGrouped)
        session.stop()
    }

    private func makeProcess(
        pid: Int32, ppid: Int32 = 1, uid: UInt32 = 501, name: String, command: String,
        appName: String?, bundleID: String?, bundlePath: String?, isRunningApp: Bool = false,
        cpu: Double, memory: UInt64, sockets: [ProcessSocket] = []
    ) -> ProcessEntry {
        ProcessEntry(
            pid: pid, ppid: ppid, uid: uid, user: uid == 0 ? "root" : "user", name: name,
            executablePath: "/usr/bin/\(name)", commandLine: command, appName: appName,
            appBundleID: bundleID, appBundlePath: bundlePath, appIconStamp: 0,
            isRunningApp: isRunningApp, cpuPercent: cpu, cpuTimeSeconds: 1.0, memoryBytes: memory,
            residentBytes: memory, threadCount: 2, state: .running, architecture: .arm64,
            isTranslated: false, startDate: nil, sockets: sockets)
    }
}
