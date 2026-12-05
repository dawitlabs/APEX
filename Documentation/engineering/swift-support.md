# Swift and Apple-platform support

## Status in one table

| Capability | State |
| --- | --- |
| Swift package, Xcode, CocoaPods, Carthage discovery | implemented, executed |
| Syntax parsing with the real compiler (`swift.syntax`) | implemented, executed |
| Bounded type checking (`swift.typecheck`) | implemented, executed |
| Manifest evaluation (`swiftpm.manifest`) | implemented, executed |
| SwiftPM build (`swiftpm.build`) | implemented, executed |
| SwiftPM tests with real counts (`swiftpm.test`) | implemented, executed |
| Zero-test detection | implemented, executed, with a negative control |
| Apple SDK availability reporting (`apple.sdk`) | implemented, executed on Linux |
| Xcode project or workspace verification | **not implemented**: detection only |
| macOS, iOS, device or simulator verification | **not implemented, never executed on macOS** |
| CocoaPods or Carthage verification | **not implemented**: detection only |

The macOS branches of the environment probe are written and have **not been
run on macOS**. Nothing in this repository should be read as a claim that
Apple-platform verification works.

## The six checks

### `swift.syntax`

Parses every discovered Swift file with the compiler frontend, in parallel up
to `verification.maximumParallelProcesses`. Reads sources; executes nothing the
project controls.

The argument set is discovered against the installed toolchain rather than
hard-coded: `-frontend -parse` is tried first, then `-parse`.

**Parsing is not compilation.** A file that imports `UIKit` parses on Linux and
cannot be compiled there. That distinction is the reason the check records it
as a limitation on every run, and
`Fixtures/SyntaxFixtures/AppleImportingSource.swift` exists to prove it: the
test parses the file, then type-checks it with the real compiler and asserts
that the type check fails.

### `swift.typecheck`

Type-checks with the real compiler, and is explicit about what it covered.

The unit is a **directory group**, not a single file. A file is not a
compilation unit in a multi-file module: `Sources/ApexCore/Configuration.swift`
imports only Foundation and refers to `ApexError` from a sibling file, so
type-checking it alone fails for a reason that is not a defect.

A group is attempted only when every import in it resolves against modules the
host can provide. The rest are skipped with the blocking module named, and the
summary always states the arithmetic:

```
N of M discovered Swift files were type-checked; K were skipped with a reason recorded.
```

Two skip reasons are called out rather than lumped together:

- an **Apple SDK** import on a non-Apple host, which is a host limitation and
  not a defect in the project;
- a **test framework** import, which needs the package's build graph.

`verification.swift.typecheckSourceGroups` overrides the grouping where a
project knows better.

This check carries a **built-in negative control**. Before trusting any result
it type-checks two probes: one valid, which must be accepted, and
`let count: Int = "not a number"`, which must be rejected. If the invalid probe
is accepted, the check returns `infrastructure_error` rather than reporting the
project clean. A type checker that silently stopped checking would otherwise
look exactly like a clean project.

It never excludes a failing source and reports the rest as a complete success.

### `swiftpm.manifest`, `swiftpm.build`, `swiftpm.test`

All three execute project code and all three are refused without
authorization. `Package.swift` is a Swift program; a build plugin and a test
both run arbitrary code.

`swiftpm.test` reads executed counts from the runner's output, per framework:

- XCTest prints `Executed N tests` **three times** per suite. They are not
  summed.
- Swift Testing prints its own summary once.
- `swift test` **exits 0 on a package that executed zero tests.** That is
  `inconclusive`, never `passed`, and `Fixtures/ZeroTestsPackage` is a real
  package that does it.
- A run reporting failures is `failed` even when the tool exits 0.
- A timeout is `inconclusive`: an interrupted run is not a verdict on the
  project.
- Truncated output is recorded as a limitation on the counts.

`testCounts.testFilesDiscovered` counts **files**, not tests. The two are
reported separately and never conflated.

### `apple.sdk`

Reports whether Apple-platform verification is possible here. On Linux it is
`unsupported` with the reason stated. A Linux host is not a project defect, and
the check says so in those words.

## Discovery

| Signal | What it establishes |
| --- | --- |
| `Package.swift` | a Swift package. Its declared targets need the manifest evaluated |
| `Package.resolved` | resolved dependencies, read as a lockfile |
| `.xcodeproj`, `.xcworkspace` | an Xcode project or workspace. Targets live inside and are not parsed |
| `Podfile`, `Podfile.lock` | CocoaPods |
| `Cartfile`, `Cartfile.resolved` | Carthage |
| `.swift` files | sources, classified by layout and name |

Classification is inferred and marked inferred. A file named `*Tests.swift` is
not proof of a registered test; only `swiftpm.test` establishes that, by
running it.

Where an `.xcodeproj` and an `.xcworkspace` sit in one directory they are two
components, distinguished in the component id by the bundle name, because a
single id must never stand for two different things.
