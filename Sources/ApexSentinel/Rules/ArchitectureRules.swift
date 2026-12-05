import ApexCore
import ApexDiscovery
import Foundation

/// An import observed in a declared layer, resolved to the layer it reaches.
struct ObservedEdge: Equatable {
    var from: String
    var to: String
    var path: String
    var statement: ImportStatement
}

/// Reads imports out of every source in a declared layer.
///
/// `shared(context:policy:)` is what a rule calls: it computes the graph once
/// per audit and per component scope, so the two architecture rules do not each
/// lex the same files. Measured at about 300 ms of rule work per rule on this
/// repository before it was shared.
enum LayerGraph {
    struct Result {
        var edges: [ObservedEdge] = []
        var inspectedPaths: [String] = []
        var unreadable: [String] = []
        var filesInConditionalCompilation: Set<String> = []
    }

    /// The graph for this context's scope, computed once per audit.
    static func shared(context: RuleContext, policy: ArchitecturePolicy) -> Result {
        context.analysis.layerGraph(for: context.component?.id ?? "<project>") {
            build(context: context, policy: policy)
        }
    }

    static func build(context: RuleContext, policy: ArchitecturePolicy) -> Result {
        var result = Result()
        for source in context.sources() {
            guard let layer = policy.layer(forPath: source.path) else { continue }
            guard let language = SourceLexer.language(for: source.language) else { continue }

            switch context.files.text(at: source.path) {
            case .failure(let failure):
                result.unreadable.append("\(source.path): \(failure.describe)")
                continue
            case .success(let text):
                result.inspectedPaths.append(source.path)
                let lines = SourceLexer(language: language).codeLines(of: text)
                if lines.contains(where: { $0.code.contains("#if") }) {
                    result.filesInConditionalCompilation.insert(source.path)
                }
                for statement in ImportExtractor.imports(in: lines, language: language) {
                    guard let target = policy.layer(forImport: statement.module) else { continue }
                    guard target.name != layer.name else { continue }
                    result.edges.append(
                        ObservedEdge(from: layer.name, to: target.name, path: source.path, statement: statement)
                    )
                }
            }
        }
        result.inspectedPaths.sort()
        return result
    }
}

// MARK: - arch.forbidden-import

/// An import crossing a boundary the owner declared closed.
public struct ForbiddenImportRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "arch.forbidden-import",
        version: 1,
        title: "Declared architecture boundaries are not crossed",
        description: """
            Resolves every import in a declared layer to the layer it reaches, \
            using the comment- and string-aware lexer, and reports an edge the \
            owner listed as forbidden. Produces nothing without a declared \
            architecture: APEX never infers a boundary from a directory name, \
            because 'Sources/Foo' is a build-system convention and not a \
            statement of intent.
            """,
        category: .architecture,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .lexical,
        requiredEvidence: "sentinel.architecture.layers, and readable sources in those layers",
        limitations: [
            "An import is read from source text, not from a compiled module graph. A dependency introduced by a build file, a transitive re-export or a bridging header is invisible here.",
            "Conditional compilation is not evaluated. An import inside '#if DEBUG' is reported even where that branch is never compiled, which is a deliberate false positive in exchange for never missing a real one.",
            "An import that names a module outside the declared layers is not a finding: a layer graph that does not mention a module says nothing about it.",
            "Imports are resolved by layer name or declared module name. Two layers whose declared module names overlap resolve to the longest match.",
        ],
        remediation: """
            Remove the import, move the shared type into a layer both may depend on, or \
            change the declared policy if the dependency is intended.
            """,
        requiresConfiguration: true
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool { true }

    public func evaluate(context: RuleContext) -> RuleResult {
        guard let policy = context.policy.architecture, policy.isConfigured else {
            return RuleResult(
                outcome: .skipped,
                summary: "No architecture declared: set sentinel.architecture.layers to enable this rule.",
                limitations: ["APEX does not infer architectural layers from directory names."]
            )
        }
        guard !policy.forbidden.isEmpty else {
            return RuleResult(
                outcome: .skipped,
                summary: "\(policy.layers.count) layers are declared but no forbidden dependency is.",
                limitations: ["A layer list alone states no rule about what may import what."]
            )
        }

        let graph = LayerGraph.shared(context: context, policy: policy)
        guard !graph.inspectedPaths.isEmpty else {
            if graph.unreadable.isEmpty {
                return .notApplicable("No readable sources inside the \(policy.layers.count) declared layers.")
            }
            return RuleResult(
                outcome: .inconclusive,
                summary: "None of the sources in the declared layers could be read.",
                limitations: graph.unreadable
            )
        }

        let forbidden = Set(policy.forbidden.map { "\($0.from)\u{0}\($0.to)" })
        let reasons = Dictionary(policy.forbidden.map { ("\($0.from)\u{0}\($0.to)", $0.reason) }, uniquingKeysWith: { first, _ in first })

        var findings: [Finding] = []
        for edge in graph.edges where forbidden.contains("\(edge.from)\u{0}\(edge.to)") {
            let reason = reasons["\(edge.from)\u{0}\(edge.to)"].flatMap { $0 }
            var message = "Layer '\(edge.from)' imports '\(edge.statement.module)', which belongs to layer '\(edge.to)'. That dependency is declared forbidden."
            if let reason { message += " Declared reason: \(reason)" }
            findings.append(
                finding(
                    context: context,
                    path: edge.path,
                    token: "forbidden:\(edge.from)->\(edge.to):\(edge.statement.module)",
                    message: message,
                    line: edge.statement.line,
                    column: edge.statement.column,
                    evidence: edge.statement.raw.trimmingCharacters(in: .whitespaces),
                    extraLimitations: graph.filesInConditionalCompilation.contains(edge.path)
                        ? ["This file contains conditional compilation, so the import may be in a branch that is not compiled for every configuration."]
                        : []
                )
            )
        }

        let scanned = "\(graph.inspectedPaths.count) source\(graph.inspectedPaths.count == 1 ? "" : "s") in \(policy.layers.count) declared layer\(policy.layers.count == 1 ? "" : "s")"
        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) forbidden import\(findings.count == 1 ? "" : "s") across \(scanned).",
                limitations: graph.unreadable,
                inspectedPaths: graph.inspectedPaths
            )
        }
        if !graph.unreadable.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "No forbidden import found, but \(graph.unreadable.count) source\(graph.unreadable.count == 1 ? "" : "s") could not be read.",
                limitations: graph.unreadable,
                inspectedPaths: graph.inspectedPaths
            )
        }
        return .passed("None of the \(policy.forbidden.count) forbidden dependencies appear in \(scanned).", inspected: graph.inspectedPaths)
    }
}

// MARK: - arch.layer-cycle

/// A cycle between declared layers.
public struct LayerCycleRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "arch.layer-cycle",
        version: 1,
        title: "Declared layers form no dependency cycle",
        description: """
            Builds the observed import graph between declared layers and \
            reports a cycle. Unlike a forbidden edge, a cycle needs no further \
            configuration: a layered architecture with a cycle in it is a \
            defect on the graph's own terms, whichever direction the owner \
            intended.
            """,
        category: .architecture,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .derived,
        requiredEvidence: "sentinel.architecture.layers, and readable sources in those layers",
        limitations: [
            "The graph is built from imports read as text, so it is as complete as the imports are: a dependency expressed only in a build file is missing from it.",
            "A cycle is reported between declared layers only. Two files inside one layer importing each other is not reported, and in Swift a cycle between files of one module is legal.",
            "Conditional compilation is not evaluated, so an edge may exist only in a configuration that is never built.",
            "The reported cycle is one of possibly several; breaking it may reveal another.",
        ],
        remediation: """
            Break the cycle by moving the shared type into a layer both may depend on, or by \
            inverting one dependency behind a protocol declared in the lower layer.
            """,
        requiresConfiguration: true
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool { true }

    public func evaluate(context: RuleContext) -> RuleResult {
        guard let policy = context.policy.architecture, policy.isConfigured else {
            return RuleResult(
                outcome: .skipped,
                summary: "No architecture declared: set sentinel.architecture.layers to enable this rule.",
                limitations: ["APEX does not infer architectural layers from directory names."]
            )
        }
        guard policy.detectCycles != false else {
            return RuleResult(outcome: .skipped, summary: "Cycle detection is turned off in sentinel.architecture.detectCycles.")
        }

        let graph = LayerGraph.shared(context: context, policy: policy)
        guard !graph.inspectedPaths.isEmpty else {
            if graph.unreadable.isEmpty {
                return .notApplicable("No readable sources inside the \(policy.layers.count) declared layers.")
            }
            return RuleResult(
                outcome: .inconclusive,
                summary: "None of the sources in the declared layers could be read.",
                limitations: graph.unreadable
            )
        }

        var adjacency: [String: Set<String>] = [:]
        var witness: [String: ObservedEdge] = [:]
        for edge in graph.edges {
            adjacency[edge.from, default: []].insert(edge.to)
            let key = "\(edge.from)\u{0}\(edge.to)"
            if witness[key] == nil { witness[key] = edge }
        }

        var findings: [Finding] = []
        for cycle in Self.cycles(in: adjacency, layers: policy.layers.map(\.name)) {
            // Report at the import that closes the cycle, which is the one
            // place a reader can act on.
            let closing = "\(cycle[cycle.count - 2])\u{0}\(cycle[cycle.count - 1])"
            let edge = witness[closing]
            let rendered = cycle.joined(separator: " → ")
            findings.append(
                finding(
                    context: context,
                    path: edge?.path ?? (policy.layer(forPath: cycle[0])?.paths.first ?? cycle[0]),
                    token: "cycle:\(Self.canonical(cycle))",
                    message: "Declared layers form a dependency cycle: \(rendered).",
                    line: edge?.statement.line,
                    column: edge?.statement.column,
                    evidence: edge?.statement.raw.trimmingCharacters(in: .whitespaces) ?? rendered
                )
            )
        }

        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) dependency cycle\(findings.count == 1 ? "" : "s") between declared layers.",
                limitations: graph.unreadable,
                inspectedPaths: graph.inspectedPaths
            )
        }
        if !graph.unreadable.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "No cycle found, but \(graph.unreadable.count) source\(graph.unreadable.count == 1 ? "" : "s") in the declared layers could not be read.",
                limitations: graph.unreadable,
                inspectedPaths: graph.inspectedPaths
            )
        }
        return .passed("The \(policy.layers.count) declared layers form an acyclic graph over \(graph.inspectedPaths.count) source\(graph.inspectedPaths.count == 1 ? "" : "s").", inspected: graph.inspectedPaths)
    }

    /// Depth-first search reporting each distinct cycle once.
    ///
    /// Layers are iterated in declared order and neighbours in sorted order, so
    /// the same repository always yields the same cycle in the same direction.
    static func cycles(in adjacency: [String: Set<String>], layers: [String]) -> [[String]] {
        var found: [[String]] = []
        var seen: Set<String> = []
        var stack: [String] = []
        var onStack: Set<String> = []
        var visited: Set<String> = []

        func visit(_ node: String) {
            stack.append(node)
            onStack.insert(node)
            visited.insert(node)
            for next in (adjacency[node] ?? []).sorted() {
                if onStack.contains(next) {
                    guard let start = stack.firstIndex(of: next) else { continue }
                    let cycle = Array(stack[start...]) + [next]
                    let key = canonical(cycle)
                    if seen.insert(key).inserted { found.append(cycle) }
                    continue
                }
                if !visited.contains(next) { visit(next) }
            }
            stack.removeLast()
            onStack.remove(node)
        }

        for layer in layers where !visited.contains(layer) { visit(layer) }
        return found
    }

    /// A rotation-independent key, so A→B→A and B→A→B are one cycle and the
    /// fingerprint does not depend on which file was read first.
    static func canonical(_ cycle: [String]) -> String {
        var nodes = cycle
        if nodes.count > 1, nodes.first == nodes.last { nodes.removeLast() }
        guard let minimum = nodes.min(), let offset = nodes.firstIndex(of: minimum) else {
            return cycle.joined(separator: ">")
        }
        let rotated = Array(nodes[offset...] + nodes[..<offset])
        return rotated.joined(separator: ">")
    }
}
