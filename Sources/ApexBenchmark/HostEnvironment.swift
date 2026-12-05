import ApexCore
import ApexPerformance
import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// Reads what this machine is, without running anything.
///
/// Everything here comes from `uname`, `sysconf` and files under `/proc` and
/// `/sys`. A value that could not be read stays `nil`: unknown is recorded as
/// unknown, never as a default. No hostname, user name or environment variable
/// is captured, so a benchmark record can be attached to a public issue.
public enum HostEnvironment {
    public static func capture(
        buildConfiguration: BuildConfigurationIdentity,
        sourceRevision: String?,
        toolchain: ToolchainIdentity?,
        now: Date = Date()
    ) -> EnvironmentIdentity {
        var notes: [String] = []
        var info = utsname()
        let unameCode = uname(&info)
        let operatingSystem = unameCode == 0 ? field(&info.sysname) : "unknown"
        let kernelRelease = unameCode == 0 ? field(&info.release) : nil
        let architecture = unameCode == 0 ? field(&info.machine) : "unknown"
        if unameCode != 0 { notes.append("uname failed, so the operating system, kernel and architecture are unknown rather than assumed.") }

        let cpuCount = sysconf(Int32(_SC_NPROCESSORS_ONLN))
        let logicalCPUCount = cpuCount > 0 ? Int(cpuCount) : nil

        let limits = containerLimits()
        if limits.observed, let quota = limits.cpuQuotaCores, let logicalCPUCount, quota < Double(logicalCPUCount) {
            notes.append(String(
                format: "The cgroup allows %.2f cores while %d are visible to sysconf; the quota is the real limit and the visible count is not.",
                quota, logicalCPUCount
            ))
        }
        if !limits.observed {
            notes.append("No cgroup v2 limit files were readable, so container CPU and memory limits are unknown. That is not evidence that none are in force.")
        }

        return EnvironmentIdentity(
            operatingSystem: operatingSystem,
            operatingSystemVersion: operatingSystemVersion(),
            kernelRelease: kernelRelease,
            architecture: architecture,
            cpuModel: cpuModel(),
            logicalCPUCount: logicalCPUCount,
            memoryTotalBytes: memoryTotalBytes(),
            containerized: containerMarkerObserved(),
            containerMemoryLimitBytes: limits.memoryBytes,
            containerCPUQuotaCores: limits.cpuQuotaCores,
            containerLimitsObserved: limits.observed,
            toolchain: toolchain,
            buildConfiguration: buildConfiguration,
            sourceRevision: sourceRevision,
            loadAverage1m: loadAverage1m(),
            measurementTool: "\(Apex.name) \(Apex.version) benchmark (posix_spawn + wait4)",
            capturedAt: now,
            notes: notes
        )
    }

    private static func field(_ pointer: UnsafeMutablePointer<CChar>) -> String {
        String(cString: pointer)
    }

    static func field<T>(_ value: inout T) -> String {
        withUnsafeBytes(of: &value) { raw in
            guard let base = raw.bindMemory(to: CChar.self).baseAddress else { return "unknown" }
            return String(cString: base)
        }
    }

    /// Bounded read: these files are small, and a benchmark run must not be
    /// able to pull an arbitrary amount of text into memory.
    static func readText(_ path: String, limit: Int = 1 << 18) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit), !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func operatingSystemVersion() -> String? {
        guard let text = readText("/etc/os-release") else { return nil }
        for line in text.split(separator: "\n") where line.hasPrefix("PRETTY_NAME=") {
            return String(line.dropFirst("PRETTY_NAME=".count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }

    static func cpuModel() -> String? {
        guard let text = readText("/proc/cpuinfo") else { return nil }
        for line in text.split(separator: "\n") where line.hasPrefix("model name") {
            guard let separator = line.firstIndex(of: ":") else { continue }
            return String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    static func memoryTotalBytes() -> Int? {
        guard let text = readText("/proc/meminfo") else { return nil }
        for line in text.split(separator: "\n") where line.hasPrefix("MemTotal:") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, let kilobytes = Int(parts[1]) else { return nil }
            return kilobytes * 1024
        }
        return nil
    }

    static func loadAverage1m() -> Double? {
        guard let text = readText("/proc/loadavg", limit: 256) else { return nil }
        return text.split(separator: " ").first.flatMap { Double($0) }
    }

    /// `/.dockerenv` or a container runtime named in `/proc/1/cgroup`. Its
    /// absence proves nothing: there are container runtimes that leave neither.
    static func containerMarkerObserved() -> Bool {
        if FileManager.default.fileExists(atPath: "/.dockerenv") { return true }
        guard let text = readText("/proc/1/cgroup", limit: 4096) else { return false }
        return text.contains("docker") || text.contains("containerd") || text.contains("libpod")
    }

    struct ContainerLimits {
        var memoryBytes: Int?
        var cpuQuotaCores: Double?
        var observed: Bool
    }

    /// cgroup v2 only. A v1 hierarchy reports `observed: false`, which is
    /// honest: APEX would rather say it does not know than read the wrong file.
    static func containerLimits() -> ContainerLimits {
        var limits = ContainerLimits(memoryBytes: nil, cpuQuotaCores: nil, observed: false)
        if let memory = readText("/sys/fs/cgroup/memory.max", limit: 64)?.trimmingCharacters(in: .whitespacesAndNewlines) {
            limits.observed = true
            if memory != "max", let bytes = Int(memory) { limits.memoryBytes = bytes }
        }
        if let cpu = readText("/sys/fs/cgroup/cpu.max", limit: 64)?.trimmingCharacters(in: .whitespacesAndNewlines) {
            limits.observed = true
            let parts = cpu.split(separator: " ")
            if parts.count == 2, parts[0] != "max",
               let quota = Double(parts[0]), let period = Double(parts[1]), period > 0 {
                limits.cpuQuotaCores = quota / period
            }
        }
        return limits
    }
}
