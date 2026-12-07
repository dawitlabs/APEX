import ApexCore
import Foundation

/// What the owner says about one capability.
///
/// Three values, and no default. APEX ships no profile: there is no "social
/// app" preset and no list of capabilities every application ought to have,
/// because a product's requirements are the product's to state.
public enum CapabilityRequirement: String, Codable, Sendable, CaseIterable {
    /// The product needs it. Missing evidence fails the gate.
    case required
    /// The product may use it. Presence and absence are both reported, neither
    /// fails.
    case optional
    /// The product must not use it. Evidence of it fails the gate.
    case prohibited

    public static func parse(_ raw: String) throws -> CapabilityRequirement {
        guard let value = CapabilityRequirement(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown requirement '\(raw)'. Available: \(CapabilityRequirement.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return value
    }
}

/// One declaration in `.apex/capabilities.json`.
public struct CapabilityDeclaration: Codable, Sendable, Equatable {
    public var capability: String
    public var requirement: CapabilityRequirement
    /// Why, in the owner's words. Required for `required` and `prohibited`: a
    /// gate nobody can explain is a gate nobody maintains.
    public var rationale: String?
    /// A source import alone does not satisfy this declaration; a key in a
    /// property list or a manifest is needed too. Off by default, because for
    /// several capabilities there is no configuration key to find.
    public var requireConfigurationEvidence: Bool

    public init(
        capability: String,
        requirement: CapabilityRequirement,
        rationale: String? = nil,
        requireConfigurationEvidence: Bool = false
    ) {
        self.capability = capability
        self.requirement = requirement
        self.rationale = rationale
        self.requireConfigurationEvidence = requireConfigurationEvidence
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        capability = try container.decode(String.self, forKey: .capability)
        requirement = try container.decode(CapabilityRequirement.self, forKey: .requirement)
        rationale = try container.decodeIfPresent(String.self, forKey: .rationale)
        requireConfigurationEvidence = try container.decodeIfPresent(
            Bool.self, forKey: .requireConfigurationEvidence
        ) ?? false
    }
}

/// `.apex/capabilities.json`: what the product requires, may use, and must not.
///
/// A separate document from `.apex/config.json` for the same reason
/// `.apex/experience.json` and `.apex/design.json` are: it is owned by whoever
/// owns the product's native integrations, it is long, and a project with no
/// native integration should not have to carry an empty section for it.
public struct CapabilityPolicy: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/capabilities.json"

    public var schemaVersion: Int
    public var declarations: [CapabilityDeclaration]

    public init(
        schemaVersion: Int = CapabilityPolicy.currentSchemaVersion,
        declarations: [CapabilityDeclaration] = []
    ) {
        self.schemaVersion = schemaVersion
        self.declarations = declarations
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        declarations = try container.decodeIfPresent(
            [CapabilityDeclaration].self, forKey: .declarations
        ) ?? []
    }

    public func declaration(for capabilityID: String) -> CapabilityDeclaration? {
        declarations.first { $0.capability == capabilityID }
    }

    public var requiredCapabilities: [String] {
        declarations.filter { $0.requirement == .required }.map(\.capability).sorted()
    }

    public var prohibitedCapabilities: [String] {
        declarations.filter { $0.requirement == .prohibited }.map(\.capability).sorted()
    }

    /// Declarations naming a capability this build has no descriptor for.
    ///
    /// Not an error: an id APEX does not know stays unknown, is reported as
    /// unknown, and withholds assurance. Refusing the document would make a
    /// policy written for a newer APEX unreadable by an older one, and
    /// pretending the capability is absent would be worse.
    public func unknownCapabilities(
        catalogue: Set<String> = CapabilityCatalogue.identifiers
    ) -> [String] {
        declarations.map(\.capability).filter { !catalogue.contains($0) }.sorted()
    }

    public func validated() throws -> CapabilityPolicy {
        guard Self.supportedSchemaVersions.contains(schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: schemaVersion, supported: Self.currentSchemaVersion)
        }
        var seen: Set<String> = []
        for declaration in declarations {
            guard !declaration.capability.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "\(Self.defaultRelativePath): a declaration needs a capability id. Run 'apex ecosystem list' for the catalogue"
                )
            }
            guard seen.insert(declaration.capability).inserted else {
                throw ApexError.configurationInvalid(
                    reason: "\(Self.defaultRelativePath): '\(declaration.capability)' is declared twice"
                )
            }
            if declaration.requirement != .optional {
                let rationale = declaration.rationale?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !rationale.isEmpty else {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): '\(declaration.capability)' is \(declaration.requirement.rawValue) and needs a rationale. A gate nobody can explain is a gate nobody maintains"
                    )
                }
            }
            if declaration.requirement == .prohibited, declaration.requireConfigurationEvidence {
                throw ApexError.configurationInvalid(
                    reason: "\(Self.defaultRelativePath): '\(declaration.capability)' is prohibited, so requireConfigurationEvidence has no meaning: any evidence at all fails it"
                )
            }
        }
        return self
    }

    public static func decode(from data: Data) throws -> CapabilityPolicy {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(
                reason: "\(defaultRelativePath) is not valid APEX JSON (expected an object with schemaVersion)"
            )
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        let policy: CapabilityPolicy
        do {
            policy = try ApexJSON.decoder().decode(CapabilityPolicy.self, from: data)
        } catch let error as DecodingError {
            throw ApexError.configurationInvalid(
                reason: "\(defaultRelativePath) is malformed: \(DecodingDiagnostic.describe(error))"
            )
        }
        return try policy.validated()
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }

    public static func load(
        projectRoot: URL,
        relativePath: String = CapabilityPolicy.defaultRelativePath
    ) throws -> CapabilityPolicy? {
        let url = projectRoot.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ApexError.unreadable(path: url.path, reason: error.localizedDescription)
        }
        return try decode(from: data)
    }
}
