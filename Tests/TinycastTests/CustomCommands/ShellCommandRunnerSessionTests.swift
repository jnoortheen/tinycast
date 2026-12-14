import Foundation
import Testing

@testable import Tinycast

@MainActor
struct ShellCommandRunnerSessionTests {
    @Test func runShellCommandIsSearchableAndBindable() {
        #expect(!CommandID.runShellCommand.isQueryDriven)
        #expect(CommandID.runShellCommand.hotKeyAction == .command(.runShellCommand))
        #expect(CommandCatalog.entry(for: .runShellCommand) != nil)
    }

    @Test func executeStreamsOutputAndRecordsHistory() async throws {
        let session = ShellCommandRunnerSession(stream: { command in
            ShellCommandSession(
                events: AsyncStream { continuation in
                    continuation.yield(.output("ran: \(command)\n"))
                    continuation.yield(.finished(ShellCommandResult(termination: .exited(status: 0))))
                    continuation.finish()
                },
                stop: {})
        })

        session.execute("  echo hello  ")
        try await waitUntil { session.run?.outcome != nil }

        let run = try #require(session.run)
        #expect(run.commandText == "echo hello")
        #expect(run.log == "ran: echo hello\n")
        #expect(run.outcome?.succeeded == true)
        #expect(session.history == ["echo hello"])

        session.execute("pwd")
        try await waitUntil { session.run?.commandText == "pwd" && session.run?.outcome != nil }
        #expect(session.history == ["pwd", "echo hello"])

        session.execute("echo hello")
        try await waitUntil {
            session.run?.commandText == "echo hello" && session.run?.outcome != nil
        }
        #expect(session.history == ["echo hello", "pwd"])
    }

    @Test func executeIgnoresBlankInputAndClearPreservesHistory() async throws {
        let session = ShellCommandRunnerSession(stream: { _ in
            ShellCommandSession(
                events: AsyncStream { continuation in
                    continuation.yield(.finished(ShellCommandResult(termination: .exited(status: 0))))
                    continuation.finish()
                },
                stop: {})
        })

        session.execute("   \n\t  ")
        #expect(session.run == nil)
        #expect(session.history.isEmpty)

        session.execute("date")
        try await waitUntil { session.run?.outcome != nil }
        #expect(session.run != nil)

        session.clear()
        #expect(session.run == nil)
        #expect(session.history == ["date"])
    }

    @Test func stopCallsUnderlyingSessionStop() async {
        final class Flag: @unchecked Sendable {
            var stopped = false
        }
        let flag = Flag()
        let session = ShellCommandRunnerSession(stream: { _ in
            ShellCommandSession(
                events: AsyncStream { continuation in
                    continuation.yield(.output("working...\n"))
                },
                stop: { flag.stopped = true })
        })

        session.execute("sleep 10")
        session.stop()
        #expect(flag.stopped)
        session.clear()
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for shell command session")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
