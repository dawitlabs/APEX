# 0008 — Ecosystem support through a static adapter registry

- Status: Accepted
- Date: 2026-12-05

## Context

APEX 0.1 verified Swift. The checks lived in one module, `ApexVerification`,
and `VerificationEngine` named each of them in a switch. The inventory counted
"Swift files". `ApexReporting` imported `ApexVerification`, so the module that
renders a report linked the module that spawns processes.

Supporting Kotlin, Android and Kotlin Multiplatform under that shape meant
either a second switch beside the first or a rewrite. Neither generalises: a
third ecosystem would need the same surgery again.

[ADR 0004](0004-no-plugin-system.md) already rejected a dynamic plugin system.
That decision stands and constrains this one: whatever replaces the switch must
be resolved at compile time.

## Decision

An **adapter** is a type that declares an ecosystem, the checks it offers, and
whether it claims a given component. The engine holds an `AdapterRegistry`
built from a literal array. `ApexCLI` constructs it:

```swift
AdapterRegistry(adapters: [SwiftAdapter(), KotlinAdapter()])
```

That line is the only place in APEX that knows both adapters exist.

Module graph, in dependency order:

```
ApexCore          vocabulary and evidence; depends on nothing
ApexDiscovery     one read-only walk; ApexCore
ApexVerification  process execution, adapter contract, registry, test-report
                  reading; ApexCore + ApexDiscovery
ApexSwift         the Swift adapter; the three above
ApexKotlin        the Kotlin adapter; the three above
ApexReporting     rendering and comparison; ApexCore + ApexDiscovery only
ApexCLI           composition; all of the above
```

Seven targets, up from five. The two new ones are the adapters. The split that
matters most is not an adapter: `ApexReporting` dropped its dependency on
`ApexVerification`, so the module that renders evidence now *cannot* run a
process. `EnvironmentReport` moved to `ApexCore` to make that possible.

What an adapter contributes:

- `ecosystem`, the identity it claims;
- `checks`, a `CheckDescriptor` per check: id, title, whether it executes
  project code, the capabilities it needs, and a one-line synopsis;
- `claims(_ component:)`, whether a component is its business;
- `run(checkID:context:)`, the work.

What an adapter must not reimplement, because `CheckContext` provides it:
process execution through the `ProcessRunning` seam, configuration lookup
including per-component policy, authorization, redaction, scratch directories,
output capture and evidence stamping.

Rejected alternatives:

- **A dynamic plugin loader.** Already rejected by ADR 0004, and nothing here
  changes that reasoning.
- **Reflection-based registration.** Swift's runtime metadata would make the
  check set unknowable at compile time, which breaks `apex verify --checks all`
  and the generated help.
- **A microkernel with message passing.** Enormous machinery for two adapters
  compiled into one binary.
- **One module per check.** Twelve targets for twelve checks slows the build
  and buys nothing: a check is not independently useful.

## Consequences

Good:

- The engine no longer knows any check by name. Adding an ecosystem is a new
  target plus one array element.
- A Kotlin-only project is verifiable without a Swift compiler for the target
  project. The host still needs Swift to *build* APEX; see
  [ADR 0010](0010-kotlin-toolchain-strategy.md) for the distinction.
- Discovery runs once for the whole repository and assigns each source file to
  exactly one component, so two adapters cannot count the same file.
- The check set is still known at compile time: `apex verify --checks all`,
  `apex --help verify` and the README's check table all derive from the
  descriptors rather than from a hand-maintained list.
- Reporting cannot execute anything, now enforced by the module graph rather
  than by convention.

Costs:

- Two more targets to build. Measured on the pinned container, a clean debug
  build is not materially slower; the targets are small.
- `CheckContext` is a wide parameter object. It is the price of keeping
  authorization, redaction and process execution out of adapters, and it is
  constructed in exactly one place.
- A third-party ecosystem still needs a fork or an upstream contribution.
  Unchanged from ADR 0004.

Revisit when: a fourth adapter exists and the contract has needed no change
for two of them, which is the point at which freezing it becomes reasonable.
