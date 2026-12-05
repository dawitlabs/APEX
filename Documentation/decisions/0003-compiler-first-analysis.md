# 0003 — Compiler-backed verification before syntax-tree analysis

- Status: Accepted
- Date: 2026-12-05

## Context

A source inventory and a syntax check could be built on SwiftSyntax. That adds
a large dependency whose version is coupled to the toolchain, and it would
replace the compiler's own judgement with a reimplementation of it.

What the installed compiler actually does was measured first:

```
$ swiftc -frontend -parse ValidSource.swift          # exit 0
$ swiftc -frontend -parse InvalidSource.swift        # exit 74, with diagnostics
$ swiftc -frontend -parse AppleImportingSource.swift # exit 0  (parses)
$ swiftc -typecheck     AppleImportingSource.swift   # exit 1  (no such module 'UIKit')
```

The compiler already distinguishes parsing from type checking precisely, with
diagnostics in a stable format, and it is the authority on what the project's
own toolchain accepts.

## Decision

Use the real compiler frontend for syntax verification. Do not add SwiftSyntax
to build a source inventory, and do not add it for a check the compiler can
answer.

Discover the invocation rather than assuming it: `SwiftSyntaxCheck` writes a
trivial probe source and tries candidate argument sets
(`-frontend -parse`, then `-parse`) against the installed toolchain, using the
first that succeeds. If none works, the check reports `unsupported` rather than
guessing.

Classification in discovery is layout- and name-based, and every entry records
`basis: .inferred` with a reason, so an inference is never presented as a fact.

Introduce syntax-tree analysis only when a specific rule genuinely needs it.
The first likely case is APEX Touch's accessibility checks, which must inspect
declarations rather than ask whether a file parses.

## Consequences

Good:

- Results match what the developer's own toolchain says, including its version's
  diagnostics, and the toolchain identity is recorded with every result.
- The parse/type-check boundary is the compiler's, not a reimplementation of
  it, which is what lets APEX claim it honestly.
- No large, toolchain-coupled dependency.

Costs:

- One process per file, bounded by `maximumParallelProcesses`. Slower than
  in-process parsing on a large project, and acceptable for a check that runs
  on demand.
- Declared SwiftPM targets cannot be read without evaluating the manifest, so
  `inspect` reports them as unknown and the explicit `swiftpm.manifest` check
  provides them. This is a feature: evaluating a manifest runs project code and
  must be authorized.
