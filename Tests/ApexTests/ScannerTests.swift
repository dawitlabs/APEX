import ApexCore
import ApexDiscovery
import Foundation
import Testing

@Suite("Project discovery")
struct ScannerTests {
    private func scan(_ directory: TemporaryDirectory, options: ApexConfiguration.DiscoveryOptions = .init()) throws -> ProjectInventory {
        try ProjectScanner(
            location: try directory.location(),
            options: options,
            projectName: "Fixture"
        ).scan()
    }

    @Test("A Swift package is detected and its sources classified")
    func detectsSwiftPackage() throws {
        let directory = try TemporaryDirectory()
        try directory.write("// swift-tools-version:6.1\n", to: "Package.swift")
        try directory.write("{}", to: "Package.resolved")
        try directory.write("public enum A {}", to: "Sources/Lib/A.swift")
        try directory.write("import XCTest", to: "Tests/LibTests/ATests.swift")

        let inventory = try scan(directory)
        #expect(inventory.detectedKinds == [.swiftPackage])
        #expect(inventory.manifests.map(\.path) == ["Package.swift"])
        #expect(inventory.lockfiles.map(\.path) == ["Package.resolved"])
        #expect(inventory.productionSources.map(\.path) == ["Sources/Lib/A.swift"])
        #expect(inventory.testSources.map(\.path) == ["Tests/LibTests/ATests.swift"])
        #expect(inventory.unclassifiedSources.isEmpty)
    }

    @Test("Xcode, CocoaPods and Carthage projects are detected from what is on disk")
    func detectsOtherKinds() throws {
        let directory = try TemporaryDirectory()
        try directory.makeDirectory("App.xcodeproj")
        try directory.makeDirectory("App.xcworkspace")
        try directory.write("platform :ios", to: "Podfile")
        try directory.write("github \"x/y\"", to: "Cartfile")

        let inventory = try scan(directory)
        #expect(inventory.detectedKinds.contains(.xcodeProject))
        #expect(inventory.detectedKinds.contains(.xcodeWorkspace))
        #expect(inventory.detectedKinds.contains(.cocoaPods))
        #expect(inventory.detectedKinds.contains(.carthage))
    }

    @Test("A project with nothing recognizable is reported as unknown, not as a package")
    func unknownKind() throws {
        let directory = try TemporaryDirectory()
        try directory.write("let x = 1", to: "loose.swift")
        let inventory = try scan(directory)
        #expect(inventory.detectedKinds == [.unknown])
    }

    @Test("Every classification records that it was inferred, never observed")
    func classificationIsHonest() throws {
        let directory = try TemporaryDirectory()
        try directory.write("public enum A {}", to: "Sources/Lib/A.swift")
        try directory.write("import XCTest", to: "Tests/LibTests/ATests.swift")
        let inventory = try scan(directory)
        let all = inventory.productionSources + inventory.testSources + inventory.unclassifiedSources
        #expect(all.allSatisfy { $0.basis == .inferred })
        #expect(all.allSatisfy { !$0.reason.isEmpty })
    }

    @Test("A file named like a test outside a test directory is still only inferred")
    func inferredFromFileName() throws {
        let directory = try TemporaryDirectory()
        try directory.write("import XCTest", to: "Elsewhere/ThingTests.swift")
        let inventory = try scan(directory)
        #expect(inventory.testSources.map(\.path) == ["Elsewhere/ThingTests.swift"])
        #expect(inventory.testSources.first?.reason.contains("file name") == true)
    }

    @Test("Sources outside any known layout are unclassified rather than guessed")
    func unclassifiedSources() throws {
        let directory = try TemporaryDirectory()
        try directory.write("let x = 1", to: "Odd/Place/Thing.swift")
        let inventory = try scan(directory)
        #expect(inventory.unclassifiedSources.map(\.path) == ["Odd/Place/Thing.swift"])
        #expect(inventory.productionSources.isEmpty)
    }

    @Test("Default exclusions keep build and dependency directories out")
    func defaultExclusions() throws {
        let directory = try TemporaryDirectory()
        try directory.write("public enum A {}", to: "Sources/Lib/A.swift")
        for excluded in [".build", "node_modules", "Pods", "DerivedData", ".git"] {
            try directory.write("let hidden = 1", to: "\(excluded)/Hidden.swift")
        }
        let inventory = try scan(directory)
        #expect(inventory.totalSwiftFileCount == 1)
        #expect(inventory.excludedDirectories.contains(".build"))
        #expect(inventory.excludedDirectories.contains("node_modules"))
    }

    @Test("An exclusion containing a slash matches a path, not every directory with that name")
    func pathScopedExclusion() throws {
        let directory = try TemporaryDirectory()
        var options = ApexConfiguration.DiscoveryOptions()
        options.excludedDirectories = [".claude/worktrees"]
        try directory.write("let a = 1", to: ".claude/worktrees/Copy.swift")
        try directory.write("let b = 1", to: "Sources/worktrees/Keep.swift")
        let inventory = try scan(directory, options: options)
        let paths = (inventory.productionSources + inventory.unclassifiedSources).map(\.path)
        #expect(paths == ["Sources/worktrees/Keep.swift"])
        #expect(inventory.excludedDirectories.contains(".claude/worktrees"))
    }

    @Test("Symlinks are not followed by default and are recorded")
    func symlinksSkippedByDefault() throws {
        let directory = try TemporaryDirectory()
        let outside = try TemporaryDirectory()
        try outside.write("let secret = 1", to: "Outside.swift")
        try directory.write("public enum A {}", to: "Sources/Lib/A.swift")
        try FileManager.default.createSymbolicLink(
            atPath: directory.url.appendingPathComponent("linked").path,
            withDestinationPath: outside.url.path
        )
        let inventory = try scan(directory)
        #expect(inventory.totalSwiftFileCount == 1)
        #expect(inventory.symlinksNotFollowed.contains { $0.contains("linked") })
    }

    @Test("A symlink pointing outside the project root is refused even when following is on")
    func symlinkEscapeRefused() throws {
        let directory = try TemporaryDirectory()
        let outside = try TemporaryDirectory()
        try outside.write("let secret = 1", to: "Outside.swift")
        try FileManager.default.createSymbolicLink(
            atPath: directory.url.appendingPathComponent("escape").path,
            withDestinationPath: outside.url.path
        )
        var options = ApexConfiguration.DiscoveryOptions()
        options.followSymlinks = true
        let inventory = try scan(directory, options: options)
        #expect(inventory.totalSwiftFileCount == 0)
        #expect(inventory.symlinksNotFollowed.contains { $0.contains("outside the project root") })
    }

    @Test("A symlink loop inside the project terminates the walk")
    func symlinkLoopTerminates() throws {
        let directory = try TemporaryDirectory()
        try directory.makeDirectory("deep")
        try directory.write("let a = 1", to: "deep/A.swift")
        try FileManager.default.createSymbolicLink(
            atPath: directory.url.appendingPathComponent("deep/loop").path,
            withDestinationPath: directory.url.path
        )
        var options = ApexConfiguration.DiscoveryOptions()
        options.followSymlinks = true
        let inventory = try scan(directory, options: options)
        #expect(inventory.unclassifiedSources.count + inventory.productionSources.count >= 1)
    }

    @Test("Paths with spaces and non-ASCII characters are inventoried correctly")
    func unicodeAndSpacePaths() throws {
        let directory = try TemporaryDirectory()
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        try directory.write("public enum Ünïcode {}", to: "Sources/Mon Module/Fichier Ünïcode.swift")
        try directory.write("import XCTest", to: "Tests/Тесты/ПриводTests.swift")
        let inventory = try scan(directory)
        #expect(inventory.productionSources.map(\.path) == ["Sources/Mon Module/Fichier Ünïcode.swift"])
        #expect(inventory.testSources.map(\.path) == ["Tests/Тесты/ПриводTests.swift"])
    }

    @Test("maximumFileCount stops the walk and the inventory says it is incomplete")
    func truncation() throws {
        let directory = try TemporaryDirectory()
        for index in 0..<40 {
            try directory.write("let x\(index) = 1", to: "Sources/Lib/File\(index).swift")
        }
        var options = ApexConfiguration.DiscoveryOptions()
        options.maximumFileCount = 10
        let inventory = try scan(directory, options: options)
        #expect(inventory.truncated)
        #expect(inventory.totalSwiftFileCount <= 11)
        #expect(inventory.notes.contains { $0.contains("maximumFileCount") })
    }

    @Test("Inventories are sorted, so two scans of the same tree are identical")
    func deterministicOrdering() throws {
        let directory = try TemporaryDirectory()
        for name in ["zeta", "alpha", "middle", "Beta"] {
            try directory.write("let x = 1", to: "Sources/Lib/\(name).swift")
        }
        let first = try scan(directory)
        let second = try scan(directory)
        #expect(first.productionSources == second.productionSources)
        #expect(first.productionSources.map(\.path) == first.productionSources.map(\.path).sorted())
    }

    @Test("Git metadata is read from .git without running git")
    func readsGitMetadata() throws {
        let directory = try TemporaryDirectory()
        let revision = "0123456789abcdef0123456789abcdef01234567"
        try directory.write("ref: refs/heads/main\n", to: ".git/HEAD")
        try directory.write(revision + "\n", to: ".git/refs/heads/main")
        let inventory = try scan(directory)
        #expect(inventory.git?.branch == "main")
        #expect(inventory.git?.headRevision == revision)
    }

    @Test("A detached HEAD is reported with a revision and no branch")
    func readsDetachedHead() throws {
        let directory = try TemporaryDirectory()
        let revision = "89abcdef0123456789abcdef0123456789abcdef"
        try directory.write(revision + "\n", to: ".git/HEAD")
        let inventory = try scan(directory)
        #expect(inventory.git?.headRevision == revision)
        #expect(inventory.git?.branch == nil)
    }

    @Test("A project without Git is inventoried anyway")
    func gitIsOptional() throws {
        let directory = try TemporaryDirectory()
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        let inventory = try scan(directory)
        #expect(inventory.git == nil)
        #expect(inventory.detectedKinds == [.swiftPackage])
    }

    @Test("A configured source root narrows the walk")
    func configuredSourceRoots() throws {
        let directory = try TemporaryDirectory()
        try directory.write("let a = 1", to: "Sources/Lib/A.swift")
        try directory.write("let b = 1", to: "Other/B.swift")
        var options = ApexConfiguration.DiscoveryOptions()
        options.sourceRoots = ["Sources"]
        let inventory = try scan(directory, options: options)
        #expect(inventory.totalSwiftFileCount == 1)
    }

    @Test("A source root that does not exist is noted rather than crashing the scan")
    func missingSourceRoot() throws {
        let directory = try TemporaryDirectory()
        var options = ApexConfiguration.DiscoveryOptions()
        options.sourceRoots = ["NotThere"]
        let inventory = try scan(directory, options: options)
        #expect(inventory.notes.contains { $0.contains("does not exist") })
    }

    @Test("The inventory summary matches the inventory it came from")
    func summaryMatches() throws {
        let directory = try TemporaryDirectory()
        try directory.write("// swift-tools-version:6.1", to: "Package.swift")
        try directory.write("let a = 1", to: "Sources/Lib/A.swift")
        try directory.write("import XCTest", to: "Tests/LibTests/ATests.swift")
        let inventory = try scan(directory)
        let summary = inventory.summary
        #expect(summary.productionSourceCount == inventory.productionSources.count)
        #expect(summary.testSourceCount == inventory.testSources.count)
        #expect(summary.manifestCount == inventory.manifests.count)
        #expect(summary.detectedKinds == ["swift_package"])
    }
}
