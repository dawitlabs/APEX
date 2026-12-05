import ApexCore
import Foundation

/// Turns the files one walk found into components, and assigns every source to
/// exactly one of them.
///
/// Component roots come from manifests that are observed on disk. What a
/// component *is* is decided from plugin declarations read as text where they
/// are statically visible, and from directory conventions where they are not;
/// the two are recorded with different bases and are never merged.
struct ComponentDetector {
    let root: URL
    let walker: Walker

    /// Which build system owns a source file when several components share a
    /// directory. Fixed order, so assignment is deterministic.
    static func ownershipPriority(_ buildSystem: BuildSystem) -> Int {
        switch buildSystem {
        case .swiftpm: return 0
        case .gradle: return 1
        case .maven: return 2
        case .xcode: return 3
        case .cocoapods: return 4
        case .carthage: return 5
        case .unknown: return 9
        }
    }

    // MARK: Detection

    func detect() -> [ProjectComponent] {
        var components: [ProjectComponent] = []
        var manifestsByDirectory: [String: [FoundManifest]] = [:]
        for manifest in walker.foundManifests {
            manifestsByDirectory[manifest.directory, default: []].append(manifest)
        }

        for (directory, manifests) in manifestsByDirectory {
            let names = Set(manifests.map(\.name))

            if names.contains(EcosystemSignatures.swiftPackageManifest) {
                components.append(makeComponent(
                    buildSystem: .swiftpm,
                    classification: .swiftPackage,
                    directory: directory,
                    ecosystem: .swift,
                    targetPlatforms: [.unknown],
                    evidence: [ClassificationEvidence(
                        basis: .observed,
                        path: join(directory, EcosystemSignatures.swiftPackageManifest),
                        detail: "Package.swift exists; its declared targets are not read without evaluating it"
                    )]
                ))
            }
            if names.contains("Podfile") {
                components.append(makeComponent(
                    buildSystem: .cocoapods,
                    classification: .cocoaPods,
                    directory: directory,
                    ecosystem: .swift,
                    targetPlatforms: [.apple],
                    evidence: [ClassificationEvidence(basis: .observed, path: join(directory, "Podfile"), detail: "Podfile exists")]
                ))
            }
            if names.contains("Cartfile") {
                components.append(makeComponent(
                    buildSystem: .carthage,
                    classification: .carthage,
                    directory: directory,
                    ecosystem: .swift,
                    targetPlatforms: [.apple],
                    evidence: [ClassificationEvidence(basis: .observed, path: join(directory, "Cartfile"), detail: "Cartfile exists")]
                ))
            }
            if names.contains(EcosystemSignatures.mavenManifest) {
                components.append(makeComponent(
                    buildSystem: .maven,
                    classification: .mavenProject,
                    directory: directory,
                    ecosystem: nil,
                    targetPlatforms: [.jvm],
                    evidence: [ClassificationEvidence(
                        basis: .observed,
                        path: join(directory, EcosystemSignatures.mavenManifest),
                        detail: "pom.xml exists. Maven is detected only; APEX has no Maven adapter and verifies nothing here"
                    )]
                ))
            }
            if let gradle = gradleComponent(directory: directory, manifests: manifests) {
                components.append(gradle)
            }
        }

        for project in walker.xcodeProjects {
            components.append(makeComponent(
                buildSystem: .xcode,
                classification: .xcodeProject,
                directory: Walker.parentDirectory(of: project.path),
                qualifier: URL(fileURLWithPath: project.path).lastPathComponent,
                ecosystem: .swift,
                targetPlatforms: [.apple],
                evidence: [ClassificationEvidence(
                    basis: .observed,
                    path: project.path,
                    detail: "an .xcodeproj bundle exists; its targets are declared inside it and are not parsed"
                )]
            ))
        }
        for workspace in walker.xcodeWorkspaces {
            components.append(makeComponent(
                buildSystem: .xcode,
                classification: .xcodeWorkspace,
                directory: Walker.parentDirectory(of: workspace.path),
                qualifier: URL(fileURLWithPath: workspace.path).lastPathComponent,
                ecosystem: .swift,
                targetPlatforms: [.apple],
                evidence: [ClassificationEvidence(basis: .observed, path: workspace.path, detail: "an .xcworkspace bundle exists")]
            ))
        }

        // Two bundles in one directory would otherwise produce one id twice.
        var seen: Set<String> = []
        return components.filter { seen.insert($0.id).inserted }
    }

    /// AndroidManifest.xml paths this component owns: those at or below its
    /// directory whose *nearest* enclosing Gradle directory is this one. In a
    /// multi-module build, app/src/main/AndroidManifest.xml belongs to app and
    /// not also to the settings-only root above it.
    private func androidManifestPaths(under directory: String, gradleDirectories: Set<String>) -> [String] {
        walker.foundManifests
            .filter { $0.name == EcosystemSignatures.androidManifest }
            .map(\.directory)
            .filter { nearestGradleDirectory(of: $0, in: gradleDirectories) == directory }
            .map { join($0, EcosystemSignatures.androidManifest) }
    }

    private func nearestGradleDirectory(of directory: String, in gradleDirectories: Set<String>) -> String? {
        var candidate = directory
        while true {
            if gradleDirectories.contains(candidate) { return candidate }
            guard candidate != "." else { return nil }
            guard let slash = candidate.lastIndex(of: "/") else {
                candidate = "."
                continue
            }
            candidate = String(candidate[candidate.startIndex..<slash])
        }
    }

    /// Directories that declare a Gradle build or module, used to decide which
    /// component an AndroidManifest belongs to.
    private var gradleDirectories: Set<String> {
        Set(
            walker.foundManifests
                .filter {
                    EcosystemSignatures.gradleSettingsNames.contains($0.name)
                        || EcosystemSignatures.gradleBuildNames.contains($0.name)
                }
                .map(\.directory)
        )
    }

    private func gradleComponent(directory: String, manifests: [FoundManifest]) -> ProjectComponent? {
        let names = Set(manifests.map(\.name))
        let settings = EcosystemSignatures.gradleSettingsNames.intersection(names).sorted().first
        let buildScript = EcosystemSignatures.gradleBuildNames.intersection(names).sorted().first
        guard settings != nil || buildScript != nil else { return nil }
        // An AndroidManifest.xml lives under a module's source set, not beside
        // its build script, so it is looked for below this directory. It never
        // declares a component of its own: a manifest in app/src/main is part
        // of the component rooted at app.
        let androidManifests = androidManifestPaths(under: directory, gradleDirectories: gradleDirectories)
        let hasAndroidManifest = !androidManifests.isEmpty

        var evidence: [ClassificationEvidence] = []
        if let settings {
            evidence.append(ClassificationEvidence(
                basis: .observed, path: join(directory, settings),
                detail: "\(settings) exists, so this directory is a Gradle build root"
            ))
        }
        if let buildScript {
            evidence.append(ClassificationEvidence(
                basis: .observed, path: join(directory, buildScript),
                detail: "\(buildScript) exists. A Gradle build script does not by itself say what is built"
            ))
        }

        var classification: ComponentClassification = .gradleBuild
        var platforms: [TargetPlatform] = [.unknown]

        let scriptText = manifests
            .first { EcosystemSignatures.gradleBuildNames.contains($0.name) }
            .flatMap { EcosystemSignatures.readBoundedText(at: $0.absoluteURL) }
        if buildScript != nil, scriptText == nil {
            evidence.append(ClassificationEvidence(
                basis: .observed, path: join(directory, buildScript ?? ""),
                detail: "the build script could not be read, so no plugin declaration was looked for"
            ))
        }

        let sourceSets = multiplatformSourceSets(under: directory, gradleDirectories: gradleDirectories)
        let text = scriptText ?? ""

        if EcosystemSignatures.containsAnyMarker(text, EcosystemSignatures.androidApplicationMarkers) {
            classification = .androidApplication
            platforms = [.android]
            evidence.append(ClassificationEvidence(
                basis: .observed, path: join(directory, buildScript ?? ""),
                detail: "the build script declares the com.android.application plugin"
            ))
        } else if EcosystemSignatures.containsAnyMarker(text, EcosystemSignatures.androidLibraryMarkers) {
            classification = .androidLibrary
            platforms = [.android]
            evidence.append(ClassificationEvidence(
                basis: .observed, path: join(directory, buildScript ?? ""),
                detail: "the build script declares the com.android.library plugin"
            ))
        } else if EcosystemSignatures.containsAnyMarker(text, EcosystemSignatures.multiplatformMarkers) {
            classification = .kotlinMultiplatformModule
            platforms = [.multiplatform]
            evidence.append(ClassificationEvidence(
                basis: .observed, path: join(directory, buildScript ?? ""),
                detail: "the build script declares the Kotlin Multiplatform plugin. Which targets it registers is not observable without evaluating it"
            ))
        } else if sourceSets.count >= 2 {
            classification = .kotlinMultiplatformModule
            platforms = [.multiplatform]
            evidence.append(ClassificationEvidence(
                basis: .inferred, path: directory,
                detail: "source-set directories \(sourceSets.sorted().joined(separator: ", ")) follow the Kotlin Multiplatform convention; no plugin declaration was observed"
            ))
        } else if EcosystemSignatures.containsAnyMarker(text, EcosystemSignatures.kotlinJVMMarkers) {
            classification = .kotlinJVMModule
            platforms = hasAndroidManifest ? [.android] : [.jvm]
            evidence.append(ClassificationEvidence(
                basis: .observed, path: join(directory, buildScript ?? ""),
                detail: "the build script declares a Kotlin plugin"
            ))
        }

        if hasAndroidManifest {
            evidence.append(ClassificationEvidence(
                basis: .observed, path: androidManifests.sorted().first,
                detail: "an AndroidManifest.xml exists under this component"
            ))
            if classification == .gradleBuild {
                classification = .androidLibrary
                platforms = [.android]
                evidence.append(ClassificationEvidence(
                    basis: .inferred, path: directory,
                    detail: "an AndroidManifest.xml with no observable Android plugin declaration; treated as an Android library"
                ))
            }
        }

        if classification == .gradleBuild {
            let languages = Set(sources(under: directory, gradleDirectories: gradleDirectories).map(\.language))
            if languages.contains(.kotlin) {
                classification = .kotlinJVMModule
                platforms = [.jvm]
                evidence.append(ClassificationEvidence(
                    basis: .inferred, path: directory,
                    detail: "Kotlin sources under a Gradle build with no observable plugin declaration"
                ))
            } else if languages.contains(.java) {
                classification = .javaJVMModule
                platforms = [.jvm]
                evidence.append(ClassificationEvidence(
                    basis: .inferred, path: directory,
                    detail: "Java sources under a Gradle build with no observable plugin declaration"
                ))
            } else {
                evidence.append(ClassificationEvidence(
                    basis: .observed, path: directory,
                    detail: "a Gradle build with no Kotlin or Java sources under it; what it builds is unknown"
                ))
            }
        }

        let ecosystem: Ecosystem? = classification == .javaJVMModule ? nil : .kotlin
        return makeComponent(
            buildSystem: .gradle,
            classification: classification,
            directory: directory,
            ecosystem: ecosystem,
            targetPlatforms: platforms,
            evidence: evidence
        )
    }

    private func makeComponent(
        buildSystem: BuildSystem,
        classification: ComponentClassification,
        directory: String,
        qualifier: String? = nil,
        ecosystem: Ecosystem?,
        targetPlatforms: [TargetPlatform],
        evidence: [ClassificationEvidence]
    ) -> ProjectComponent {
        ProjectComponent(
            id: ProjectComponent.identifier(buildSystem: buildSystem, relativePath: directory, qualifier: qualifier),
            name: qualifier ?? (directory == "." ? root.lastPathComponent : URL(fileURLWithPath: directory).lastPathComponent),
            relativePath: directory,
            ecosystem: ecosystem,
            classification: classification,
            buildSystems: [buildSystem],
            languages: [],
            targetPlatforms: targetPlatforms,
            evidence: evidence,
            sourceCounts: SourceCounts()
        )
    }

    private func join(_ directory: String, _ name: String) -> String {
        directory == "." ? name : directory + "/" + name
    }

    private func isUnder(_ path: String, directory: String) -> Bool {
        directory == "." || path == directory || path.hasPrefix(directory + "/")
    }

    /// Sources this Gradle directory owns: those below it whose nearest Gradle
    /// directory is this one. Without the nearest-owner rule a settings-only
    /// root inherits every module's sources and gets classified from them.
    private func sources(under directory: String, gradleDirectories: Set<String>) -> [FoundSource] {
        walker.sources.filter { source in
            guard isUnder(source.relativePath, directory: directory) else { return false }
            let parent = Walker.parentDirectory(of: source.relativePath)
            return nearestGradleDirectory(of: parent, in: gradleDirectories) == directory
        }
    }

    /// Source-set directory names of the form `<component>/src/<name>/…` that
    /// match the Kotlin Multiplatform convention, ignoring `main` and `test`.
    private func multiplatformSourceSets(under directory: String, gradleDirectories: Set<String>) -> Set<String> {
        var found: Set<String> = []
        for source in sources(under: directory, gradleDirectories: gradleDirectories) {
            let components = source.relativePath.split(separator: "/").map(String.init)
            guard let index = components.firstIndex(of: "src"), index + 1 < components.count else { continue }
            let name = components[index + 1]
            guard EcosystemSignatures.multiplatformSourceSets.contains(name) else { continue }
            guard name != "main", name != "test" else { continue }
            found.insert(name)
        }
        return found
    }

    // MARK: Source assignment

    struct Assignment {
        var production: [SourceFile] = []
        var test: [SourceFile] = []
        var unclassified: [SourceFile] = []
        var counts: [String: SourceCounts] = [:]
        var languages: [String: Set<SourceLanguage>] = [:]
    }

    /// Assigns each source to the component with the longest matching root,
    /// breaking a tie by ownership priority. Every file lands in exactly one
    /// bucket, so no source is counted twice.
    func assignSources(_ sources: [FoundSource], to components: [ProjectComponent]) -> Assignment {
        var assignment = Assignment()
        let ranked = components.sorted { left, right in
            if left.relativePath.count != right.relativePath.count {
                return left.relativePath.count > right.relativePath.count
            }
            let leftPriority = Self.ownershipPriority(left.buildSystems.first ?? .unknown)
            let rightPriority = Self.ownershipPriority(right.buildSystems.first ?? .unknown)
            if leftPriority != rightPriority { return leftPriority < rightPriority }
            return left.id < right.id
        }

        for source in sources {
            let directory = Walker.parentDirectory(of: source.relativePath)
            let owner = ranked.first { isUnder(directory, directory: $0.relativePath) }
            let classified = Self.classify(source: source, componentID: owner?.id)

            switch classified.kind {
            case .production: assignment.production.append(classified.file)
            case .test: assignment.test.append(classified.file)
            case .unclassified: assignment.unclassified.append(classified.file)
            }

            guard let id = owner?.id else { continue }
            var counts = assignment.counts[id] ?? SourceCounts()
            switch classified.kind {
            case .production: counts.production += 1
            case .test: counts.test += 1
            case .unclassified: counts.unclassified += 1
            }
            counts.byLanguage[source.language.rawValue, default: 0] += 1
            assignment.counts[id] = counts
            assignment.languages[id, default: []].insert(source.language)
        }
        return assignment
    }

    enum SourceKind { case production, test, unclassified }

    static func classify(source: FoundSource, componentID: String?) -> (kind: SourceKind, file: SourceFile) {
        let directories = source.relativePath.split(separator: "/").map(String.init).dropLast()
        func file(_ reason: String) -> SourceFile {
            SourceFile(
                path: source.relativePath,
                basis: .inferred,
                reason: reason,
                language: source.language,
                componentID: componentID
            )
        }

        if let directory = directories.first(where: { EcosystemSignatures.testDirectories.contains($0) }) {
            return (.test, file("under a '\(directory)' directory"))
        }
        let stem = source.name.split(separator: ".").first.map(String.init) ?? source.name
        if EcosystemSignatures.testFileStems.contains(where: { stem.hasSuffix($0) && stem != $0 }) {
            return (.test, file("file name suffix suggests a test source"))
        }
        if let directory = directories.first(where: { EcosystemSignatures.productionDirectories.contains($0) }) {
            return (.production, file("under a '\(directory)' directory"))
        }
        if directories.isEmpty {
            return (.production, file("\(source.language.rawValue) file at the project root"))
        }
        return (.unclassified, file("no recognized source or test directory in its path"))
    }

    // MARK: Gradle wrappers

    /// Reads wrapper metadata as a properties file. The wrapper is never run.
    func wrapperRecords() -> [GradleWrapperRecord] {
        walker.wrappers.map { url in
            let relative = Walker.relativePath(of: url, root: root)
            let directory = Walker.parentDirectory(of: relative)
            let properties = Self.parseProperties(EcosystemSignatures.readBoundedText(at: url) ?? "")
            let jarPath = directory == "." ? EcosystemSignatures.wrapperJAR : directory + "/" + EcosystemSignatures.wrapperJAR
            // gradle/wrapper/gradle-wrapper.properties sits two levels below the build root.
            let buildRoot = Walker.parentDirectory(of: Walker.parentDirectory(of: directory))
            let scripts = EcosystemSignatures.wrapperScripts
                .map { buildRoot == "." ? $0 : buildRoot + "/" + $0 }
                .filter { walker.wrapperScripts.contains($0) }
                .sorted()
            return GradleWrapperRecord(
                propertiesPath: relative,
                distributionURL: properties["distributionUrl"],
                distributionChecksum: properties["distributionSha256Sum"],
                wrapperChecksum: properties["distributionSha256Sum"] == nil ? nil : properties["distributionSha256Sum"],
                jarPath: walker.wrapperJARs[jarPath] != nil ? jarPath : nil,
                jarByteCount: walker.wrapperJARs[jarPath].flatMap { $0 },
                scriptPaths: scripts
            )
        }
    }

    /// A Java properties file escapes `:` and `=` inside values with a backslash.
    static func parseProperties(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("!") else { continue }
            guard let separator = line.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
            let key = String(line[line.startIndex..<separator]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: separator)...])
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "\\:", with: ":")
                .replacingOccurrences(of: "\\=", with: "=")
            guard !key.isEmpty else { continue }
            result[key] = value
        }
        return result
    }
}
