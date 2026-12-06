import Foundation

/// Analysis shared between the rules of one audit.
///
/// It exists because of a measurement, not a hunch. On this repository
/// `apex audit --rule arch.forbidden-import` and `--rule arch.layer-cycle` each
/// took about 410 ms against about 110 ms for discovery alone, and the full
/// audit of thirteen rules took about 690 ms: the two architecture rules were
/// each resolving every import in every declared layer, and the other eleven
/// rules together cost about 10 ms. The layer graph is therefore built once and
/// shared.
///
/// The cache lives for exactly one audit. An audit reads files and writes none,
/// so a memoized result cannot go stale inside one; a second audit gets a new
/// cache and reads the tree again.
public final class RuleAnalysisCache: @unchecked Sendable {
    private let lock = NSLock()
    private var layerGraphs: [String: LayerGraph.Result] = [:]
    private var shared: [String: any Sendable] = [:]
    private var builds = 0

    public init() {}

    /// How many times the layer graph was computed during this audit.
    ///
    /// Published rather than kept private because it is the only way to tell a
    /// shared analysis from a repeated one from outside, and because "how many
    /// times did this audit lex the tree" is a question about the audit rather
    /// than about this type.
    public var layerGraphBuildCount: Int {
        lock.lock(); defer { lock.unlock() }
        return builds
    }

    /// A value more than one rule of this audit needs, computed once.
    ///
    /// Generic because the thing being shared may live in a module
    /// `ApexSentinel` cannot name: the design rules all read the same design
    /// system and resolve the same token graph, and `ApexDesign` depends on this
    /// module rather than the other way round.
    public func value<Value: Sendable>(for key: String, build: () -> Value) -> Value {
        lock.lock()
        if let cached = shared[key] as? Value {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let result = build()
        lock.lock()
        if let existing = shared[key] as? Value {
            lock.unlock()
            return existing
        }
        shared[key] = result
        lock.unlock()
        return result
    }

    func layerGraph(for key: String, build: () -> LayerGraph.Result) -> LayerGraph.Result {
        lock.lock()
        if let cached = layerGraphs[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let result = build()
        lock.lock()
        // A concurrent builder may have stored one first; either result is the
        // same read of the same unchanging tree, so the stored one wins and the
        // count records the work that actually happened.
        builds += 1
        if let existing = layerGraphs[key] {
            lock.unlock()
            return existing
        }
        layerGraphs[key] = result
        lock.unlock()
        return result
    }
}
