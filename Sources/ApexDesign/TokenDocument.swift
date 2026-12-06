import ApexCore
import ApexExperience
import Foundation

/// What a token document diagnostic is about.
public enum TokenDiagnosticCode: String, Codable, Sendable, CaseIterable {
    /// A token object carries no `$value`.
    case missingValue = "missing-value"
    /// `$type` names something the format does not define.
    case unknownType = "unknown-type"
    /// `$type` names a DTCG type this build does not implement.
    case unsupportedType = "unsupported-type"
    /// Neither the token nor any ancestor group declares a `$type`.
    case undeclaredType = "undeclared-type"
    /// A group or token name the format forbids.
    case invalidName = "invalid-name"
    /// Two documents, or two groups, produced the same token id.
    case duplicateToken = "duplicate-token"
    /// `$value` has the wrong shape for its `$type`.
    case invalidValue = "invalid-value"
    /// A dimension or duration unit the build does not accept.
    case invalidUnit = "invalid-unit"
    /// A colour in a space APEX will not convert from.
    case unsupportedColorSpace = "unsupported-color-space"
    /// An alias naming a token that does not exist.
    case unknownAlias = "unknown-alias"
    /// An alias chain that returns to a token already on it.
    case referenceCycle = "reference-cycle"
    /// An alias chain longer than the configured limit.
    case chainTooLong = "chain-too-long"
    /// An alias resolving to a token of another type.
    case typeMismatch = "type-mismatch"
    /// A theme or platform override naming a token the base document lacks.
    case unknownOverride = "unknown-override"
    /// A document-level key the format reserves and this build ignores.
    case ignoredKey = "ignored-key"

    /// Whether a document carrying this diagnostic has been parsed or not. A
    /// warning leaves a usable token set; an error does not.
    public var isError: Bool {
        switch self {
        case .ignoredKey: return false
        case .missingValue, .unknownType, .unsupportedType, .undeclaredType, .invalidName,
             .duplicateToken, .invalidValue, .invalidUnit, .unsupportedColorSpace, .unknownAlias,
             .referenceCycle, .chainTooLong, .typeMismatch, .unknownOverride:
            return true
        }
    }
}

/// One thing wrong with a token document, with where it was written.
public struct TokenDiagnostic: Codable, Sendable, Equatable {
    public var code: TokenDiagnosticCode
    /// The dotted token id, when the problem belongs to one token.
    public var tokenID: String?
    /// The document this came from, project-relative.
    public var source: String
    /// A JSON pointer into that document.
    public var pointer: String
    public var message: String

    public init(
        code: TokenDiagnosticCode,
        tokenID: String? = nil,
        source: String,
        pointer: String,
        message: String
    ) {
        self.code = code
        self.tokenID = tokenID
        self.source = source
        self.pointer = pointer
        self.message = message
    }

    public var isError: Bool { code.isError }
}

/// Where a token came from, kept on the token and on every value derived from
/// it. A resolved value whose provenance is lost is a number nobody can check.
public struct TokenProvenance: Codable, Sendable, Equatable {
    /// Project-relative path of the document that declared it.
    public var source: String
    /// JSON pointer to the token object inside it.
    public var pointer: String
    /// The theme whose override supplied the value, when one did.
    public var theme: String?
    /// The platform whose override supplied the value, when one did.
    public var platform: DesignPlatform?

    public init(source: String, pointer: String, theme: String? = nil, platform: DesignPlatform? = nil) {
        self.source = source
        self.pointer = pointer
        self.theme = theme
        self.platform = platform
    }
}

/// A token exactly as written: its declared type and its `$value` before any
/// alias under it has been substituted.
public struct ParsedToken: Codable, Sendable, Equatable {
    /// Dotted path from the document root, which is the token's identity.
    public var id: String
    public var type: DesignTokenType
    /// Written shape of `$value`, aliases included.
    public var raw: DesignJSON
    public var description: String?
    /// `$extensions`, kept verbatim and never interpreted. A token document is
    /// project-controlled input: nothing here is evaluated, executed or used to
    /// choose a code path.
    public var extensions: DesignJSON?
    public var provenance: TokenProvenance
    /// True when `$type` was inherited from an ancestor group rather than
    /// written on the token.
    public var typeInherited: Bool

    public init(
        id: String,
        type: DesignTokenType,
        raw: DesignJSON,
        description: String? = nil,
        extensions: DesignJSON? = nil,
        provenance: TokenProvenance,
        typeInherited: Bool = false
    ) {
        self.id = id
        self.type = type
        self.raw = raw
        self.description = description
        self.extensions = extensions
        self.provenance = provenance
        self.typeInherited = typeInherited
    }
}

/// A parsed token document set: the tokens, in a deterministic order, and
/// everything that went wrong.
///
/// Both halves always come back. A document with one bad token still yields the
/// rest, and the bad one is named: discarding it silently is the failure mode
/// this type exists to prevent.
public struct TokenDocumentSet: Codable, Sendable, Equatable {
    /// Sorted by id, which is what makes a resolution reproducible.
    public var tokens: [ParsedToken]
    public var diagnostics: [TokenDiagnostic]
    /// Project-relative paths actually read.
    public var sources: [String]

    public init(tokens: [ParsedToken], diagnostics: [TokenDiagnostic], sources: [String]) {
        self.tokens = tokens
        self.diagnostics = diagnostics
        self.sources = sources
    }

    public var errors: [TokenDiagnostic] { diagnostics.filter(\.isError) }
    public var hasErrors: Bool { diagnostics.contains(where: \.isError) }

    public func token(id: String) -> ParsedToken? { tokens.first { $0.id == id } }
}

/// Parses the Design Tokens Community Group format, 2025.10, over the subset
/// `DesignTokenType` declares.
///
/// Two things it deliberately does not do: it does not infer a type from a
/// value's shape, because a hex string and a font family are both strings and a
/// guess there silently changes what gets validated; and it does not drop an
/// unsupported type, because a design system where half the tokens quietly
/// vanished audits green.
public enum TokenDocumentParser {
    /// Keys the format reserves at group level. `$type`, `$value`,
    /// `$description` and `$extensions` are read; the rest are recorded as
    /// ignored rather than silently passed over.
    static let readKeys: Set<String> = ["$type", "$value", "$description", "$extensions"]

    /// Names DTCG forbids: the separator, the alias delimiters and the sigil.
    static let forbiddenNameCharacters: Set<Character> = ["{", "}", ".", "$"]

    public static func parse(_ document: DesignJSON, source: String) -> TokenDocumentSet {
        var tokens: [ParsedToken] = []
        var diagnostics: [TokenDiagnostic] = []
        var seen: Set<String> = []

        func walk(_ node: DesignJSON, path: [String], pointer: String, inheritedType: (DesignTokenType, Bool)?) {
            guard let object = node.objectValue else {
                diagnostics.append(TokenDiagnostic(
                    code: .invalidValue,
                    source: source,
                    pointer: pointer,
                    message: "expected a group or token object, found \(node.typeName)"
                ))
                return
            }

            // A $type on this node applies to it and to everything under it.
            var scopeType = inheritedType
            var typeDeclaredHere = false
            if let rawType = object["$type"] {
                guard let name = rawType.stringValue else {
                    diagnostics.append(TokenDiagnostic(
                        code: .unknownType,
                        source: source,
                        pointer: pointer + "/$type",
                        message: "$type must be a string, found \(rawType.typeName)"
                    ))
                    return
                }
                if let resolved = DesignTokenType(rawValue: name) {
                    scopeType = (resolved, false)
                    typeDeclaredHere = true
                } else if DesignTokenType.recognisedButUnsupported.contains(name) {
                    diagnostics.append(TokenDiagnostic(
                        code: .unsupportedType,
                        tokenID: path.isEmpty ? nil : path.joined(separator: "."),
                        source: source,
                        pointer: pointer + "/$type",
                        message: "'\(name)' is a DTCG type this build does not implement. Nothing under this group was parsed; it is reported rather than skipped."
                    ))
                    return
                } else {
                    diagnostics.append(TokenDiagnostic(
                        code: .unknownType,
                        tokenID: path.isEmpty ? nil : path.joined(separator: "."),
                        source: source,
                        pointer: pointer + "/$type",
                        message: "'\(name)' is not a DTCG token type. Supported: \(DesignTokenType.allCases.map(\.rawValue).sorted().joined(separator: ", "))"
                    ))
                    return
                }
            }

            if object["$value"] != nil {
                let id = path.joined(separator: ".")
                guard !path.isEmpty else {
                    diagnostics.append(TokenDiagnostic(
                        code: .invalidName,
                        source: source,
                        pointer: pointer,
                        message: "the document root carries a $value, so it is neither a group nor a named token"
                    ))
                    return
                }
                guard let (type, inherited) = scopeType else {
                    diagnostics.append(TokenDiagnostic(
                        code: .undeclaredType,
                        tokenID: id,
                        source: source,
                        pointer: pointer,
                        message: "no $type on this token or any group above it. APEX does not infer a type from the value's shape."
                    ))
                    return
                }
                guard seen.insert(id).inserted else {
                    diagnostics.append(TokenDiagnostic(
                        code: .duplicateToken,
                        tokenID: id,
                        source: source,
                        pointer: pointer,
                        message: "a token with this id was already declared. Neither declaration is preferred; the first is kept and this one is reported."
                    ))
                    return
                }
                tokens.append(ParsedToken(
                    id: id,
                    type: type,
                    raw: object["$value"] ?? .null,
                    description: object["$description"]?.stringValue,
                    extensions: object["$extensions"],
                    provenance: TokenProvenance(source: source, pointer: pointer),
                    typeInherited: inherited && !typeDeclaredHere
                ))
                return
            }

            // A group: everything that is not a reserved key is a child, in
            // sorted order so two runs over the same document agree.
            for key in object.keys.sorted() {
                if key.hasPrefix("$") {
                    if !readKeys.contains(key) {
                        diagnostics.append(TokenDiagnostic(
                            code: .ignoredKey,
                            source: source,
                            pointer: pointer + "/" + escape(key),
                            message: "'\(key)' is a reserved key this build does not read. It was not interpreted."
                        ))
                    }
                    continue
                }
                let invalid: Character? = key.first { forbiddenNameCharacters.contains($0) }
                if let invalid {
                    diagnostics.append(TokenDiagnostic(
                        code: .invalidName,
                        tokenID: (path + [key]).joined(separator: "."),
                        source: source,
                        pointer: pointer + "/" + escape(key),
                        message: "the name '\(key)' contains '\(invalid)', which DTCG reserves. Nothing under it was parsed."
                    ))
                    continue
                }
                var childType: (DesignTokenType, Bool)?
                if let scopeType { childType = (scopeType.0, true) }
                walk(
                    object[key] ?? .null,
                    path: path + [key],
                    pointer: pointer + "/" + escape(key),
                    inheritedType: childType
                )
            }
        }

        walk(document, path: [], pointer: "", inheritedType: nil)
        tokens.sort { $0.id < $1.id }
        diagnostics.sort { ($0.pointer, $0.code.rawValue) < ($1.pointer, $1.code.rawValue) }
        return TokenDocumentSet(tokens: tokens, diagnostics: diagnostics, sources: [source])
    }

    /// Merges parsed sets, reporting a token declared in two documents rather
    /// than letting the later one win.
    public static func merge(_ sets: [TokenDocumentSet]) -> TokenDocumentSet {
        var tokens: [ParsedToken] = []
        var diagnostics: [TokenDiagnostic] = []
        var sources: [String] = []
        var byID: [String: ParsedToken] = [:]

        for set in sets {
            diagnostics += set.diagnostics
            sources += set.sources
            for token in set.tokens {
                if let existing = byID[token.id] {
                    diagnostics.append(TokenDiagnostic(
                        code: .duplicateToken,
                        tokenID: token.id,
                        source: token.provenance.source,
                        pointer: token.provenance.pointer,
                        message: "already declared in \(existing.provenance.source). The first declaration is kept and this one is reported; APEX does not choose between two documents."
                    ))
                    continue
                }
                byID[token.id] = token
                tokens.append(token)
            }
        }
        tokens.sort { $0.id < $1.id }
        diagnostics.sort { ($0.source, $0.pointer, $0.code.rawValue) < ($1.source, $1.pointer, $1.code.rawValue) }
        return TokenDocumentSet(tokens: tokens, diagnostics: diagnostics, sources: sources.sorted())
    }

    /// RFC 6901 pointer escaping.
    static func escape(_ component: String) -> String {
        component.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
    }
}
