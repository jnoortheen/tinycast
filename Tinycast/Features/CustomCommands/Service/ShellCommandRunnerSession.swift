import Foundation

@MainActor
@Observable
final class ShellCommandRunnerSession {
    private static let historyLimit = 20

    private(set) var run: CommandRun?
    private(set) var history: [String] = []

    @ObservationIgnored private let streamFactory: (String) -> ShellCommandSession
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var activeStop: (@Sendable () -> Void)?
    @ObservationIgnored private var runToken = 0

    init(
        stream: @escaping (String) -> ShellCommandSession = {
            ShellCommandRunner.stream($0, loadingShellEnvironment: true)
        },
        clock: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.streamFactory = stream
        self.clock = clock
    }

    isolated deinit {
        streamTask?.cancel()
        activeStop?()
    }

    func execute(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        stop()
        streamTask?.cancel()
        streamTask = nil

        history.removeAll { $0 == trimmed }
        history.insert(trimmed, at: 0)
        if history.count > Self.historyLimit {
            history.removeLast(history.count - Self.historyLimit)
        }

        runToken &+= 1
        let token = runToken
        let commandID = UUID()
        let created = CommandRun(
            commandID: commandID,
            name: CommandID.runShellCommand.name,
            commandText: trimmed,
            symbol: CommandID.runShellCommand.sfSymbol,
            startedAt: clock())
        run = created

        let session = streamFactory(trimmed)
        activeStop = session.stop
        let runID = created.id

        streamTask = Task { [weak self] in
            for await event in session.events {
                guard !Task.isCancelled, let self, self.runToken == token, self.run?.id == runID
                else { return }
                switch event {
                case .output(let chunk):
                    self.run?.append(chunk, limit: CommandOutputPresenter.logLimit)
                case .finished(let result):
                    self.run?.outcome = CommandOutcome(
                        summary: CommandOutcome.summary(of: result),
                        hint: nil,
                        succeeded: result.succeeded,
                        finishedAt: self.clock())
                    self.activeStop = nil
                    self.streamTask = nil
                }
            }
        }
    }

    func stop() {
        activeStop?()
        activeStop = nil
    }

    func clear() {
        runToken &+= 1
        streamTask?.cancel()
        streamTask = nil
        stop()
        run = nil
    }

    func leaveScreen() {
        clear()
    }

    func removeHistoryItem(_ command: String) {
        history.removeAll { $0 == command }
    }

    func clearHistory() {
        history.removeAll()
    }
}
