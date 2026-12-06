# Every limitation on one page

For a reader deciding whether to trust an `apex design` report. Nothing here is
hidden in the implementation: each item is printed next to the verdict it
qualifies, and this page only collects them.

## The three that cover everything else

1. **APEX renders nothing.** No screen, no image, no simulator, no device, no
   assistive technology. Every verdict is about a declaration in a file.
2. **There is no score.** No total, no grade, no percentage, and nothing to
   optimise. Twelve checks, each with its own outcome.
3. **Absence of a finding is not a pass.** `not_applicable`, `skipped`,
   `not_executed`, `inconclusive`, `unsupported` and `infrastructure_error` all
   establish nothing, and the report says which.

## Tokens

- A token APEX could not resolve has **no value**. Nothing defaults to black,
  white, zero or an empty string, and the outcome is `partial` or `failed`
  rather than `complete`.
- Ten DTCG types are implemented. `gradient`, `strokeStyle` and `transition`
  are recognised and refused by name; anything else is `unknown-type`.
  A refused group is **not parsed**, and everything in it is reported.
- sRGB only. Another colour space is refused rather than converted: the
  conversion needs a white point and transfer function the document does not
  state.
- No unit converts to another. `pt`, `dp`, `sp`, `px` and `rem` are comparable
  only with themselves.
- A translucent colour cannot be used in a contrast computation.
- Nothing in a token document is executed, and `$extensions` is kept verbatim
  and never interpreted.

## Contracts

- Every contract is **opt-in**. APEX pairs no colours, chooses no grid,
  requires no component state, requires no recovery path in a flow and ships no
  animation duration. A project that declares nothing gets `not_applicable`.
- A contract is about tokens, not about code. Nothing establishes that the
  application reads any token, implements any state, or navigates any flow.
- A spacing token off a declared grid is an **observation**, permanently. So is
  a theme overriding a protected brand token, a platform with no declared icon
  name, a component with no state owner, a motion declaration silent about
  reduced motion, and a touch target declared in a unit the standard is not
  written in.
- `scalesWithUserTextSize` on Apple cannot be established from a point value.
- A declared touch-target size is not a hit area: gesture regions, insets and
  overlapping views decide that.
- A nominal duration is not a measured one.

## Accessibility

- Four questions are answerable here: declared contrast, declared target size,
  icon labels, and the Android `sp` rule. Everything else — screen-reader
  output, Dynamic Type, focus order, reduced motion, reduced transparency,
  colour independence, hit areas, assistive-technology interaction — needs a
  device, and is reported as unexecuted rather than as satisfied.
- Colour independence specifically: a design conveying state by colour alone
  passes every contrast check in this build.

## Exports

- Only the plain Swift target has ever been compiled. SwiftUI, Kotlin and
  Compose output has never been compiled on this host — no Xcode, no iOS SDK,
  no `kotlinc`, no Gradle, no JVM — and each file says so in its own header.
- A token in a unit the target's platform does not have is **excluded** with
  its reason, never converted. The JSON target carries every unit because it
  names them.
- An identifier collision is refused rather than renamed, and both tokens are
  named.
- A generated constant is the value the documents declare. Whether the
  application uses it is not established.

## Visual evidence

- APEX captures no screenshot. Every record is imported, and
  `mechanism` records who captured it; none of the values is APEX.
- No image is decoded. Comparison is capture metadata plus the SHA-256 of the
  bytes, so there is no difference percentage, no anti-aliasing tolerance and
  no per-region difference.
- A pixel difference is **not** a regression, and does not fail the command.
  An incompatible pair does fail, because the comparison asked for was not
  possible.
- Identical bytes establish that two files are the same file. Not that the
  interface is correct, that the capture is current, or that it came from the
  build it names.
- APEX cannot tell which screens were never captured.
- `--pixel` is reported `pixel_comparison_unsupported`.

## Review

- A review is one or more people's judgement, recorded. It is not a
  measurement, not usability testing, and not a gate.
- A dimension nobody assessed is listed as unassessed, never counted as
  approved.
- A verdict moving to `approved` records that the reviewer is satisfied. It
  does not establish that users find the result better.

## And the one that matters most

A design system that passes every check here can still be hard to use.
Composition, hierarchy, density, iconographic consistency and perceived
responsiveness are judgements. [visual-review.md](visual-review.md) is the
workflow for them, and the audit prints a pointer to it every time it runs.
