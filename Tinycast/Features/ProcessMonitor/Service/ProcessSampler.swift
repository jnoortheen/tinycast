import AppKit
import Darwin

struct ProcessSampleSnapshot: Sendable {
    struct CachedIdentity: Sendable {
        let startSec: UInt64
        let startUsec: UInt64
        let executablePath: String
        let commandLine: String
    }

    let wallTimeTicks: UInt64
    let entries: [ProcessEntry]
    let cpuTicksByPID: [Int32: UInt64]
    let diskIOByPID: [Int32: (read: UInt64, write: UInt64)]
    let identitiesByPID: [Int32: CachedIdentity]
}

enum ProcessSampler {
    struct RunningAppSnapshot: Sendable {
        let pid: Int32
        let name: String?
        let bundleID: String?
        let bundlePath: String?
        let iconStamp: Int
        let isRegular: Bool
        let isX86_64: Bool
    }

    private struct RawProcess {
        let pid: Int32
        let ppid: Int32
        let uid: UInt32
        let startSec: UInt64
        let startUsec: UInt64
        let comm: String
        let executablePath: String
        let commandLine: String
        let cpuTicks: UInt64
        let memoryBytes: UInt64
        let residentBytes: UInt64
        let diskReadBytes: UInt64
        let diskWriteBytes: UInt64
        let idleWakeups: UInt64
        let pageIns: Int
        let threadCount: Int
        let state: ProcessEntry.State
        let isTranslated: Bool
        let startDate: Date?
        let sockets: [ProcessSocket]
        var appName: String?
        var appBundleID: String?
        var appBundlePath: String?
        var appIconStamp: Int
        var isRunningApp: Bool
        var isX86_64: Bool
    }

    @MainActor
    static func runningAppsByPID() -> [Int32: RunningAppSnapshot] {
        var result: [Int32: RunningAppSnapshot] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard pid > 0 else { continue }
            let bundleURL = app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL
            let bundlePath = bundleURL?.path
            let iconStamp = bundleURL.map(FileIconStamp.value(for:)) ?? 0
            result[pid] = RunningAppSnapshot(
                pid: pid,
                name: app.localizedName,
                bundleID: app.bundleIdentifier,
                bundlePath: bundlePath,
                iconStamp: iconStamp,
                isRegular: app.activationPolicy == .regular,
                isX86_64: app.executableArchitecture == NSBundleExecutableArchitectureX86_64)
        }
        return result
    }

    @concurrent
    static func capture(
        runningApps: [Int32: RunningAppSnapshot], previous: ProcessSampleSnapshot?
    ) async -> ProcessSampleSnapshot {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticksToSeconds =
            timebase.denom == 0
            ? 1e-9 : (Double(timebase.numer) / Double(timebase.denom)) / 1_000_000_000.0

        var appsByBundlePath: [String: RunningAppSnapshot] = [:]
        for app in runningApps.values {
            if let path = app.bundlePath {
                if appsByBundlePath[path] == nil || app.isRegular {
                    appsByBundlePath[path] = app
                }
            }
        }

        let nowTicks = mach_absolute_time()
        let wallDeltaTicks =
            previous.map { nowTicks > $0.wallTimeTicks ? nowTicks - $0.wallTimeTicks : 0 } ?? 0
        let wallDeltaSeconds = Double(wallDeltaTicks) * ticksToSeconds

        let pids = listAllPIDs()
        let callerUID = getuid()
        var fdScratch: [proc_fdinfo] = []
        var userCache: [UInt32: String] = [:]
        var rawByPID: [Int32: RawProcess] = [:]
        rawByPID.reserveCapacity(pids.count)

        for pid in pids where pid > 0 {
            guard
                var raw = readRawProcess(
                    pid: pid, callerUID: callerUID, fdScratch: &fdScratch,
                    runningApps: runningApps, appsByBundlePath: appsByBundlePath,
                    previousIdentities: previous?.identitiesByPID ?? [:])
            else { continue }
            if let directApp = runningApps[pid], let bundlePath = directApp.bundlePath,
                let outer = ProcessCommandLineParser.outermostAppBundlePath(forExecutablePath: raw.executablePath),
                outer != bundlePath, let outerApp = appsByBundlePath[outer]
            {
                raw.appName = outerApp.name ?? raw.appName
                raw.appBundleID = outerApp.bundleID ?? raw.appBundleID
                raw.appBundlePath = outer
                raw.appIconStamp = outerApp.iconStamp
            }
            rawByPID[pid] = raw
        }

        // Propagate parent app metadata down to CLI children and XPC helpers without `.app` paths.
        var orderedPIDs = Array(rawByPID.keys)
        orderedPIDs.sort()
        var resolvedApp: [Int32: (name: String?, bundleID: String?, bundlePath: String?, stamp: Int)] = [:]
        for pid in orderedPIDs {
            resolvedApp[pid] = inheritApp(pid: pid, rawByPID: rawByPID)
        }

        var entries: [ProcessEntry] = []
        var cpuTicksByPID: [Int32: UInt64] = [:]
        var diskIOByPID: [Int32: (read: UInt64, write: UInt64)] = [:]
        var identitiesByPID: [Int32: ProcessSampleSnapshot.CachedIdentity] = [:]
        entries.reserveCapacity(orderedPIDs.count)
        cpuTicksByPID.reserveCapacity(orderedPIDs.count)
        diskIOByPID.reserveCapacity(orderedPIDs.count)
        identitiesByPID.reserveCapacity(orderedPIDs.count)

        for pid in orderedPIDs {
            guard let raw = rawByPID[pid] else { continue }
            cpuTicksByPID[pid] = raw.cpuTicks
            diskIOByPID[pid] = (raw.diskReadBytes, raw.diskWriteBytes)
            identitiesByPID[pid] = ProcessSampleSnapshot.CachedIdentity(
                startSec: raw.startSec, startUsec: raw.startUsec,
                executablePath: raw.executablePath, commandLine: raw.commandLine)

            let cpuPercent: Double
            if wallDeltaTicks > 0, let prevTicks = previous?.cpuTicksByPID[pid], raw.cpuTicks >= prevTicks {
                cpuPercent = Double(raw.cpuTicks - prevTicks) / Double(wallDeltaTicks) * 100.0
            } else {
                cpuPercent = 0
            }

            let diskReadRate: Double
            let diskWriteRate: Double
            if wallDeltaSeconds > 0, let prevDisk = previous?.diskIOByPID[pid] {
                diskReadRate =
                    raw.diskReadBytes >= prevDisk.read
                    ? Double(raw.diskReadBytes - prevDisk.read) / wallDeltaSeconds : 0
                diskWriteRate =
                    raw.diskWriteBytes >= prevDisk.write
                    ? Double(raw.diskWriteBytes - prevDisk.write) / wallDeltaSeconds : 0
            } else {
                diskReadRate = 0
                diskWriteRate = 0
            }

            let cpuSeconds = Double(raw.cpuTicks) * ticksToSeconds
            let userName: String
            if let cached = userCache[raw.uid] {
                userName = cached
            } else {
                let resolved = resolveUsername(uid: raw.uid)
                userCache[raw.uid] = resolved
                userName = resolved
            }
            let appInfo = resolvedApp[pid]
            let arch = resolvedArchitecture(isTranslated: raw.isTranslated, isX86_64: raw.isX86_64)
            let displayName = resolvedDisplayName(raw: raw, runningApp: runningApps[pid])

            entries.append(
                ProcessEntry(
                    pid: pid, ppid: raw.ppid, uid: raw.uid, user: userName, name: displayName,
                    executablePath: raw.executablePath, commandLine: raw.commandLine,
                    appName: appInfo?.name, appBundleID: appInfo?.bundleID,
                    appBundlePath: appInfo?.bundlePath, appIconStamp: appInfo?.stamp ?? 0,
                    isRunningApp: raw.isRunningApp, cpuPercent: cpuPercent,
                    cpuTimeSeconds: cpuSeconds, memoryBytes: raw.memoryBytes,
                    residentBytes: raw.residentBytes, diskReadBytes: raw.diskReadBytes,
                    diskWriteBytes: raw.diskWriteBytes, diskReadBytesPerSec: diskReadRate,
                    diskWriteBytesPerSec: diskWriteRate, idleWakeups: raw.idleWakeups,
                    pageIns: raw.pageIns, threadCount: raw.threadCount, state: raw.state,
                    architecture: arch, isTranslated: raw.isTranslated, startDate: raw.startDate,
                    sockets: raw.sockets))
        }

        return ProcessSampleSnapshot(
            wallTimeTicks: nowTicks, entries: entries, cpuTicksByPID: cpuTicksByPID,
            diskIOByPID: diskIOByPID, identitiesByPID: identitiesByPID)
    }

    @concurrent
    static func inspect(pid: Int32) async -> ProcessInspection {
        let cwd = readWorkingDirectory(pid: pid)
        var fdScratch: [proc_fdinfo] = []
        let sockets = readSockets(pid: pid, scratch: &fdScratch)
        return ProcessInspection(pid: pid, workingDirectory: cwd, sockets: sockets)
    }

    private static func listAllPIDs() -> [pid_t] {
        let initialBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard initialBytes > 0 else { return [] }
        let capacity = Int(initialBytes) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let bufferSize = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let actualBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, bufferSize)
        guard actualBytes > 0 else { return [] }
        let count = min(pids.count, Int(actualBytes) / MemoryLayout<pid_t>.stride)
        return Array(pids.prefix(count))
    }

    private static func readRawProcess(
        pid: pid_t, callerUID: UInt32, fdScratch: inout [proc_fdinfo],
        runningApps: [Int32: RunningAppSnapshot],
        appsByBundlePath: [String: RunningAppSnapshot],
        previousIdentities: [Int32: ProcessSampleSnapshot.CachedIdentity]
    ) -> RawProcess? {
        var bsd = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) == bsdSize else { return nil }

        let comm = withUnsafeBytes(of: bsd.pbi_comm) { raw -> String in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let bsdName = withUnsafeBytes(of: bsd.pbi_name) { raw -> String in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }

        var taskInfo = proc_taskinfo()
        let taskSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let hasTask = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskSize) == taskSize

        var rusage = rusage_info_v4()
        let hasRusage = withUnsafeMutablePointer(to: &rusage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { opaque in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, opaque) == 0
            }
        }

        let shortName = bsdName.isEmpty ? (comm.isEmpty ? "pid \(pid)" : comm) : bsdName
        let executablePath: String
        let commandLine: String
        if let cached = previousIdentities[pid],
            cached.startSec == bsd.pbi_start_tvsec, cached.startUsec == bsd.pbi_start_tvusec
        {
            executablePath = cached.executablePath
            commandLine = cached.commandLine
        } else {
            let execFromPath = readExecutablePath(pid: pid)
            let procArgs = readCommandLine(pid: pid)
            executablePath = execFromPath ?? procArgs.executablePath ?? ""
            commandLine =
                procArgs.commandLine
                ?? ProcessCommandLineParser.fallbackCommandLine(
                    executablePath: executablePath, name: shortName)
        }

        let residentBytes = hasTask ? taskInfo.pti_resident_size : 0
        let memoryBytes = hasRusage ? rusage.ri_phys_footprint : residentBytes
        let diskReadBytes = hasRusage ? rusage.ri_diskio_bytesread : 0
        let diskWriteBytes = hasRusage ? rusage.ri_diskio_byteswritten : 0
        let idleWakeups = hasRusage ? rusage.ri_pkg_idle_wkups : 0
        let cpuTicks: UInt64
        if hasRusage {
            cpuTicks = rusage.ri_user_time &+ rusage.ri_system_time
        } else if hasTask {
            cpuTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
        } else {
            cpuTicks = 0
        }

        let startDate: Date? =
            bsd.pbi_start_tvsec > 0
            ? Date(
                timeIntervalSince1970: TimeInterval(bsd.pbi_start_tvsec)
                    + TimeInterval(bsd.pbi_start_tvusec) / 1_000_000.0)
            : nil

        let runningApp = runningApps[pid]
        let outerBundle = ProcessCommandLineParser.outermostAppBundlePath(forExecutablePath: executablePath)
        let bundleApp = outerBundle.flatMap { appsByBundlePath[$0] }
        let appBundlePath = outerBundle ?? runningApp?.bundlePath
        let appName = bundleApp?.name ?? runningApp?.name
        let appBundleID = bundleApp?.bundleID ?? runningApp?.bundleID
        let appIconStamp = bundleApp?.iconStamp ?? runningApp?.iconStamp ?? 0
        let sockets =
            (bsd.pbi_uid == callerUID || callerUID == 0)
            ? readSockets(pid: pid, scratch: &fdScratch) : []

        return RawProcess(
            pid: pid,
            ppid: Int32(bsd.pbi_ppid),
            uid: bsd.pbi_uid,
            startSec: bsd.pbi_start_tvsec,
            startUsec: bsd.pbi_start_tvusec,
            comm: shortName,
            executablePath: executablePath,
            commandLine: commandLine,
            cpuTicks: cpuTicks,
            memoryBytes: memoryBytes,
            residentBytes: residentBytes,
            diskReadBytes: diskReadBytes,
            diskWriteBytes: diskWriteBytes,
            idleWakeups: idleWakeups,
            pageIns: hasTask ? Int(taskInfo.pti_pageins) : 0,
            threadCount: hasTask ? Int(taskInfo.pti_threadnum) : 0,
            state: mapState(bsd.pbi_status),
            isTranslated: (bsd.pbi_flags & UInt32(P_TRANSLATED)) != 0,
            startDate: startDate,
            sockets: sockets,
            appName: appName,
            appBundleID: appBundleID,
            appBundlePath: appBundlePath,
            appIconStamp: appIconStamp,
            isRunningApp: runningApp != nil,
            isX86_64: runningApp?.isX86_64 ?? false)
    }

    private static func readWorkingDirectory(pid: pid_t) -> String? {
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size) == size else {
            return nil
        }
        let path = withUnsafeBytes(of: vnodeInfo.pvi_cdir.vip_path) { raw -> String in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    private static func readSockets(pid: pid_t, scratch: inout [proc_fdinfo]) -> [ProcessSocket] {
        let initialBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard initialBytes > 0 else { return [] }
        let fdStride = MemoryLayout<proc_fdinfo>.stride
        let countGuess = Int(initialBytes) / fdStride + 16
        if scratch.count < countGuess {
            scratch = [proc_fdinfo](repeating: proc_fdinfo(), count: countGuess)
        }
        let bufferSize = Int32(scratch.count * fdStride)
        let actualBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &scratch, bufferSize)
        guard actualBytes > 0 else { return [] }

        let fdCount = min(scratch.count, Int(actualBytes) / fdStride)
        var sockets: [ProcessSocket] = []
        var seen: Set<String> = []
        let socketInfoSize = Int32(MemoryLayout<socket_fdinfo>.size)

        for fd in scratch.prefix(fdCount) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, socketInfoSize) == socketInfoSize
            else { continue }
            guard let parsed = parseSocket(info.psi) else { continue }
            if seen.insert(parsed.id).inserted { sockets.append(parsed) }
        }

        return sockets.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return kindRank(lhs.kind) < kindRank(rhs.kind) }
            if lhs.localPort != rhs.localPort { return lhs.localPort < rhs.localPort }
            return lhs.remotePort < rhs.remotePort
        }
    }

    private static func kindRank(_ kind: ProcessSocket.Kind) -> Int {
        switch kind {
        case .tcpListen: 0
        case .tcpEstablished: 1
        case .udp: 2
        }
    }

    private static func parseSocket(_ psi: socket_info) -> ProcessSocket? {
        switch psi.soi_kind {
        case Int32(SOCKINFO_TCP):
            let tcp = psi.soi_proto.pri_tcp
            let state = tcp.tcpsi_state
            guard state == TSI_S_LISTEN || state == TSI_S_ESTABLISHED else { return nil }
            let kind: ProcessSocket.Kind = state == TSI_S_LISTEN ? .tcpListen : .tcpEstablished
            return makeIPSocket(kind: kind, ini: tcp.tcpsi_ini)
        case Int32(SOCKINFO_IN):
            let ini = psi.soi_proto.pri_in
            let localPort = hostPort(ini.insi_lport)
            guard localPort > 0 else { return nil }
            return makeIPSocket(kind: .udp, ini: ini)
        default:
            return nil
        }
    }

    private static func makeIPSocket(kind: ProcessSocket.Kind, ini: in_sockinfo) -> ProcessSocket? {
        let localPort = hostPort(ini.insi_lport)
        let remotePort = hostPort(ini.insi_fport)
        guard localPort > 0 || remotePort > 0 else { return nil }
        let localAddr = formatAddress(vflag: ini.insi_vflag, addr4: ini.insi_laddr.ina_46.i46a_addr4, addr6: ini.insi_laddr.ina_6)
        let remoteAddr = formatAddress(vflag: ini.insi_vflag, addr4: ini.insi_faddr.ina_46.i46a_addr4, addr6: ini.insi_faddr.ina_6)
        return ProcessSocket(
            kind: kind,
            localAddress: localAddr,
            localPort: localPort,
            remoteAddress: remoteAddr,
            remotePort: remotePort)
    }

    private static func hostPort(_ raw: Int32) -> Int {
        Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: raw)))
    }

    private static func formatAddress(vflag: UInt8, addr4: in_addr, addr6: in6_addr) -> String {
        if (vflag & UInt8(INI_IPV4)) != 0 {
            var copy = addr4
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if inet_ntop(AF_INET, &copy, &buf, socklen_t(buf.count)) != nil {
                let text = String(decoding: buf.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
                return text == "0.0.0.0" ? "*" : text
            }
        }
        if (vflag & UInt8(INI_IPV6)) != 0 {
            var copy = addr6
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            if inet_ntop(AF_INET6, &copy, &buf, socklen_t(buf.count)) != nil {
                let text = String(decoding: buf.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
                return text == "::" ? "*" : text
            }
        }
        return "*"
    }

    private static func readExecutablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map(UInt8.init), as: UTF8.self)
    }

    private static func readCommandLine(pid: pid_t) -> (executablePath: String?, commandLine: String?) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return (nil, nil) }
        var data = Data(count: size)
        let ok = data.withUnsafeMutableBytes { raw in
            sysctl(&mib, 3, raw.baseAddress, &size, nil, 0) == 0
        }
        guard ok, size > 0 else { return (nil, nil) }
        return ProcessCommandLineParser.parseProcArgs2(data.prefix(size))
    }

    private static func inheritApp(
        pid: Int32, rawByPID: [Int32: RawProcess]
    ) -> (name: String?, bundleID: String?, bundlePath: String?, stamp: Int) {
        var cursor: Int32 = pid
        var visited: Set<Int32> = []
        for _ in 0..<16 {
            guard cursor > 1, visited.insert(cursor).inserted, let current = rawByPID[cursor] else {
                break
            }
            if current.appBundlePath != nil || current.appBundleID != nil || current.appName != nil {
                return (current.appName, current.appBundleID, current.appBundlePath, current.appIconStamp)
            }
            cursor = current.ppid
        }
        return (nil, nil, nil, 0)
    }

    private static func resolvedDisplayName(raw: RawProcess, runningApp: RunningAppSnapshot?) -> String {
        if let appName = runningApp?.name, !appName.isEmpty { return appName }
        if !raw.executablePath.isEmpty {
            let last = (raw.executablePath as NSString).lastPathComponent
            if !last.isEmpty { return last }
        }
        return raw.comm
    }

    private static func resolvedArchitecture(
        isTranslated: Bool, isX86_64: Bool
    ) -> ProcessEntry.Architecture {
        if isTranslated || isX86_64 { return .x86_64 }
        #if arch(arm64)
        return .arm64
        #elseif arch(x86_64)
        return .x86_64
        #else
        return .unknown
        #endif
    }

    private static func mapState(_ status: UInt32) -> ProcessEntry.State {
        switch Int32(status) {
        case SIDL: .idle
        case SRUN: .running
        case SSLEEP: .sleeping
        case SSTOP: .stopped
        case SZOMB: .zombie
        default: .unknown
        }
    }

    private static func resolveUsername(uid: UInt32) -> String {
        if let pw = getpwuid(uid_t(uid)), let name = pw.pointee.pw_name {
            return String(cString: name)
        }
        return String(uid)
    }
}
