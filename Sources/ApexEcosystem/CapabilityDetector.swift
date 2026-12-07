import ApexCore
import ApexDiscovery
import ApexSentinel
import Foundation

/// One thing APEX actually found, and what level of statement it is.
///
/// An observation carries its capability's `cannotEstablish` text, so a reader
/// cannot be handed the finding without the limits on it.
public struct CapabilityObservation: Codable, Sendable, Equatable {
    public var capabilityID: String
    public var platform: CapabilityPlatform
    public var level: CapabilityEvidenceLevel
    public var signal: CapabilitySignal
    /// Project-relative, already rewritten by the caller's redactor where one
    /// is in play.
    public var path: String
    public var line: Int?
    public var detail: String
    public var limitations: [String]

    public init(
        capabilityID: String,
        platform: CapabilityPlatform,
        level: CapabilityEvidenceLevel,
        signal: CapabilitySignal,
        path: String,
        line: Int? = nil,
        detail: String,
        limitations: [String] = []
    ) {
        self.capabilityID = capabilityID
        self.platform = platform
        self.level = level
        self.signal = signal
        self.path = path
        self.line = line
        self.detail = detail
        self.limitations = limitations
    }

    /// Deterministic order, so two runs over one tree produce identical
    /// reports.
    public static func ordered(_ observations: [CapabilityObservation]) -> [CapabilityObservation] {
        observations.sorted { lhs, rhs in
            if lhs.capabilityID != rhs.capabilityID { return lhs.capabilityID < rhs.capabilityID }
            if lhs.signal.kind.rawValue != rhs.signal.kind.rawValue {
                return lhs.signal.kind.rawValue < rhs.signal.kind.rawValue
            }
            if lhs.signal.value != rhs.signal.value { return lhs.signal.value < rhs.signal.value }
            if lhs.path != rhs.path { return lhs.path < rhs.path }
            return (lhs.line ?? 0) < (rhs.line ?? 0)
        }
    }
}

/// A document in scope that could not be read, and why. The reason a detection
/// is reported as incomplete rather than clean.
public struct CapabilityReadFailure: Codable, Sendable, Equatable {
    public var path: String
    public var reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

/// The documents one detection reads, resolved from the shared inventory.
///
/// Built from the inventory rather than from a filesystem walk: discovery runs
/// once, and a second walk is how a source file gets counted twice.
public struct CapabilityScope: Sendable {
    public var sources: [SourceFile]
    public var infoPlistPaths: [String]
    public var entitlementPaths: [String]
    public var privacyManifestPaths: [String]
    public var androidManifestPaths: [String]

    public init(
        sources: [SourceFile],
        infoPlistPaths: [String],
        entitlementPaths: [String],
        privacyManifestPaths: [String],
        androidManifestPaths: [String]
    ) {
        self.sources = sources
        self.infoPlistPaths = infoPlistPaths
        self.entitlementPaths = entitlementPaths
        self.privacyManifestPaths = privacyManifestPaths
        self.androidManifestPaths = androidManifestPaths
    }

    public static func make(inventory: ProjectInventory, component: ProjectComponent?) -> CapabilityScope {
        func scoped(_ paths: [String]) -> [String] {
            guard let component, component.relativePath != "." else { return paths.sorted() }
            let prefix = component.relativePath + "/"
            return paths.filter { $0.hasPrefix(prefix) }.sorted()
        }
        func named(_ name: String, in files: [DiscoveredFile]) -> [String] {
            scoped(files.map(\.path).filter { $0.hasSuffix("/" + name) || $0 == name })
        }

        var sources = inventory.productionSources + inventory.unclassifiedSources + inventory.testSources
        if let component {
            sources = sources.filter { $0.componentID == component.id }
        }

        return CapabilityScope(
            sources: sources.sorted { $0.path < $1.path },
            infoPlistPaths: named("Info.plist", in: inventory.configurationFiles),
            entitlementPaths: scoped(
                inventory.configurationFiles.map(\.path).filter { $0.hasSuffix(".entitlements") }
            ),
            privacyManifestPaths: named("PrivacyInfo.xcprivacy", in: inventory.configurationFiles),
            androidManifestPaths: named(EcosystemSignatures.androidManifest, in: inventory.manifests)
        )
    }

    public var configurationFileCount: Int {
        infoPlistPaths.count + entitlementPaths.count + privacyManifestPaths.count
            + androidManifestPaths.count
    }
}

/// What one detection established.
public struct CapabilityDetection: Codable, Sendable, Equatable {
    public var observations: [CapabilityObservation]
    /// Documents actually read, for the cost report.
    public var inspectedPaths: [String]
    public var unreadable: [CapabilityReadFailure]
    public var sourceFileCount: Int
    public var configurationFileCount: Int
    public var limitations: [String]

    public init(
        observations: [CapabilityObservation] = [],
        inspectedPaths: [String] = [],
        unreadable: [CapabilityReadFailure] = [],
        sourceFileCount: Int = 0,
        configurationFileCount: Int = 0,
        limitations: [String] = []
    ) {
        self.observations = observations
        self.inspectedPaths = inspectedPaths
        self.unreadable = unreadable
        self.sourceFileCount = sourceFileCount
        self.configurationFileCount = configurationFileCount
        self.limitations = limitations
    }

    /// True when something in scope could not be read, so an absent capability
    /// is not evidence of absence.
    public var isIncomplete: Bool { !unreadable.isEmpty }

    public var capabilityIDs: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for observation in observations where seen.insert(observation.capabilityID).inserted {
            result.append(observation.capabilityID)
        }
        return result.sorted()
    }

    public func observations(for capabilityID: String) -> [CapabilityObservation] {
        observations.filter { $0.capabilityID == capabilityID }
    }

    /// The evidence levels observed for a capability. Empty means `unknown`,
    /// which is not the same as absent.
    public func levels(for capabilityID: String) -> Set<CapabilityEvidenceLevel> {
        Set(observations(for: capabilityID).map(\.level))
    }
}

/// Matches catalogue signals against the documents in scope.
///
/// Read-only and offline, by construction: it is handed a `ProjectFileReader`,
/// which is bounded, reads each file once and refuses anything that resolves
/// outside the project root. It has no process runner, no network and no way to
/// reach a build system, which is exactly why every observation it produces
/// stops at `configuration_declaration`.
public enum CapabilityDetector {
    /// The limitation every detection carries, whatever it found.
    public static let detectionLimitation =
        "This is a read of files in a repository. Nothing here establishes that a capability is in the built product, available on a device, authorized by a user, or that any native code ran. Those are five separate levels and APEX reaches none of them."

    public static func detect(
        catalogue: [CapabilityDescriptor] = CapabilityCatalogue.all,
        scope: CapabilityScope,
        files: ProjectFileReader
    ) -> CapabilityDetection {
        var observations: [CapabilityObservation] = []
        var inspected: [String] = []
        var unreadable: [CapabilityReadFailure] = []

        let importSignals = index(catalogue, kinds: [.sourceImport])
        let plistSignals = index(catalogue, kinds: [.infoPlistKey])
        let entitlementSignals = index(catalogue, kinds: [.entitlementKey])
        let privacySignals = index(catalogue, kinds: [.privacyManifestKey])
        let permissionSignals = index(catalogue, kinds: [.manifestPermission])
        let featureSignals = index(catalogue, kinds: [.manifestFeature])
        let actionSignals = index(catalogue, kinds: [.manifestIntentAction])

        // MARK: source imports

        if !importSignals.isEmpty {
            for source in scope.sources {
                guard let language = SourceLexer.language(for: source.language) else { continue }
                switch files.text(at: source.path) {
                case .failure(let failure):
                    unreadable.append(
                        CapabilityReadFailure(path: source.path, reason: failure.describe)
                    )
                case .success(let text):
                    inspected.append(source.path)
                    let lines = SourceLexer(language: language).codeLines(of: text)
                    for statement in ImportExtractor.imports(in: lines, language: language) {
                        // An import of `androidx.work.WorkManager` carries
                        // `androidx.work`, so a library prefix matches without
                        // listing every class in it. `prefixes` ends with the
                        // whole module, so adding it again would double every
                        // single-segment match.
                        for candidate in statement.prefixes {
                            for match in importSignals[candidate] ?? [] {
                                observations.append(
                                    observation(
                                        match,
                                        path: source.path,
                                        line: statement.line,
                                        detail: "imports '\(statement.module)'"
                                    )
                                )
                            }
                        }
                    }
                }
            }
        }

        // MARK: Apple property lists

        func readPropertyList(
            _ paths: [String],
            signals: [String: [SignalMatch]],
            describe: (String, PropertyList.Value?) -> String
        ) {
            guard !signals.isEmpty else { return }
            for path in paths {
                switch files.text(at: path) {
                case .failure(let failure):
                    unreadable.append(CapabilityReadFailure(path: path, reason: failure.describe))
                case .success(let text):
                    switch PropertyList.read(text) {
                    case .failure(let failure):
                        unreadable.append(CapabilityReadFailure(path: path, reason: failure.describe))
                    case .success(let plist):
                        inspected.append(path)
                        for (key, value) in plist {
                            for match in signals[key] ?? [] where match.signal.matches(value: value) {
                                observations.append(
                                    observation(match, path: path, detail: describe(key, value))
                                )
                            }
                        }
                    }
                }
            }
        }

        readPropertyList(scope.infoPlistPaths, signals: plistSignals) { key, value in
            "declares '\(key)' = \(value?.shortDescription ?? "<absent>")"
        }
        readPropertyList(scope.entitlementPaths, signals: entitlementSignals) { key, value in
            "requests the entitlement '\(key)' = \(value?.shortDescription ?? "<absent>")"
        }
        readPropertyList(scope.privacyManifestPaths, signals: privacySignals) { key, _ in
            "declares '\(key)' in the privacy manifest"
        }

        // MARK: Android manifests

        if !permissionSignals.isEmpty || !featureSignals.isEmpty || !actionSignals.isEmpty {
            for path in scope.androidManifestPaths {
                switch files.text(at: path) {
                case .failure(let failure):
                    unreadable.append(CapabilityReadFailure(path: path, reason: failure.describe))
                case .success(let text):
                    switch AndroidManifestReader.read(text) {
                    case .failure(let failure):
                        unreadable.append(CapabilityReadFailure(path: path, reason: failure.describe))
                    case .success(let document):
                        inspected.append(path)
                        observations += androidObservations(
                            document: document,
                            path: path,
                            permissions: permissionSignals,
                            features: featureSignals,
                            actions: actionSignals
                        )
                    }
                }
            }
        }

        var limitations = [detectionLimitation]
        if !unreadable.isEmpty {
            limitations.append(
                "\(unreadable.count) document(s) in scope could not be read, so a capability absent from this detection may still be declared in one of them."
            )
        }

        return CapabilityDetection(
            observations: CapabilityObservation.ordered(observations),
            inspectedPaths: inspected.sorted(),
            unreadable: unreadable.sorted { $0.path < $1.path },
            sourceFileCount: scope.sources.count,
            configurationFileCount: scope.configurationFileCount,
            limitations: limitations
        )
    }

    // MARK: matching

    struct SignalMatch {
        let descriptor: CapabilityDescriptor
        let signal: CapabilitySignal
    }

    /// Signal value to the capabilities that claim it. One pass over the
    /// catalogue rather than a scan of 41 descriptors per import.
    private static func index(
        _ catalogue: [CapabilityDescriptor],
        kinds: Set<CapabilitySignalKind>
    ) -> [String: [SignalMatch]] {
        var result: [String: [SignalMatch]] = [:]
        for descriptor in catalogue {
            for signal in descriptor.signals where kinds.contains(signal.kind) {
                result[signal.value, default: []].append(
                    SignalMatch(descriptor: descriptor, signal: signal)
                )
            }
        }
        return result
    }

    private static func observation(
        _ match: SignalMatch,
        path: String,
        line: Int? = nil,
        detail: String
    ) -> CapabilityObservation {
        CapabilityObservation(
            capabilityID: match.descriptor.id,
            platform: match.descriptor.platform,
            level: match.signal.level,
            signal: match.signal,
            path: path,
            line: line,
            detail: detail,
            limitations: match.descriptor.cannotEstablish
        )
    }

    /// Walks a parsed manifest for the three element shapes the catalogue
    /// names. Bounded by the XML reader's own element and depth limits, so a
    /// manifest cannot make this recurse without bound.
    private static func androidObservations(
        document: AndroidManifestReader.Document,
        path: String,
        permissions: [String: [SignalMatch]],
        features: [String: [SignalMatch]],
        actions: [String: [SignalMatch]]
    ) -> [CapabilityObservation] {
        var result: [CapabilityObservation] = []

        for element in document.root.children(named: "uses-permission") {
            guard let name = element.attribute("android:name") else { continue }
            for match in permissions[name] ?? [] {
                result.append(
                    observation(match, path: path, detail: "declares <uses-permission android:name=\"\(name)\">")
                )
            }
        }
        for element in document.root.children(named: "uses-feature") {
            guard let name = element.attribute("android:name") else { continue }
            for match in features[name] ?? [] {
                result.append(
                    observation(match, path: path, detail: "declares <uses-feature android:name=\"\(name)\">")
                )
            }
        }
        guard !actions.isEmpty else { return result }
        for action in intentActions(in: document.root) {
            for match in actions[action] ?? [] {
                result.append(
                    observation(match, path: path, detail: "declares an intent filter for '\(action)'")
                )
            }
        }
        return result
    }

    /// Every `action` name under every `intent-filter`, plus the `android:name`
    /// of any service or receiver, which is how a Media3 session service or a
    /// messaging service is declared.
    private static func intentActions(in root: XMLNode) -> Set<String> {
        var found: Set<String> = []
        func walk(_ node: XMLNode) {
            if node.name == "intent-filter" {
                for action in node.children(named: "action") {
                    if let name = action.attribute("android:name") { found.insert(name) }
                }
            }
            if node.name == "service" || node.name == "receiver" || node.name == "provider" {
                if let name = node.attribute("android:name") { found.insert(name) }
            }
            for child in node.children { walk(child) }
        }
        walk(root)
        return found
    }
}
