# Writing an ecosystem adapter

An adapter teaches APEX about one ecosystem. The two that ship, `SwiftAdapter`
and `KotlinAdapter`, are the worked examples; read them before this page.

Adapters are compiled in. There is no plugin loader and there will not be one
([ADR 0004](../decisions/0004-no-plugin-system.md),
[ADR 0008](../decisions/0008-static-adapter-registry.md)).

## The contract

```swift
public protocol EcosystemAdapter: Sendable {
    var ecosystem: Ecosystem { get }
    var checks: [CheckDescriptor] { get }
    func claims(_ component: ProjectComponent?) -> Bool
    func run(checkID: String, context: CheckContext) async -> CheckEvidence
}
```

Four things, and nothing else. In particular an adapter does **not** walk the
filesystem, resolve executables, decide authorization, redact paths, create
scratch directories, capture output or persist evidence. `CheckContext` does
all of that, in one place, the same way for every ecosystem.

### `CheckDescriptor`

```swift
CheckDescriptor(
    id: "kotlin.gradle.test",
    title: "Gradle Kotlin tests",
    ecosystem: .kotlin,
    executesProjectCode: true,
    requiredCapabilities: [
        RequiredCapability(id: "gradle", reason: "Gradle runs the test task"),
        RequiredCapability(id: "java", reason: "Gradle and the test JVM need a JDK"),
    ],
    synopsis: "Run an authorized Gradle test task and read its JUnit XML."
)
```

`id` is `<ecosystem-or-tool>.<thing>`, lowercase, dot-separated. It is a
persisted identifier: evidence files, `--checks`, `apex diff` and the
configuration all key on it, so changing one is a breaking change. Append to
the end of a check's id rather than renaming its parts.

`executesProjectCode` is not decoration. It drives the help text, the README
table and the authorization the engine demands.

`synopsis` is one sentence, and it is the text `apex --help verify` prints.
Help is generated from descriptors so it cannot drift from the code.

### `claims`

```swift
func claims(_ component: ProjectComponent?) -> Bool {
    component?.ecosystem == .kotlin
}
```

`nil` means "the project root, with no component detected". `SwiftAdapter`
returns `true` for `nil`, because loose Swift files with no `Package.swift` can
still be parsed and type-checked. `KotlinAdapter` returns `false`, because
every Kotlin check it offers needs a Gradle build or configured sources.

### `run`

Dispatch by id and return evidence on **every** path, including the paths where
nothing happened:

```swift
func run(checkID: String, context: CheckContext) async -> CheckEvidence {
    switch checkID {
    case KotlinCompileCheck.checkID:
        return await KotlinCompileCheck().run(context: context)
    default:
        return EvidenceBuilder(descriptor: ..., context: context)
            .finish(outcome: .infrastructureError,
                    summary: "\(checkID) is not implemented by this adapter.")
    }
}
```

Never `return nil`, never throw past the engine, never omit a check from the
evidence. A check that produced no record is indistinguishable from a check
that was never requested, and the whole point of APEX is that those are
different.

## Using the context

```swift
let builder = EvidenceBuilder(descriptor: Self.descriptor, checkVersion: 1, context: context)

guard context.authorization(for: Self.descriptor) else {
    return builder.notAuthorized(
        summary: "Running \(tasks.joined(separator: ", ")) executes the build script.",
        flag: "--allow-build",
        setting: "verification.allowBuildExecution"
    )
}

let scratch = try context.makeScratch("kotlin-classes")   // 0o700
let result = try await context.run(compiler, arguments, workingDirectory: root)
```

- `context.authorization(for:)` merges the run's flags with the configuration
  and with per-component policy. Do not read the flags yourself.
- `context.run(...)` goes through the `ProcessRunning` seam, so every check is
  testable with `FakeProcessRunner` and `RecordingRunner`.
- `context.redactor` makes paths portable and removes credential-shaped
  arguments. Anything persisted goes through it.
- `context.inventory.absoluteSourcePaths(root:includeTests:language:componentID:)`
  gives the files in scope. Never walk the tree again: a second walk is how
  files get counted twice.
- `context.component` is the scope. A check that ignores it will verify the
  wrong module in a monorepo.

## Choosing an outcome

The seven outcomes are not interchangeable. The table in
[verification-model.md](../engineering/verification-model.md) is normative;
the three most often got wrong:

| Situation | Outcome | Not |
| --- | --- | --- |
| The check does not apply to this component | `skipped` | `passed` |
| It applies, but the toolchain is absent | `unsupported` | `skipped` |
| The tool ran, exited 0, and established nothing | `inconclusive` | `passed` |

A tool exiting 0 is not a pass. `kotlin.gradle.compile` returns `inconclusive`
when every requested task reported `UP-TO-DATE`, because Gradle printing
`BUILD SUCCESSFUL` after doing no work proves nothing about the code.

## `limitations` is part of the evidence

Write what a reader must not conclude, in full sentences:

```swift
limitations: [
    "A compile task proves the sources it owns compile with the dependencies Gradle resolved. It says nothing about other variants or targets of the same build.",
    "APEX's subprocess runner is not a sandbox. Authorized project code ran with this user's privileges.",
]
```

If a check has no limitations, it is almost certainly claiming too much.

## A built-in negative control

`swift.typecheck` type-checks a probe that must fail — `let count: Int = "not a
number"` — before it believes any result. If the probe is accepted, the check
returns `infrastructureError` rather than reporting the project clean. A check
whose mechanism could silently stop working deserves the same treatment: a gate
you have never made fail is not a gate.

## Registering it

Two lines, in order:

1. Add the target to `Package.swift`, depending on `ApexCore`,
   `ApexDiscovery` and `ApexVerification` and nothing else.
2. Add it to the registry in `Sources/ApexCLI/Adapters.swift`.

Then `apex verify --checks all`, the generated help and the README table all
include it, because all three read the descriptors.

## Tests an adapter needs

- One test per outcome the check can return, with `FakeProcessRunner`.
- One mutation test per guard, with `RecordingRunner`, asserting
  `runner.count == 0`. An authorization guard that has never been observed to
  stop a process is not a guard.
- A real-toolchain suite behind `.enabled(if:)`, which **skips** rather than
  passes where the toolchain is absent.
- Fixtures that are genuinely broken in the way the check detects. A fixture
  that merely looks broken proves nothing.

## What not to do

- Do not execute a manifest, a build script or a wrapper during discovery.
- Do not guess a task, target or scheme name. Require it in the configuration
  and return `not_executed` naming the setting.
- Do not exclude a file that failed and report the rest as a complete pass.
  Report what was attempted and what was skipped, with reasons.
- Do not treat a missing SDK as a defect in the project.
- Do not add a dependency. That needs an ADR
  ([ADR 0002](../decisions/0002-no-third-party-dependencies.md)).
