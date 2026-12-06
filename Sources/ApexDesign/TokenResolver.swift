import ApexCore
import ApexExperience
import Foundation

/// A token after every alias under it has been substituted and its value has
/// been type-checked.
public struct ResolvedToken: Codable, Sendable, Equatable {
    public var id: String
    public var value: DesignTokenValue
    /// The ids this token's value passed through, nearest first, empty when the
    /// token held a literal. Kept so a reader can see what a semantic token
    /// actually points at.
    public var referenceChain: [String]
    public var description: String?
    public var provenance: TokenProvenance

    public init(
        id: String,
        value: DesignTokenValue,
        referenceChain: [String] = [],
        description: String? = nil,
        provenance: TokenProvenance
    ) {
        self.id = id
        self.value = value
        self.referenceChain = referenceChain
        self.description = description
        self.provenance = provenance
    }

    public var type: DesignTokenType { value.type }
}

/// Bounds on resolution. Every one of these is a ceiling on work an inspected
/// project's own files can ask for.
public struct ResolutionLimits: Codable, Sendable, Equatable {
    /// Longest alias chain followed before the chain is reported too long.
    public var maximumChainLength: Int
    /// Deepest composite nesting substituted.
    public var maximumValueDepth: Int
    /// Most tokens resolved in one run.
    public var maximumTokens: Int

    public static let `default` = ResolutionLimits(maximumChainLength: 32, maximumValueDepth: 16, maximumTokens: 100_000)

    public init(maximumChainLength: Int = 32, maximumValueDepth: Int = 16, maximumTokens: Int = 100_000) {
        self.maximumChainLength = maximumChainLength
        self.maximumValueDepth = maximumValueDepth
        self.maximumTokens = maximumTokens
    }
}

/// What a resolution established.
///
/// `complete` is the only outcome from which a reader may conclude that every
/// declared reference resolved. The others exist so that a partial resolution
/// cannot be reported as a design system that validates.
public enum ResolutionOutcome: String, Codable, Sendable, CaseIterable {
    /// Every token resolved and type-checked.
    case complete
    /// Some tokens resolved; at least one did not, and each is named.
    case partial
    /// Nothing resolved: the document set had no usable token.
    case failed
    /// There was nothing to resolve.
    case empty

    public var establishesResolution: Bool { self == .complete }
}

/// The result of one resolution: the tokens that resolved, the ones that did
/// not, and the bounds that were in force.
public struct TokenResolution: Codable, Sendable, Equatable {
    public var outcome: ResolutionOutcome
    /// Sorted by id.
    public var tokens: [ResolvedToken]
    /// Ids that did not resolve, each with the reason, sorted by id.
    public var diagnostics: [TokenDiagnostic]
    public var theme: String?
    public var platform: DesignPlatform?
    public var limits: ResolutionLimits
    /// Tokens the parser produced, resolved or not.
    public var declaredCount: Int

    public init(
        outcome: ResolutionOutcome,
        tokens: [ResolvedToken],
        diagnostics: [TokenDiagnostic],
        theme: String? = nil,
        platform: DesignPlatform? = nil,
        limits: ResolutionLimits = .default,
        declaredCount: Int
    ) {
        self.outcome = outcome
        self.tokens = tokens
        self.diagnostics = diagnostics
        self.theme = theme
        self.platform = platform
        self.limits = limits
        self.declaredCount = declaredCount
    }

    public func token(id: String) -> ResolvedToken? { tokens.first { $0.id == id } }

    /// How many resolved tokens hold a literal value rather than an alias.
    public var literalCount: Int { tokens.count { $0.referenceChain.isEmpty } }
    public var aliasCount: Int { tokens.count { !$0.referenceChain.isEmpty } }
}

/// Substitutes aliases, then type-checks, deterministically.
///
/// There is no default anywhere in here. A token that cannot be resolved does
/// not become black, transparent, zero or the nearest declared value: it is
/// absent from `tokens` and present in `diagnostics`, which is the whole point
/// of returning both.
public enum TokenResolver {
    /// `{group.token}`, and nothing else: a bare `group.token` is a string.
    public static func referenceTarget(_ text: String) -> String? {
        guard text.hasPrefix("{"), text.hasSuffix("}"), text.count > 2 else { return nil }
        let inner = String(text.dropFirst().dropLast())
        guard !inner.isEmpty, !inner.contains("{"), !inner.contains("}") else { return nil }
        return inner
    }

    public static func resolve(
        _ documents: TokenDocumentSet,
        theme: DesignTheme? = nil,
        platform: DesignPlatform? = nil,
        limits: ResolutionLimits = .default
    ) -> TokenResolution {
        var diagnostics: [TokenDiagnostic] = []
        let declared = documents.tokens

        guard !declared.isEmpty else {
            return TokenResolution(
                outcome: .empty,
                tokens: [],
                diagnostics: documents.diagnostics,
                theme: theme?.id,
                platform: platform,
                limits: limits,
                declaredCount: 0
            )
        }
        guard declared.count <= limits.maximumTokens else {
            diagnostics.append(TokenDiagnostic(
                code: .invalidValue,
                source: documents.sources.first ?? "",
                pointer: "",
                message: "\(declared.count) tokens is over the \(limits.maximumTokens)-token resolution limit"
            ))
            return TokenResolution(
                outcome: .failed,
                tokens: [],
                diagnostics: documents.diagnostics + diagnostics,
                theme: theme?.id,
                platform: platform,
                limits: limits,
                declaredCount: declared.count
            )
        }

        // Overrides replace a token's written value before any substitution, so
        // an override may itself be an alias and a themed alias chain resolves
        // the same way a base one does.
        var byID: [String: ParsedToken] = [:]
        for token in declared { byID[token.id] = token }

        var overrideProvenance: [String: TokenProvenance] = [:]
        func applyOverrides(_ overrides: [String: DesignJSON], label: String, themeID: String?, platformID: DesignPlatform?) {
            for id in overrides.keys.sorted() {
                guard var token = byID[id] else {
                    diagnostics.append(TokenDiagnostic(
                        code: .unknownOverride,
                        tokenID: id,
                        source: label,
                        pointer: "/" + TokenDocumentParser.escape(id),
                        message: "overrides '\(id)', which no token document declares. The override was not applied."
                    ))
                    continue
                }
                token.raw = overrides[id] ?? .null
                var provenance = token.provenance
                provenance.theme = themeID
                provenance.platform = platformID
                token.provenance = provenance
                byID[id] = token
                overrideProvenance[id] = provenance
            }
        }

        if let theme {
            applyOverrides(theme.overrides, label: theme.id, themeID: theme.id, platformID: nil)
        }
        if let platform, let theme, let platformOverrides = theme.platformOverrides[platform.rawValue] {
            applyOverrides(platformOverrides, label: "\(theme.id)/\(platform.rawValue)", themeID: theme.id, platformID: platform)
        }

        var resolved: [String: ResolvedToken] = [:]
        var failed: Set<String> = []
        var inProgress: [String] = []

        /// Returns the token's resolved value, resolving what it points at
        /// first. `path` is the chain already being followed, which is what
        /// makes a cycle a cycle rather than a hang.
        func resolveToken(_ id: String) -> ResolvedToken? {
            if let done = resolved[id] { return done }
            if failed.contains(id) { return nil }
            guard let token = byID[id] else { return nil }

            if let cycleStart = inProgress.firstIndex(of: id) {
                let cycle = inProgress[cycleStart...] + [id]
                for member in cycle {
                    failed.insert(member)
                }
                diagnostics.append(TokenDiagnostic(
                    code: .referenceCycle,
                    tokenID: id,
                    source: token.provenance.source,
                    pointer: token.provenance.pointer,
                    message: "reference cycle: \(cycle.joined(separator: " -> ")). No value was produced for any token on it."
                ))
                return nil
            }
            guard inProgress.count < limits.maximumChainLength else {
                failed.insert(id)
                diagnostics.append(TokenDiagnostic(
                    code: .chainTooLong,
                    tokenID: id,
                    source: token.provenance.source,
                    pointer: token.provenance.pointer,
                    message: "alias chain longer than the \(limits.maximumChainLength)-link limit, starting at \(inProgress.first ?? id)"
                ))
                return nil
            }

            inProgress.append(id)
            defer { inProgress.removeLast() }

            var chain: [String] = []
            let substituted = substitute(token.raw, of: token, depth: 0, chain: &chain)
            guard let substituted else {
                failed.insert(id)
                return nil
            }

            let typed = TokenValueChecker.check(substituted, as: token.type, token: token, diagnostics: &diagnostics)
            guard let typed else {
                failed.insert(id)
                return nil
            }
            let result = ResolvedToken(
                id: id,
                value: typed,
                referenceChain: chain,
                description: token.description,
                provenance: overrideProvenance[id] ?? token.provenance
            )
            resolved[id] = result
            return result
        }

        /// Replaces every `{alias}` under a written value with the referenced
        /// token's written value, recursively, recording what it passed
        /// through.
        func substitute(
            _ node: DesignJSON,
            of token: ParsedToken,
            depth: Int,
            chain: inout [String]
        ) -> DesignJSON? {
            guard depth <= limits.maximumValueDepth else {
                diagnostics.append(TokenDiagnostic(
                    code: .invalidValue,
                    tokenID: token.id,
                    source: token.provenance.source,
                    pointer: token.provenance.pointer,
                    message: "the value nests deeper than the \(limits.maximumValueDepth)-level limit"
                ))
                return nil
            }
            switch node {
            case .string(let text):
                guard let target = referenceTarget(text) else { return node }
                guard let referenced = byID[target] else {
                    diagnostics.append(TokenDiagnostic(
                        code: .unknownAlias,
                        tokenID: token.id,
                        source: token.provenance.source,
                        pointer: token.provenance.pointer,
                        message: "references '{\(target)}', which no token document declares. No value was substituted."
                    ))
                    return nil
                }
                // A whole-value alias must agree in type; a slot alias inside a
                // composite is checked by the slot's own checker, because a
                // typography fontSize legitimately aliases a dimension.
                let wholeValue = depth == 0
                if wholeValue, !token.type.accepts(referenced.type) {
                    diagnostics.append(TokenDiagnostic(
                        code: .typeMismatch,
                        tokenID: token.id,
                        source: token.provenance.source,
                        pointer: token.provenance.pointer,
                        message: "is \(token.type.rawValue) but references '{\(target)}', which is \(referenced.type.rawValue). DTCG requires an alias to resolve to the same type and APEX does not coerce."
                    ))
                    return nil
                }
                // Resolved first, for its own sake: this is what detects a
                // cycle, enforces the chain limit and type-checks the far end
                // before anything is substituted here.
                guard resolveToken(target) != nil else {
                    if !diagnostics.contains(where: { $0.tokenID == token.id && $0.code == .referenceCycle }) {
                        diagnostics.append(TokenDiagnostic(
                            code: .unknownAlias,
                            tokenID: token.id,
                            source: token.provenance.source,
                            pointer: token.provenance.pointer,
                            message: "references '{\(target)}', which did not itself resolve. No value was substituted."
                        ))
                    }
                    return nil
                }
                chain.append(target)
                // Substituted rather than copied, and always: the referenced
                // token's written value may be another alias, or a composite
                // whose own slots are aliases. Returning it unsubstituted would
                // leave "{family.text}" in place, and a font family accepts a
                // string, so the wrong value would have type-checked.
                return substitute(referenced.raw, of: referenced, depth: depth, chain: &chain)
            case .array(let items):
                var output: [DesignJSON] = []
                for item in items {
                    guard let value = substitute(item, of: token, depth: depth + 1, chain: &chain) else { return nil }
                    output.append(value)
                }
                return .array(output)
            case .object(let members):
                var output: [String: DesignJSON] = [:]
                for key in members.keys.sorted() {
                    guard let value = substitute(members[key] ?? .null, of: token, depth: depth + 1, chain: &chain) else { return nil }
                    output[key] = value
                }
                return .object(output)
            case .number, .bool, .null:
                return node
            }
        }

        for token in declared.sorted(by: { $0.id < $1.id }) {
            _ = resolveToken(token.id)
        }

        let tokens = resolved.values.sorted { $0.id < $1.id }
        let outcome: ResolutionOutcome
        if tokens.isEmpty {
            outcome = .failed
        } else if tokens.count == declared.count, !documents.hasErrors {
            outcome = .complete
        } else {
            outcome = .partial
        }

        var all = documents.diagnostics + diagnostics
        all.sort { ($0.tokenID ?? "", $0.pointer, $0.code.rawValue) < ($1.tokenID ?? "", $1.pointer, $1.code.rawValue) }
        return TokenResolution(
            outcome: outcome,
            tokens: tokens,
            diagnostics: all,
            theme: theme?.id,
            platform: platform,
            limits: limits,
            declaredCount: declared.count
        )
    }
}

extension DesignJSON {
    /// True when this written value is nothing but an alias.
    var isAlias: Bool {
        guard let text = stringValue else { return false }
        return TokenResolver.referenceTarget(text) != nil
    }
}

public extension ResolutionLimits {
    /// A document may declare one bound and leave the rest at their defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ResolutionLimits.default
        self.init(
            maximumChainLength: try container.decodeIfPresent(Int.self, forKey: .maximumChainLength)
                ?? defaults.maximumChainLength,
            maximumValueDepth: try container.decodeIfPresent(Int.self, forKey: .maximumValueDepth)
                ?? defaults.maximumValueDepth,
            maximumTokens: try container.decodeIfPresent(Int.self, forKey: .maximumTokens)
                ?? defaults.maximumTokens
        )
    }
}
