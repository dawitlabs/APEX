# 0013 — What a bounded lexer may claim, and the rules that were deferred

- Status: Accepted
- Date: 2026-12-05

## Context

Several Round 03 rule candidates need to know something about source code:
whether a module imports another module, whether a file uses a concurrency
escape hatch, whether a force unwrap appears in a high-risk module.

APEX has a compiler-first principle ([ADR 0003](0003-compiler-first-analysis.md))
and no third-party dependencies ([ADR 0002](0002-no-third-party-dependencies.md)),
so there is no SwiftSyntax and no Kotlin PSI. The available options were: run the
compiler (needs authorization, a toolchain, and in Kotlin's case a toolchain this
host does not have); add SwiftSyntax; or scan text.

Scanning text is where static analysis tools go wrong, and the failure is always
the same shape. `grep -c "import Security"` matches a line in a comment, a URL in
a doc string, a Markdown code block inside a doc comment, and a line inside
`#if DEBUG` that never compiles for the shipping configuration. A tool that
reports those as dependencies is not measuring the program.

## Decision

One lexer, `SourceLexer`, shared by both languages, whose entire job is to
answer *which bytes of this file are code*. It tracks, for Swift and Kotlin:

- `//` line comments to end of line.
- `/* ... */` block comments, **nested**, which Swift allows and which a naive
  scanner closes too early.
- `"..."` strings with backslash escapes.
- `"""..."""` multiline strings in both languages.
- `#"..."#` raw strings in Swift, with any number of pounds, where `\` is not an
  escape, and `$`-interpolation in Kotlin raw strings.
- `'...'` character literals in Kotlin.

It does not evaluate `#if`. A line inside conditional compilation is code, and a
finding there carries a limitation saying the branch may not be compiled. This is
a deliberate false positive in exchange for not silently missing a real import.

What the lexer licenses, and nothing more: a rule may claim that **a token
appears in the code of a file**, at a line and column. That is recorded as
`EvidenceQuality.lexical`. It is never recorded as `proven`.

### Rules built on it

`arch.forbidden-import` and `arch.layer-cycle` extract import statements. An
import is the one construct where lexical analysis is close to sound: in both
languages it is a top-level statement, it cannot be built from an expression,
and its module path is a dotted identifier. The rules are **policy-driven**: the
owner declares layers by path and declares which layer may not import which.
APEX never infers an architectural boundary from a directory name, because
`Sources/Foo` is a SwiftPM convention and not a statement of intent.

### Rules deferred, with the reason

- **Force unwrap and force try policies.** `!` is unambiguous only with types.
  `a! + b`, `[Int]!`, `try!`, `foo!.bar`, an operator named `!=`, and a
  negation `!flag` are all the same byte. A rule that cannot tell a force unwrap
  from a negation would report the whole repository. Deferred until there is a
  parser.
- **Concurrency escape hatches.** `Task.detached`, `GlobalScope`,
  `@unchecked Sendable` and `nonisolated(unsafe)` are findable lexically, and
  finding them proves nothing: each is the correct answer in some code. They belong in a
  contextual policy check at best, and a policy check whose entire content is "this identifier appears"
  adds a configuration surface and no information. Deferred to APEX Efficiency,
  where the measurement that makes them meaningful belongs.
- **Sensitive logging patterns.** Needs to know that the value flowing into the
  log is sensitive. That is taint analysis, not lexing.
- **Privacy usage descriptions.** Reading `NSCameraUsageDescription` out of a
  source `Info.plist` is easy; knowing which the application needs requires
  knowing which APIs it calls. A policy listing the required keys is
  implementable and was left out of the initial catalogue because its finding
  would say only what the policy already said.

## Consequences

- Thirteen rules, of which two read source code and eleven read structured
  configuration, which is where read-only inspection is strongest.
- Every source-level finding carries `evidenceQuality: lexical` and a limitation
  naming conditional compilation.
- The lexer is tested against comments, nested block comments, every string
  form, escapes, Unicode, conditional compilation and identifiers that merely
  resemble the token. Those tests are the reason to trust the two rules that use
  it, and they are the negative controls the rule catalogue rests on.
- If SwiftSyntax is ever justified, these two rules become `syntactic` and the
  deferred ones become possible. That is a new ADR, not an edit to this one.
