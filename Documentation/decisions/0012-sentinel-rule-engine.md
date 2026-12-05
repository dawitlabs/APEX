# 0012 — Sentinel is a second engine beside verification, not a check inside it

- Status: Accepted
- Date: 2026-12-05

## Context

Round 03 adds policy analysis: architecture boundaries, supply-chain integrity,
insecure configuration, privacy settings. The obvious move was to add ten more
entries to the existing check catalogue, because `apex verify` already runs
checks, records evidence and compares runs.

It is the wrong move, for a reason that is visible in the outcome vocabulary. A
check answers *does this project build, parse, type-check, test*. Its subject is
a tool's verdict on the whole component, and its evidence is a command and its
exit status. A rule answers *does this file contain something the owner's policy
forbids*. Its subject is a location in a file, there can be two hundred of them
in one component, and its evidence is the line it read. `CheckEvidence` has one
`outcome` and a list of `Diagnostic`; a rule needs a finding with a fingerprint,
a severity the owner can override, a suppression status and a baseline state.
Forcing findings into `diagnostics` would make `apex diff` compare the wrong
things and would give the owner no way to accept an existing finding.

The second difference matters more. Every verification check that establishes
anything runs a process: `swiftc`, `swift build`, `gradle`. Sentinel must run
nothing. A rule reads files that the project controls and renders a report; if a
rule could start a process, the whole authorization model would have a second
door.

## Decision

`ApexSentinel` is a new target holding the rule contract, the finding model, the
rule engine, policy, baselines and suppressions, plus the rules that belong to no
single language. It depends on `ApexCore` and `ApexDiscovery` and on nothing
else.

It does **not** depend on `ApexVerification`. The engine that evaluates rules
cannot reach `VerificationEngine`, the adapter contract or the capability probe.

Language-specific rules live where the language already lives: Apple-platform
rules in `ApexSwift`, Android rules in `ApexKotlin`. Those targets already depend
on `ApexVerification`, so they already have the bounded `XMLReader`, which is
what an `Info.plist` and an `AndroidManifest.xml` need. Nothing was moved
between targets to make this work.

`ApexCLI` composes the three sets in one place, `Adapters.swift`, beside the
verification adapters it already composes there. The registry is a static array.

```
ApexCore ◀── ApexDiscovery ◀── ApexSentinel ◀── ApexSwift, ApexKotlin ◀── ApexCLI
                   ▲                 ▲                                       │
                   └── ApexVerification ──────────────────────────────────────┤
                   └── ApexReporting ◀───────────────────────────────────────-┘
```

## The execution guarantee, and why it is not a module boundary

`SystemProcessRunner` lives in `ApexCore`, which every target depends on, so
"Sentinel cannot see the process runner" would be false if it were claimed. The
guarantee is made in the rule contract instead, where it can be tested:

- `RuleContext` carries the inventory, a bounded file reader and the policy. It
  has no `ProcessRunner`, no `ExecutionAuthorization` and no environment report.
  A rule has nothing to call.
- A test asserts that no file in `Sources/ApexSentinel` mentions
  `SystemProcessRunner`, `ProcessInvocation` or `Foundation.Process`, so adding
  one is a failing test and not a code review someone has to remember.

This is weaker than a compiler-enforced boundary and is documented as such.

## Consequences

- Two engines, two evidence shapes, one project inventory and one filesystem
  walk. `apex audit` reuses the discovery `apex verify` and `apex inspect` use.
- `apex diff` grows a findings comparison beside the check comparison rather
  than having one pretend to be the other.
- A rule cannot ever require a toolchain, which is why the whole Sentinel
  catalogue runs on this host while four Kotlin verification tests still skip.
- Adding an ecosystem's rules means adding a file to that ecosystem's target and
  one line in `Adapters.swift`. It is not a plugin system
  ([ADR 0004](0004-no-plugin-system.md), [ADR 0008](0008-static-adapter-registry.md)).
