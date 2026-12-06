import ApexCore
import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// What the kernel reported about one finished child.
///
/// This is deliberately not `ProcessResult`: Foundation's `Process` reaps the
/// child itself, so the `rusage` the kernel filled in at that moment is gone
/// by the time a caller could ask for it. The only way to get per-child CPU
/// time and peak resident set size is to spawn and reap the child directly,
/// which is what this type exists for.
///
/// `getrusage(RUSAGE_CHILDREN)` is not an alternative. It is cumulative over
/// every child the process has already reaped, and its `ru_maxrss` is the
/// maximum over all of them rather than a sum, so a delta around one
/// invocation is not that invocation's peak. Inferring a single child's
/// numbers from that counter is the mistake this implementation avoids.
public struct SpawnOutcome: Sendable {
    public enum Termination: Sendable, Equatable {
        case exited(Int32)
        case signalled(Int32)
    }

    public var termination: Termination
    /// Measured with `CLOCK_MONOTONIC` immediately around the spawn and the reap.
    public var elapsedSeconds: Double
    public var userCPUSeconds: Double
    public var systemCPUSeconds: Double
    /// `ru_maxrss` converted from the kilobytes Linux reports to bytes.
    public var maximumResidentSetBytes: Int
    public var minorPageFaults: Int
    public var majorPageFaults: Int
    public var voluntaryContextSwitches: Int
    public var involuntaryContextSwitches: Int
    public var blockInputOperations: Int
    public var blockOutputOperations: Int
    /// True when the watchdog signalled the process group because the
    /// iteration ran past its timeout.
    public var timedOut: Bool
    public var standardOutputBytes: Int
    public var standardErrorBytes: Int
    /// Set where the host cannot produce resource accounting at all.
    public var resourceAccountingAvailable: Bool
    public var notes: [String]

    public var exitStatus: Int32? {
        if case .exited(let status) = termination { return status }
        return nil
    }

    public var signal: Int32? {
        if case .signalled(let number) = termination { return number }
        return nil
    }
}

/// Mutable state the watchdog thread and the waiting thread share.
private final class SpawnState: @unchecked Sendable {
    private let lock = NSLock()
    private var reaped = false
    private var killed = false

    func markReaped() {
        lock.lock(); reaped = true; lock.unlock()
    }

    var hasBeenReaped: Bool {
        lock.lock(); defer { lock.unlock() }
        return reaped
    }

    func markKilled() {
        lock.lock(); killed = true; lock.unlock()
    }

    var wasKilled: Bool {
        lock.lock(); defer { lock.unlock() }
        return killed
    }
}

/// Spawns one process, waits for it, and records what the kernel accounted to it.
///
/// Serial by construction: there is one child at a time, it is reaped by pid,
/// and nothing here starts a second one. Benchmarking two workloads at once
/// would make each one's numbers a measurement of the other.
public enum BenchmarkSpawner {
    /// Grace between `SIGTERM` and `SIGKILL` when a timeout fires.
    public static let gracePeriodSeconds: Double = 2

    public enum SpawnFailure: Error, CustomStringConvertible {
        case executableNotExecutable(String)
        case spawnFailed(path: String, code: Int32)
        case waitFailed(code: Int32)
        case captureFailed(String)

        public var description: String {
            switch self {
            case .executableNotExecutable(let path):
                return "not an executable file: \(path)"
            case .spawnFailed(let path, let code):
                return "posix_spawn(\(path)) failed with errno \(code): \(String(cString: strerror(code)))"
            case .waitFailed(let code):
                return "wait4 failed with errno \(code): \(String(cString: strerror(code)))"
            case .captureFailed(let detail):
                return "output could not be captured: \(detail)"
            }
        }
    }

    public static func monotonicSeconds() -> Double {
        var now = timespec()
        clock_gettime(CLOCK_MONOTONIC, &now)
        return Double(now.tv_sec) + Double(now.tv_nsec) / 1_000_000_000
    }

    /// Runs `executablePath` once and reaps it, returning the kernel's accounting.
    ///
    /// - Parameters:
    ///   - captureDirectory: where this iteration's two capture files are written.
    ///   - timeoutSeconds: after this, the child's process group is sent
    ///     `SIGTERM` and then, after the grace period, `SIGKILL`.
    public static func run(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        environment: [String: String],
        captureDirectory: URL,
        timeoutSeconds: Double
    ) throws -> SpawnOutcome {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw SpawnFailure.executableNotExecutable(executablePath)
        }
        let outURL = captureDirectory.appendingPathComponent("iteration.out.log")
        let errURL = captureDirectory.appendingPathComponent("iteration.err.log")
        try FileManager.default.createDirectory(at: captureDirectory, withIntermediateDirectories: true)

        var fileActions = posix_spawn_file_actions_t()
        guard posix_spawn_file_actions_init(&fileActions) == 0 else {
            throw SpawnFailure.captureFailed("posix_spawn_file_actions_init failed")
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        // Standard input is /dev/null: a benchmarked workload must never block
        // waiting for a terminal that is not there.
        posix_spawn_file_actions_addopen(&fileActions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, 1, outURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        posix_spawn_file_actions_addopen(&fileActions, 2, errURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        // The working directory is set in the child rather than by chdir in
        // the parent, which would be a process-wide change in a tool that has
        // other work to do.
        posix_spawn_file_actions_addchdir_np(&fileActions, workingDirectory)

        var attributes = posix_spawnattr_t()
        guard posix_spawnattr_init(&attributes) == 0 else {
            throw SpawnFailure.captureFailed("posix_spawnattr_init failed")
        }
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own process group, so a timeout can signal the workload and
        // every descendant it started without touching APEX itself.
        posix_spawnattr_setpgroup(&attributes, 0)
        // An empty signal mask and default dispositions, because both are
        // inherited across exec and APEX's own are not the environment the
        // workload would meet in production. Without this, a workload that
        // waits for a child it spawned hangs until the watchdog kills it: the
        // inherited mask leaves it unable to see the child finish, and the
        // iteration is reported as a timeout rather than as the measurement it
        // should have been. Found by benchmarking two shell scripts that
        // differ only in whether they wait.
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)
        posix_spawnattr_setsigmask(&attributes, &emptyMask)
        var defaulted = sigset_t()
        sigfillset(&defaulted)
        posix_spawnattr_setsigdefault(&attributes, &defaulted)
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        )

        let argv = CStringArray([executablePath] + arguments)
        let envp = CStringArray(environment.keys.sorted().map { "\($0)=\(environment[$0] ?? "")" })
        defer {
            argv.deallocate()
            envp.deallocate()
        }

        var pid: pid_t = 0
        let started = monotonicSeconds()
        let spawnCode = posix_spawn(&pid, executablePath, &fileActions, &attributes, argv.pointer, envp.pointer)
        guard spawnCode == 0 else {
            throw SpawnFailure.spawnFailed(path: executablePath, code: spawnCode)
        }

        let state = SpawnState()
        let group = pid
        if timeoutSeconds > 0 {
            let watchdog = Thread {
                let deadline = monotonicSeconds() + timeoutSeconds
                while monotonicSeconds() < deadline {
                    if state.hasBeenReaped { return }
                    var slice = timespec(tv_sec: 0, tv_nsec: 50_000_000)
                    nanosleep(&slice, nil)
                }
                guard !state.hasBeenReaped else { return }
                state.markKilled()
                killpg(group, SIGTERM)
                var grace = timespec(tv_sec: Int(gracePeriodSeconds), tv_nsec: 0)
                nanosleep(&grace, nil)
                guard !state.hasBeenReaped else { return }
                killpg(group, SIGKILL)
            }
            watchdog.stackSize = 64 * 1024
            watchdog.start()
        }

        var status: Int32 = 0
        var usage = rusage()
        // Blocking wait, so elapsed time carries no polling quantization.
        let reaped = wait4(pid, &status, 0, &usage)
        let finished = monotonicSeconds()
        state.markReaped()
        guard reaped == pid else {
            throw SpawnFailure.waitFailed(code: errno)
        }

        // WIFEXITED and friends are C macros, which Swift cannot import, so
        // the wait status is decoded here against the documented encoding:
        // the low seven bits hold the terminating signal, 0x7f means stopped,
        // and bits 8-15 hold the exit status.
        let signalBits = status & 0x7f
        let termination: SpawnOutcome.Termination = signalBits == 0
            ? .exited((status >> 8) & 0xff)
            : .signalled(signalBits)

        let outBytes = byteCount(of: outURL)
        let errBytes = byteCount(of: errURL)

        return SpawnOutcome(
            termination: termination,
            elapsedSeconds: finished - started,
            userCPUSeconds: seconds(usage.ru_utime),
            systemCPUSeconds: seconds(usage.ru_stime),
            maximumResidentSetBytes: Int(usage.ru_maxrss) * 1024,
            minorPageFaults: Int(usage.ru_minflt),
            majorPageFaults: Int(usage.ru_majflt),
            voluntaryContextSwitches: Int(usage.ru_nvcsw),
            involuntaryContextSwitches: Int(usage.ru_nivcsw),
            blockInputOperations: Int(usage.ru_inblock),
            blockOutputOperations: Int(usage.ru_oublock),
            timedOut: state.wasKilled,
            standardOutputBytes: outBytes,
            standardErrorBytes: errBytes,
            resourceAccountingAvailable: true,
            notes: []
        )
    }

    private static func seconds(_ value: timeval) -> Double {
        Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000
    }

    private static func byteCount(of url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }
}

/// A NULL-terminated `char *[]` for `posix_spawn`.
///
/// The buffer is allocated rather than taken from an Array, because a pointer
/// into a Swift array is valid only for the call that produced it and
/// `posix_spawn` needs one that outlives the expression.
private final class CStringArray {
    private let buffer: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
    private let count: Int

    init(_ strings: [String]) {
        count = strings.count
        buffer = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: count + 1)
        for (index, string) in strings.enumerated() {
            buffer[index] = strdup(string)
        }
        buffer[count] = nil
    }

    var pointer: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?> { buffer }

    func deallocate() {
        for index in 0..<count {
            if let entry = buffer[index] { free(entry) }
        }
        buffer.deallocate()
    }
}
