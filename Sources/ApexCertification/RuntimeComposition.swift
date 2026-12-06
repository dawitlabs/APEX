import ApexCore
import Foundation

/// What the application is built out of, at runtime.
///
/// The product owner declares this; APEX looks for evidence relevant to the
/// declaration. Hybrid is **not** a defect: plenty of good applications embed
/// a JavaScript or Dart runtime on purpose, and a tool that reported one as a
/// problem would be enforcing a taste rather than a requirement. What APEX
/// reports is whether what it found matches what the owner said to expect.
public enum RuntimeComposition: String, Codable, Sendable, CaseIterable {
    /// No embedded cross-platform runtime is expected.
    case nativeOnly = "native_only"
    case reactNative = "react_native"
    case flutter
    /// A cross-platform runtime is expected alongside substantial native code.
    case hybrid
    /// The owner has not said.
    case unspecified

    public static func parse(_ raw: String) throws -> RuntimeComposition {
        let normalized = raw.lowercased().replacingOccurrences(of: "-", with: "_")
        guard let value = RuntimeComposition(rawValue: normalized) else {
            throw ApexError.invalidArgument(
                "unknown runtime composition '\(raw)'. Available: \(allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return value
    }
}

/// The kind of thing that suggested a runtime.
public enum RuntimeSignalKind: String, Codable, Sendable, CaseIterable {
    case embeddedFramework = "embedded_framework"
    case nativeLibrary = "native_library"
    case javaScriptBundle = "javascript_bundle"
    case runtimeResource = "runtime_resource"
    case dexClass = "dex_class"
}

public struct RuntimeSignal: Codable, Sendable, Equatable {
    public var kind: RuntimeSignalKind
    /// The entry that was found, as the artifact spells it.
    public var name: String
    /// What its presence is consistent with. Consistency, not proof: a
    /// framework name can be renamed, vendored or statically linked away.
    public var suggests: RuntimeComposition

    public init(kind: RuntimeSignalKind, name: String, suggests: RuntimeComposition) {
        self.kind = kind
        self.name = name
        self.suggests = suggests
    }
}

/// Whether what was found matches what was declared.
public enum CompositionVerdict: String, Codable, Sendable, CaseIterable {
    /// The signals found are consistent with the declaration.
    case consistent
    /// A signal was found that the declaration does not allow for.
    case inconsistent
    /// Nothing contradicted the declaration and nothing confirmed it, which is
    /// the usual result of looking for the absence of a runtime.
    case inconclusive
    /// No composition was declared, so there was nothing to compare against.
    case notDeclared = "not_declared"
}

/// What APEX found, and what finding nothing does and does not mean.
///
/// ## The characteristic mistake, stated once
///
/// **An absent framework name is not an absent runtime.** React Native can be
/// statically linked into the main executable, vendored under another name, or
/// shipped as a merged framework; the JavaScript bundle can be embedded in a
/// resource APEX does not decode, downloaded at first launch, or compiled with
/// Hermes into a `.hbc` whose name somebody chose. So a declaration of
/// `native_only` with no signals found is `inconclusive`, never `consistent`.
/// The verdict that can be reached positively is the other one: a signal found
/// where the declaration does not allow for it is `inconsistent`, and that is
/// actionable.
public struct RuntimeCompositionEvidence: Codable, Sendable, Equatable {
    public var declared: RuntimeComposition
    public var verdict: CompositionVerdict
    public var signals: [RuntimeSignal]
    /// Frameworks the owner approved by name, which are never reported as
    /// unexpected.
    public var approvedFrameworks: [String]
    /// Embedded frameworks that are neither approved nor part of the declared
    /// composition.
    public var unexpectedFrameworks: [String]
    public var limitations: [String]

    public init(
        declared: RuntimeComposition,
        verdict: CompositionVerdict,
        signals: [RuntimeSignal] = [],
        approvedFrameworks: [String] = [],
        unexpectedFrameworks: [String] = [],
        limitations: [String] = []
    ) {
        self.declared = declared
        self.verdict = verdict
        self.signals = signals
        self.approvedFrameworks = approvedFrameworks
        self.unexpectedFrameworks = unexpectedFrameworks
        self.limitations = limitations
    }

    public static let staticLinkageLimitation =
        "An absent framework name is not an absent runtime. A cross-platform runtime can be statically linked into the main executable, vendored under another name, merged into one framework, or have its bundle downloaded at first launch, and none of those leaves the name APEX looks for."

    public static let hybridIsNotDefectiveLimitation =
        "A hybrid architecture is not a defect. APEX reports whether what it found matches what the owner declared, and nothing else."

    public static let notDecodedLimitation =
        "No executable was disassembled and no resource archive was decoded. The signals here are entry names and bundle structure."
}

/// Classifies artifact entries into runtime signals.
///
/// The name lists are deliberately short and deliberately not exhaustive: each
/// one is a name that, when present, is strong evidence for a runtime, and the
/// absence of all of them is evidence of nothing.
public enum RuntimeCompositionDetector {
    /// Entry-name fragments that indicate React Native, and why. Matching is
    /// case-insensitive on the path's last component or a directory name.
    static let reactNativeMarkers = [
        "React.framework", "hermes.framework", "libreactnative.so",
        "libreactnativejni.so", "libhermes.so", "libjsc.so",
        "main.jsbundle", "index.android.bundle", "libjscexecutor.so",
    ]

    static let flutterMarkers = [
        "Flutter.framework", "App.framework", "libflutter.so",
        "libapp.so", "flutter_assets", "kernel_blob.bin",
    ]

    /// Every name a framework entry can carry that is part of a declared
    /// composition rather than an extra.
    static func composition(of name: String) -> RuntimeComposition? {
        let lowered = name.lowercased()
        if reactNativeMarkers.contains(where: { lowered.contains($0.lowercased()) }) { return .reactNative }
        if flutterMarkers.contains(where: { lowered.contains($0.lowercased()) }) { return .flutter }
        return nil
    }

    static func kind(of name: String) -> RuntimeSignalKind {
        let lowered = name.lowercased()
        if lowered.hasSuffix(".jsbundle") || lowered.hasSuffix(".bundle") && lowered.contains("index.android") {
            return .javaScriptBundle
        }
        if lowered.hasSuffix(".so") { return .nativeLibrary }
        if lowered.contains(".framework") { return .embeddedFramework }
        if lowered.hasSuffix(".bin") || lowered.contains("flutter_assets") { return .runtimeResource }
        return .runtimeResource
    }

    /// `names` are artifact entry paths: embedded frameworks, native
    /// libraries, bundle resources.
    public static func evaluate(
        declared: RuntimeComposition,
        entryNames: [String],
        embeddedFrameworks: [String],
        approvedFrameworks: [String]
    ) -> RuntimeCompositionEvidence {
        var signals: [RuntimeSignal] = []
        var seen: Set<String> = []
        for name in entryNames.sorted() {
            guard let suggests = composition(of: name), seen.insert(name).inserted else { continue }
            signals.append(RuntimeSignal(kind: kind(of: name), name: name, suggests: suggests))
        }

        let approved = Set(approvedFrameworks)
        let partOfDeclared: Set<String> = Set(
            embeddedFrameworks.filter { framework in
                guard let suggests = composition(of: framework) else { return false }
                return suggests == declared || declared == .hybrid
            }
        )
        let unexpected = embeddedFrameworks
            .filter { !approved.contains($0) && !approved.contains(($0 as NSString).lastPathComponent) }
            .filter { !partOfDeclared.contains($0) }
            .sorted()

        let found = Set(signals.map(\.suggests))
        let verdict: CompositionVerdict
        switch declared {
        case .unspecified:
            verdict = .notDeclared
        case .nativeOnly:
            // Finding a runtime refutes the declaration. Finding none cannot
            // confirm it, for the reason in `staticLinkageLimitation`.
            verdict = found.isEmpty ? .inconclusive : .inconsistent
        case .reactNative, .flutter:
            if found.contains(declared) {
                verdict = found.subtracting([declared]).isEmpty ? .consistent : .inconsistent
            } else {
                verdict = .inconclusive
            }
        case .hybrid:
            verdict = found.isEmpty ? .inconclusive : .consistent
        }

        var limitations = [
            RuntimeCompositionEvidence.staticLinkageLimitation,
            RuntimeCompositionEvidence.hybridIsNotDefectiveLimitation,
            RuntimeCompositionEvidence.notDecodedLimitation,
        ]
        if !unexpected.isEmpty, approvedFrameworks.isEmpty {
            limitations.append(
                "No approved framework list was declared, so every embedded framework that is not part of the declared composition is reported as unexpected. Declare approvedFrameworks to narrow this."
            )
        }

        return RuntimeCompositionEvidence(
            declared: declared,
            verdict: verdict,
            signals: signals,
            approvedFrameworks: approvedFrameworks.sorted(),
            unexpectedFrameworks: unexpected,
            limitations: limitations
        )
    }
}
