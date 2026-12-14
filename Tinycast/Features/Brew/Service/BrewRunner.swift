import Foundation

enum BrewRunnerError: LocalizedError, Sendable, Equatable {
    case notInstalled
    case invalidPackage(String)
    case launchFailed(String)
    case commandFailed(status: Int32, message: String?)

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return String(localized: "Homebrew is not installed.")
        case .invalidPackage(let name):
            return String(localized: "Invalid package name “\(name)”.")
        case .launchFailed(let detail):
            return detail
        case .commandFailed(let status, let message):
            if let message, !message.isEmpty { return message }
            return String(localized: "brew exited with status \(status).")
        }
    }
}

enum BrewRunner {
    private nonisolated static let queue = DispatchQueue(
        label: "com.tinycast.brew-runner", qos: .userInitiated, attributes: .concurrent)

    nonisolated static func fetchInstalled(brewURL: URL) async throws -> [BrewPackage] {
        let data = try await runJSON(
            brewURL: brewURL, arguments: ["info", "--installed", "--json=v2"], autoUpdate: false)
        return try BrewInfoDecoder.decodeInfo(data)
    }

    nonisolated static func fetchOutdated(brewURL: URL) async throws -> [BrewOutdatedEntry] {
        let data = try await runJSON(
            brewURL: brewURL, arguments: ["outdated", "--json=v2"], autoUpdate: true)
        return try BrewInfoDecoder.decodeOutdated(data)
    }

    nonisolated static func fetchInfo(
        for name: String, kind: BrewPackageKind, brewURL: URL
    ) async throws -> BrewPackage? {
        guard BrewCommandLine.isValidPackageToken(name) else {
            throw BrewRunnerError.invalidPackage(name)
        }
        let kindFlag = kind == .cask ? "--cask" : "--formula"
        let data = try await runJSON(
            brewURL: brewURL, arguments: ["info", "--json=v2", kindFlag, name], autoUpdate: false)
        return try BrewInfoDecoder.decodeInfo(data).first
    }

    nonisolated static func runSimple(_ action: BrewActionKind, brewURL: URL) async throws {
        let arguments = BrewCommandLine.arguments(for: action)
        if let token = packageToken(for: action), !BrewCommandLine.isValidPackageToken(token) {
            throw BrewRunnerError.invalidPackage(token)
        }
        _ = try await runJSON(brewURL: brewURL, arguments: arguments, autoUpdate: false)
    }

    nonisolated static func stream(_ action: BrewActionKind, brewURL: URL) -> ShellCommandSession {
        if let token = packageToken(for: action), !BrewCommandLine.isValidPackageToken(token) {
            let reason = BrewRunnerError.invalidPackage(token).localizedDescription
            return ShellCommandSession(
                events: AsyncStream { continuation in
                    continuation.yield(.finished(ShellCommandResult(termination: .launchFailed(reason))))
                    continuation.finish()
                },
                stop: {})
        }
        let autoUpdate: Bool =
            switch action {
            case .update, .upgrade, .upgradeAll, .install: true
            default: false
            }
        let environment = BrewLocator.environment(
            running: brewURL, autoUpdate: autoUpdate, interactive: true)
        return ShellCommandRunner.streamExecutable(
            brewURL, arguments: BrewCommandLine.arguments(for: action), environment: environment)
    }

    nonisolated private static func packageToken(for action: BrewActionKind) -> String? {
        switch action {
        case .install(let name, _), .upgrade(let name, _), .reinstall(let name, _),
            .uninstall(let name, _), .pin(let name), .unpin(let name):
            name
        case .upgradeAll, .update, .cleanup:
            nil
        }
    }

    /// Drains stdout and stderr concurrently so large JSON payloads cannot block on a 64 KB pipe.
    nonisolated private static func runJSON(
        brewURL: URL, arguments: [String], autoUpdate: Bool
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let process = Process()
                process.executableURL = brewURL
                process.arguments = arguments
                process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                process.environment = BrewLocator.environment(
                    running: brewURL, autoUpdate: autoUpdate, interactive: false)
                process.standardInput = FileHandle.nullDevice

                let stdout = Pipe()
                let stderr = Pipe()
                process.standardOutput = stdout
                process.standardError = stderr

                let exit: ProcessExit
                do {
                    exit = try process.runObservingExit()
                } catch {
                    continuation.resume(
                        throwing: BrewRunnerError.launchFailed(error.localizedDescription))
                    return
                }

                let group = DispatchGroup()
                let capture = PipeCapture()

                group.enter()
                queue.async {
                    capture.stdout = stdout.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.enter()
                queue.async {
                    capture.stderr = stderr.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.wait()
                exit.wait()

                if process.terminationStatus == 0 {
                    continuation.resume(returning: capture.stdout)
                } else {
                    let message = String(decoding: capture.stderr, as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(
                        throwing: BrewRunnerError.commandFailed(
                            status: process.terminationStatus,
                            message: message.isEmpty ? nil : message))
                }
            }
        }
    }
}

private final class PipeCapture: @unchecked Sendable {
    var stdout = Data()
    var stderr = Data()
}
