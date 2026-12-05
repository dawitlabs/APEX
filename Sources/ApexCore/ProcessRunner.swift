import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// A single subprocess invocation. There is no shell: the executable and its
/// arguments are passed to `execve` as an array, so project paths and
/// configuration values cannot inject additional commands.
public struct ProcessInvocation: Sendable, Equatable {
    public var executable: String
    public var arguments: [String]
    public var workingDirectory: String
    public var timeout: TimeInterval?
    /// Output above this size is truncated in memory; the full stream stays in the capture file.
    public var maximumCapturedBytes: Int
    /// When set, the capture files are kept at this directory and referenced as artifacts.
    public var retainCaptureDirectory: URL?

    public init(
        executable: String,
        arguments: [String] = [],
        workingDirectory: String,
        timeout: TimeInterval? = nil,
        maximumCapturedBytes: Int = 1 << 20,
        retainCaptureDirectory: URL? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.timeout = timeout
        self.maximumCapturedBytes = maximumCapturedBytes
        self.retainCaptureDirectory = retainCaptureDirectory
    }
}

public struct CapturedStream: Sendable, Equatable {
    public let text: String
    public let totalBytes: Int
    public let truncated: Bool
    /// Set when the capture file was retained for later inspection.
    public let fileURL: URL?

    public init(text: String, totalBytes: Int, truncated: Bool, fileURL: URL? = nil) {
        self.text = text
        self.totalBytes = totalBytes
        self.truncated = truncated
        self.fileURL = fileURL
    }

    public static let empty = CapturedStream(text: "", totalBytes: 0, truncated: false)
}

public struct ProcessResult: Sendable, Equatable {
    public let invocation: ProcessInvocation
    public let exitCode: Int32
    public let terminatedBySignal: Bool
    public let standardOutput: CapturedStream
    public let standardError: CapturedStream
    public let duration: TimeInterval
    public let timedOut: Bool

    public init(
        invocation: ProcessInvocation,
        exitCode: Int32,
        terminatedBySignal: Bool,
        standardOutput: CapturedStream,
        standardError: CapturedStream,
        duration: TimeInterval,
        timedOut: Bool
    ) {
        self.invocation = invocation
        self.exitCode = exitCode
        self.terminatedBySignal = terminatedBySignal
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.duration = duration
        self.timedOut = timedOut
    }

    /// True only when the tool itself ran to completion with status 0.
    /// This is tool success, never verification success.
    public var toolSucceeded: Bool { exitCode == 0 && !terminatedBySignal && !timedOut }

    public var combinedOutput: String {
        standardOutput.text.isEmpty ? standardError.text
            : (standardError.text.isEmpty ? standardOutput.text : standardOutput.text + "\n" + standardError.text)
    }
}

/// The seam every check runs through, so verification logic can be tested
/// without spawning processes.
public protocol ProcessRunning: Sendable {
    func run(_ invocation: ProcessInvocation) async throws -> ProcessResult
}

/// A box around `Process`, which is not `Sendable`, keeping all mutation behind a lock.
private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    let process = Process()
    private var resumed = false
    private var didTimeOut = false

    var timedOut: Bool {
        lock.lock(); defer { lock.unlock() }
        return didTimeOut
    }

    func markTimedOut() {
        lock.lock(); didTimeOut = true; lock.unlock()
    }

    /// Returns true exactly once, so the continuation is never resumed twice.
    func claimResume() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if resumed { return false }
        resumed = true
        return true
    }

    func terminate() {
        lock.lock(); defer { lock.unlock() }
        if process.isRunning { process.terminate() }
    }

    func kill() {
        lock.lock(); defer { lock.unlock() }
        guard process.isRunning else { return }
        #if canImport(Glibc) || canImport(Darwin)
        _ = Foundation.kill(process.processIdentifier, SIGKILL)
        #endif
    }
}

/// Runs real subprocesses. Output goes to files rather than pipes, so a child
/// emitting megabytes cannot deadlock on a full pipe buffer.
public struct SystemProcessRunner: ProcessRunning {
    private let scratchDirectory: URL
    /// Seconds to wait after SIGTERM before SIGKILL on timeout or cancellation.
    private let gracePeriod: TimeInterval

    public init(scratchDirectory: URL? = nil, gracePeriod: TimeInterval = 2) {
        self.scratchDirectory = scratchDirectory ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        self.gracePeriod = gracePeriod
    }

    /// Resolves a bare executable name against PATH. A name containing `/` is
    /// used as given, after an executability check.
    public static func resolve(executable name: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if name.contains("/") {
            let path = URL(fileURLWithPath: name).standardizedFileURL.path
            return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        }
        guard let pathVariable = environment["PATH"] else { return nil }
        for directory in pathVariable.split(separator: ":", omittingEmptySubsequences: true) {
            let candidate = URL(fileURLWithPath: String(directory), isDirectory: true)
                .appendingPathComponent(name).standardizedFileURL.path
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    public func run(_ invocation: ProcessInvocation) async throws -> ProcessResult {
        guard let executablePath = Self.resolve(executable: invocation.executable) else {
            throw ApexError.executableNotFound(invocation.executable)
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: invocation.workingDirectory, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ApexError.notADirectory(invocation.workingDirectory)
        }

        let retain = invocation.retainCaptureDirectory != nil
        let captureDirectory = invocation.retainCaptureDirectory
            ?? scratchDirectory.appendingPathComponent("apex-capture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: captureDirectory, withIntermediateDirectories: true)
        let identifier = retain ? "\(URL(fileURLWithPath: executablePath).lastPathComponent)-\(UUID().uuidString.prefix(8))" : "capture"
        let outURL = captureDirectory.appendingPathComponent("\(identifier).out.log")
        let errURL = captureDirectory.appendingPathComponent("\(identifier).err.log")
        defer {
            if !retain { try? FileManager.default.removeItem(at: captureDirectory) }
        }
        _ = FileManager.default.createFile(atPath: outURL.path, contents: nil, attributes: nil)
        _ = FileManager.default.createFile(atPath: errURL.path, contents: nil, attributes: nil)
        let outHandle = try FileHandle(forWritingTo: outURL)
        let errHandle = try FileHandle(forWritingTo: errURL)
        defer {
            try? outHandle.close()
            try? errHandle.close()
        }

        let box = ProcessBox()
        box.process.executableURL = URL(fileURLWithPath: executablePath)
        box.process.arguments = invocation.arguments
        box.process.currentDirectoryURL = URL(fileURLWithPath: invocation.workingDirectory, isDirectory: true)
        box.process.standardOutput = outHandle
        box.process.standardError = errHandle
        box.process.standardInput = FileHandle.nullDevice

        let started = Date()
        let timeoutTask: Task<Void, Never>? = invocation.timeout.map { seconds in
            let grace = gracePeriod
            return Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                box.markTimedOut()
                box.terminate()
                try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000))
                box.kill()
            }
        }
        defer { timeoutTask?.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                box.process.terminationHandler = { _ in
                    if box.claimResume() { continuation.resume() }
                }
                do {
                    try box.process.run()
                } catch {
                    if box.claimResume() {
                        continuation.resume(throwing: ApexError.processFailedToStart(
                            executable: executablePath,
                            reason: error.localizedDescription
                        ))
                    }
                }
            }
        } onCancel: {
            box.terminate()
        }

        let duration = Date().timeIntervalSince(started)
        try? outHandle.synchronize()
        try? errHandle.synchronize()

        let standardOutput = Self.readCapture(at: outURL, limit: invocation.maximumCapturedBytes, retained: retain)
        let standardError = Self.readCapture(at: errURL, limit: invocation.maximumCapturedBytes, retained: retain)
        let bySignal = box.process.terminationReason == .uncaughtSignal

        if Task.isCancelled { throw CancellationError() }

        return ProcessResult(
            invocation: invocation,
            exitCode: box.process.terminationStatus,
            terminatedBySignal: bySignal,
            standardOutput: standardOutput,
            standardError: standardError,
            duration: duration,
            timedOut: box.timedOut
        )
    }

    private static func readCapture(at url: URL, limit: Int, retained: Bool) -> CapturedStream {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let total = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let retainedURL = retained ? url : nil
        guard total > 0, let handle = try? FileHandle(forReadingFrom: url) else {
            return CapturedStream(text: "", totalBytes: total, truncated: false, fileURL: retainedURL)
        }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: min(total, limit))) ?? Data()
        return CapturedStream(
            text: String(decoding: data, as: UTF8.self),
            totalBytes: total,
            truncated: total > data.count,
            fileURL: retainedURL
        )
    }
}
