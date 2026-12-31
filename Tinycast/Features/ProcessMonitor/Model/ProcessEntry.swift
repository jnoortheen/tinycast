import Foundation

enum ProcessMonitorConfiguration {
    static let pollIntervalSecondsRange = 1...30
    static let defaultPollIntervalSeconds = 2
}

struct ProcessEntry: Identifiable, Equatable, Sendable {
    enum State: String, Sendable, Equatable {
        case running
        case sleeping
        case idle
        case stopped
        case zombie
        case unknown

        var label: String {
            switch self {
            case .running: String(localized: "Running")
            case .sleeping: String(localized: "Sleeping")
            case .idle: String(localized: "Idle")
            case .stopped: String(localized: "Stopped")
            case .zombie: String(localized: "Zombie")
            case .unknown: String(localized: "Unknown")
            }
        }
    }

    enum Architecture: String, Sendable, Equatable {
        case arm64
        case x86_64
        case unknown

        var label: String {
            switch self {
            case .arm64: "Apple Silicon (arm64)"
            case .x86_64: "Intel (x86_64)"
            case .unknown: String(localized: "Unknown")
            }
        }
    }

    var id: String { String(pid) }
    let pid: Int32
    let ppid: Int32
    let uid: UInt32
    let user: String
    let name: String
    let executablePath: String
    let commandLine: String
    let appName: String?
    let appBundleID: String?
    let appBundlePath: String?
    let appIconStamp: Int
    let isRunningApp: Bool
    let cpuPercent: Double
    let cpuTimeSeconds: Double
    let memoryBytes: UInt64
    let residentBytes: UInt64
    let diskReadBytes: UInt64
    let diskWriteBytes: UInt64
    let diskReadBytesPerSec: Double
    let diskWriteBytesPerSec: Double
    let idleWakeups: UInt64
    let pageIns: Int
    let threadCount: Int
    let state: State
    let architecture: Architecture
    let isTranslated: Bool
    let startDate: Date?
    let sockets: [ProcessSocket]

    init(
        pid: Int32, ppid: Int32, uid: UInt32, user: String, name: String, executablePath: String,
        commandLine: String, appName: String?, appBundleID: String?, appBundlePath: String?,
        appIconStamp: Int, isRunningApp: Bool, cpuPercent: Double, cpuTimeSeconds: Double,
        memoryBytes: UInt64, residentBytes: UInt64, diskReadBytes: UInt64 = 0,
        diskWriteBytes: UInt64 = 0, diskReadBytesPerSec: Double = 0,
        diskWriteBytesPerSec: Double = 0, idleWakeups: UInt64 = 0, pageIns: Int = 0,
        threadCount: Int, state: State, architecture: Architecture, isTranslated: Bool,
        startDate: Date?, sockets: [ProcessSocket] = []
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.user = user
        self.name = name
        self.executablePath = executablePath
        self.commandLine = commandLine
        self.appName = appName
        self.appBundleID = appBundleID
        self.appBundlePath = appBundlePath
        self.appIconStamp = appIconStamp
        self.isRunningApp = isRunningApp
        self.cpuPercent = cpuPercent
        self.cpuTimeSeconds = cpuTimeSeconds
        self.memoryBytes = memoryBytes
        self.residentBytes = residentBytes
        self.diskReadBytes = diskReadBytes
        self.diskWriteBytes = diskWriteBytes
        self.diskReadBytesPerSec = diskReadBytesPerSec
        self.diskWriteBytesPerSec = diskWriteBytesPerSec
        self.idleWakeups = idleWakeups
        self.pageIns = pageIns
        self.threadCount = threadCount
        self.state = state
        self.architecture = architecture
        self.isTranslated = isTranslated
        self.startDate = startDate
        self.sockets = sockets
    }

    var isApplicationProcess: Bool {
        appBundlePath != nil || appBundleID != nil || appName != nil
    }

    var listeningPorts: [Int] {
        var seen: Set<Int> = []
        return sockets.compactMap { socket -> Int? in
            guard socket.kind == .tcpListen, socket.localPort > 0 else { return nil }
            return seen.insert(socket.localPort).inserted ? socket.localPort : nil
        }
    }
}

struct ProcessSocket: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable, Equatable {
        case tcpListen
        case tcpEstablished
        case udp

        var badge: String {
            switch self {
            case .tcpListen: String(localized: "Listen")
            case .tcpEstablished: String(localized: "Established")
            case .udp: "UDP"
            }
        }
    }

    var id: String { "\(kind.rawValue):\(localAddress):\(localPort):\(remoteAddress):\(remotePort)" }
    let kind: Kind
    let localAddress: String
    let localPort: Int
    let remoteAddress: String
    let remotePort: Int
}

struct ProcessInspection: Equatable, Sendable {
    let pid: Int32
    let workingDirectory: String?
    let sockets: [ProcessSocket]
}

enum ProcessMonitorRow: Identifiable, Equatable, Sendable {
    case group(ProcessAppGroup)
    case process(ProcessEntry)

    var id: String {
        switch self {
        case .group(let group): "group:\(group.id)"
        case .process(let entry): entry.id
        }
    }
}

struct ProcessAppGroup: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let bundleID: String?
    let appBundlePath: String?
    let iconStamp: Int
    let isApplication: Bool
    let totalCPUPercent: Double
    let totalMemoryBytes: UInt64
    let processCount: Int
    let processes: [ProcessEntry]
}

enum ProcessMonitorFilter: String, CaseIterable, Codable, Identifiable, Sendable {
    case all
    case applications
    case myProcesses
    case listeningPorts
    case openPorts
    case background

    var id: Self { self }

    var title: String {
        switch self {
        case .all: String(localized: "All Processes")
        case .applications: String(localized: "Applications")
        case .myProcesses: String(localized: "My Processes")
        case .listeningPorts: String(localized: "Listening Ports")
        case .openPorts: String(localized: "Open Ports")
        case .background: String(localized: "System & Background")
        }
    }

    var systemImage: String {
        switch self {
        case .all: "waveform.path.ecg"
        case .applications: "macwindow"
        case .myProcesses: "person"
        case .listeningPorts: "antenna.radiowaves.left.and.right"
        case .openPorts: "network"
        case .background: "gearshape.2"
        }
    }

    var emptyMessage: String {
        switch self {
        case .all: String(localized: "No matching processes")
        case .applications: String(localized: "No matching application processes")
        case .myProcesses: String(localized: "No matching user processes")
        case .listeningPorts: String(localized: "No processes listening on ports")
        case .openPorts: String(localized: "No processes with open ports")
        case .background: String(localized: "No matching background processes")
        }
    }
}

enum ProcessMonitorSort: String, CaseIterable, Codable, Identifiable, Sendable {
    case cpu
    case memory
    case port
    case name
    case pid

    var id: Self { self }

    var title: String {
        switch self {
        case .cpu: String(localized: "CPU Usage")
        case .memory: String(localized: "Memory Usage")
        case .port: String(localized: "Port")
        case .name: String(localized: "Process Name")
        case .pid: String(localized: "PID")
        }
    }

    var systemImage: String {
        switch self {
        case .cpu: "waveform.path.ecg"
        case .memory: "memorychip"
        case .port: "network"
        case .name: "textformat"
        case .pid: "number"
        }
    }
}

enum ProcessMetricsFormat {
    static func memory(_ bytes: UInt64) -> String {
        let kib: Double = 1024
        let mib = kib * 1024
        let gib = mib * 1024
        let value = Double(bytes)
        if value >= gib {
            return String(format: "%.2f GB", value / gib)
        }
        if value >= mib {
            let megabytes = value / mib
            return megabytes >= 100
                ? String(format: "%.0f MB", megabytes)
                : String(format: "%.1f MB", megabytes)
        }
        if value >= kib {
            return String(format: "%.0f KB", value / kib)
        }
        return "\(bytes) B"
    }

    static func cpu(_ percent: Double) -> String {
        String(format: "%.1f%%", max(0, percent))
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let clamped = max(0, bytesPerSecond)
        guard clamped >= 1 else { return "0 B/s" }
        return "\(memory(UInt64(clamped.rounded())))/s"
    }

    static func cpuTime(_ seconds: Double) -> String {
        let total = max(0, seconds)
        if total < 60 { return String(format: "%.1fs", total) }
        let whole = Int(total)
        let hours = whole / 3600
        let minutes = (whole % 3600) / 60
        let secs = whole % 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m \(secs)s"
    }

    static func uptime(since startDate: Date?, now: Date) -> String? {
        guard let startDate else { return nil }
        let elapsed = max(0, Int(now.timeIntervalSince(startDate)))
        let days = elapsed / 86_400
        let hours = (elapsed % 86_400) / 3_600
        let minutes = (elapsed % 3_600) / 60
        let seconds = elapsed % 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m \(seconds)s" }
        return "\(seconds)s"
    }
}
