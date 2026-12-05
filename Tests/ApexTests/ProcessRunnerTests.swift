import ApexCore
import Foundation
import Testing

@Suite("Process execution", .serialized)
struct ProcessRunnerTests {
    @Test("Captures standard output and a zero exit status")
    func capturesOutput() async throws {
        let echo = try requireExecutable("echo")
        let directory = try TemporaryDirectory()
        let result = try await SystemProcessRunner().run(ProcessInvocation(
            executable: echo,
            arguments: ["hello apex"],
            workingDirectory: directory.url.path
        ))
        #expect(result.exitCode == 0)
        #expect(result.toolSucceeded)
        #expect(result.standardOutput.text.contains("hello apex"))
        #expect(result.standardOutput.truncated == false)
        #expect(result.duration >= 0)
    }

    @Test("A non-zero exit status is reported without throwing")
    func nonZeroExit() async throws {
        let falseBinary = try requireExecutable("false")
        let directory = try TemporaryDirectory()
        let result = try await SystemProcessRunner().run(ProcessInvocation(
            executable: falseBinary,
            workingDirectory: directory.url.path
        ))
        #expect(result.exitCode != 0)
        #expect(result.toolSucceeded == false)
    }

    @Test("Arguments reach the child as an array, so no shell can interpret them")
    func noShellInterpolation() async throws {
        let echo = try requireExecutable("echo")
        let directory = try TemporaryDirectory()
        // A shell would substitute or split these; execve does not.
        let hostile = "; rm -rf / $(whoami) `id` && echo pwned"
        let result = try await SystemProcessRunner().run(ProcessInvocation(
            executable: echo,
            arguments: [hostile],
            workingDirectory: directory.url.path
        ))
        #expect(result.standardOutput.text.trimmingCharacters(in: .whitespacesAndNewlines) == hostile)
        #expect(result.standardOutput.text.contains("pwned") == false || result.standardOutput.text.contains("&& echo pwned"))
    }

    @Test("Large output is captured without deadlocking and is marked truncated")
    func largeOutput() async throws {
        let seq = try requireExecutable("seq")
        let directory = try TemporaryDirectory()
        let result = try await SystemProcessRunner().run(ProcessInvocation(
            executable: seq,
            arguments: ["1", "400000"],
            workingDirectory: directory.url.path,
            timeout: 120,
            maximumCapturedBytes: 64 * 1024
        ))
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.totalBytes > 64 * 1024)
        #expect(result.standardOutput.truncated)
        #expect(result.standardOutput.text.utf8.count <= 64 * 1024)
    }

    @Test("A command exceeding its timeout is terminated and reported as timed out")
    func timeout() async throws {
        let sleep = try requireExecutable("sleep")
        let directory = try TemporaryDirectory()
        let result = try await SystemProcessRunner(gracePeriod: 0.5).run(ProcessInvocation(
            executable: sleep,
            arguments: ["30"],
            workingDirectory: directory.url.path,
            timeout: 1
        ))
        #expect(result.timedOut)
        #expect(result.toolSucceeded == false)
        #expect(result.duration < 20, "the runner must not wait for the full sleep")
    }

    @Test("Cancelling the task terminates the child and throws CancellationError")
    func cancellation() async throws {
        let sleep = try requireExecutable("sleep")
        let directory = try TemporaryDirectory()
        let path = directory.url.path
        let task = Task {
            try await SystemProcessRunner(gracePeriod: 0.5).run(ProcessInvocation(
                executable: sleep,
                arguments: ["30"],
                workingDirectory: path
            ))
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("A missing executable throws rather than reporting a failed check")
    func missingExecutable() async throws {
        let directory = try TemporaryDirectory()
        await #expect(throws: ApexError.executableNotFound("apex-no-such-binary")) {
            try await SystemProcessRunner().run(ProcessInvocation(
                executable: "apex-no-such-binary",
                workingDirectory: directory.url.path
            ))
        }
    }

    @Test("A working directory that is not a directory throws")
    func badWorkingDirectory() async throws {
        let echo = try requireExecutable("echo")
        await #expect(throws: ApexError.self) {
            try await SystemProcessRunner().run(ProcessInvocation(
                executable: echo,
                workingDirectory: "/apex-not-a-directory"
            ))
        }
    }

    @Test("Paths containing spaces and non-ASCII characters work as the working directory")
    func unicodeAndSpacePaths() async throws {
        let pwd = try requireExecutable("pwd")
        let directory = try TemporaryDirectory()
        let awkward = try directory.makeDirectory("プロジェクト with spaces/深い ディレクトリ")
        let result = try await SystemProcessRunner().run(ProcessInvocation(
            executable: pwd,
            workingDirectory: awkward.path
        ))
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.text.contains("プロジェクト with spaces"))
    }

    @Test("Capture files are retained only when a directory is given for them")
    func retainedCaptures() async throws {
        let echo = try requireExecutable("echo")
        let directory = try TemporaryDirectory()
        let captures = try directory.makeDirectory("captures")
        let result = try await SystemProcessRunner().run(ProcessInvocation(
            executable: echo,
            arguments: ["kept"],
            workingDirectory: directory.url.path,
            retainCaptureDirectory: captures
        ))
        let retained = try #require(result.standardOutput.fileURL)
        #expect(FileManager.default.fileExists(atPath: retained.path))
        #expect(try String(contentsOf: retained, encoding: .utf8).contains("kept"))

        let transient = try await SystemProcessRunner().run(ProcessInvocation(
            executable: echo,
            arguments: ["not kept"],
            workingDirectory: directory.url.path
        ))
        #expect(transient.standardOutput.fileURL == nil)
    }

    @Test("Executable resolution follows PATH and rejects a non-executable path")
    func executableResolution() throws {
        #expect(SystemProcessRunner.resolve(executable: "sh") != nil)
        #expect(SystemProcessRunner.resolve(executable: "apex-definitely-not-here") == nil)
        let directory = try TemporaryDirectory()
        let file = try directory.write("not executable", to: "plain.txt")
        #expect(SystemProcessRunner.resolve(executable: file.path) == nil)
    }
}
