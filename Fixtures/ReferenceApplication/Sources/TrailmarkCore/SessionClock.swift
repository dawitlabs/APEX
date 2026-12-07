import Foundation

/// Elapsed time for a live session, accumulated across pauses.
///
/// The clock takes its readings from the caller rather than reading one itself,
/// so a test can drive it and so the caller can supply a monotonic source. A
/// wall clock moves when the device's time is corrected, which would make a
/// paused session gain or lose time.
public struct SessionClock: Sendable {
    public private(set) var accumulatedSeconds: Double
    private var runningSince: Double?

    public init() {
        accumulatedSeconds = 0
        runningSince = nil
    }

    public var isRunning: Bool { runningSince != nil }

    public mutating func start(at reading: Double) {
        guard runningSince == nil else { return }
        runningSince = reading
    }

    public mutating func pause(at reading: Double) {
        guard let started = runningSince else { return }
        accumulatedSeconds += max(0, reading - started)
        runningSince = nil
    }

    public func elapsed(at reading: Double) -> Double {
        guard let started = runningSince else { return accumulatedSeconds }
        return accumulatedSeconds + max(0, reading - started)
    }
}
