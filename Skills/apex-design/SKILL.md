---
name: apex-design
description: Inspect, validate and audit a design system with the APEX CLI — DTCG design tokens, typography, colour contrast, spacing, touch targets, icons, component states, navigation flows, motion, native token exports and screenshot evidence — then report only what was actually established. Use when asked to check or audit a design system, validate or resolve design tokens, find contrast or accessibility problems in declared colours, check component state coverage or a navigation graph, generate Swift or Kotlin constants from tokens, compare screenshot evidence, or set up design verification for a Swift or Kotlin project. Also use when a claim about a design system's consistency, accessibility or visual regression needs checking rather than assuming, and when asked to review a UI's design quality, where the automated part and the human part must be kept separate.
---

# APEX design

Establish what a design system actually declares, and report nothing more.

The one thing to hold onto: **APEX renders nothing.** No screen, no image, no
simulator, no device, no assistive technology. Every verdict is arithmetic over
declarations in files. A design system that passes every check can still be
hard to use, and saying so is part of the job rather than a caveat to bury.

There is also **no score**. Twelve checks, each with its own outcome. If asked
for a number, give the defect count and the outcome per check — never a grade.

## Before anything else

```sh
apex --version
apex design inspect .
```

`inspect` prints what the project declares and what APEX could resolve from it:
the system's id and version, the token documents, the resolution outcome, a
count per token type, the themes, and how many of each contract exist. Read it
before planning anything else. If there is no `.apex/design.json`, every design
command exits 2 and says so — that is the project declaring no design system,
not a failure.

## The commands

```sh
apex design inspect .                      # what is declared, and what resolved
apex design tokens validate .              # parse the documents, follow no alias
apex design tokens resolve . --theme dark  # resolve the graph, in a theme
apex design audit .                        # every check
apex design audit . --check design.color.contrast
apex design contrast --foreground "#1A1A1A" --background "#FFFFFF"
apex design export . --target swift --export-to Generated --preview
apex design compare . --baseline evidence/before.json --candidate evidence/after.json
apex design report . --format markdown --output design.md
```

Exit codes: 0 every selected check completed and found no defect; 1 a check
found a defect or a comparison was not possible; 2 the invocation was wrong, or
the project declares no design system.

`--format json` on any of them, for machine reading. Every path option is
project-relative and refused if it leaves the project root.

## Reading the resolution

```
Tokens:   58 of 61 resolved — PARTIAL
```

Four outcomes, and only one of them means every token resolved:

| Outcome | Means |
| --- | --- |
| `complete` | Every declared token resolved |
| `partial` | Some did not, and each failure is named |
| `failed` | Nothing resolved, or a limit was exceeded |
| `empty` | No token was declared |

**A token APEX could not resolve has no value.** Nothing defaults to black,
white or zero. If you are asked what a token is worth and it did not resolve,
the answer is that it did not resolve, with the diagnostic.

`tokens validate` parses and follows no alias; `tokens resolve` follows them.
Do not report a clean `validate` as a working token graph — a dangling alias
passes validation and fails resolution.

## Reading an audit

Twelve checks, each reported with one outcome:

| Outcome | Establishes the defect is absent |
| --- | --- |
| `PASSED` | yes |
| `FINDINGS` | no — defects are listed |
| `NOT APPLICABLE` | **no** — nothing was declared to check |
| `SKIPPED` | **no** — not selected by the invocation |
| `NOT EXECUTED` | **no** — evidence was declared and could not be read |
| `INCONCLUSIVE` | **no** — something could not be read |

Four of those six establish nothing. `apex design audit` prints a count of
checks that established nothing, and naming them is the single most useful
thing a report can do.

**A defect is not an observation.** Defects fail the command. Observations are
notes about declared policy — a spacing token off the declared grid, a theme
overriding a brand colour, a component with no named state owner, a motion
declaration silent about reduced motion — and they never fail anything. Never
report an observation as a problem to fix without saying it is an observation
and why it may be deliberate.

## The twelve checks, and what each cannot say

| Check | Establishes | Does not establish |
| --- | --- | --- |
| `design.tokens.resolution` | Every declared token resolves | That the app reads any token |
| `design.brand.protected-tokens` | Protected tokens still resolve | That the brand is recognisable |
| `design.color.contrast` | Declared pairs meet declared standards | That a pair appears together, or that text is readable |
| `design.typography.contracts` | Font-size units and line-height bounds | Legibility, or that Dynamic Type works |
| `design.units.platform` | No Android unit under an Apple contract | Anything about layout |
| `design.layout.rhythm` | Which tokens are off the declared step | That the grid is right, or applied |
| `design.layout.touch-targets` | Declared sizes against a named standard | That a finger can reach the control |
| `design.icons.registry` | Icons are declared and labelled | That any icon exists or looks right |
| `design.components.states` | Required states are declared with resolving tokens | That the states are implemented |
| `design.flows.graph` | No dangling or unreachable destination | That the flow is navigable |
| `design.motion.policy` | Nominal durations against the project's own limits | What any animation took |
| `design.evidence.visual` | Records are internally consistent | Anything about the images |

The design rules also run inside `apex audit`, as twelve Sentinel rules named
`design.*`, where they share one parse and one resolution and support baselines
and suppressions like any other rule.

## Contrast, carefully

The ratio comes from WCAG 2.2's relative-luminance formula, in sRGB, through
the same calculator the rest of APEX uses. Three standards are selectable:
`wcag22_aa` (4.5:1, 3:1 large text), `wcag22_aaa` (7:1, 4.5:1) and
`wcag22_non_text` (3:1).

Four things to get right when reporting:

- **APEX pairs no colours.** A system that declares no pair gets
  `not_applicable`. That is not a clean contrast result; it is no result.
- **Purpose decides the threshold.** `#767C87` on white is about 4.2:1: a
  failure for body text, a pass for a border.
- **A translucent colour is refused**, correctly: what is behind it decides the
  answer.
- **Colour independence is not checked.** A design using red and green and
  nothing else passes every contrast check here.

`apex design contrast --foreground --background` computes one ratio with no
project at all, which is the fastest way to answer "would this pair pass".

## Units never convert

`pt`, `dp`, `sp`, `px` and `rem` are comparable only with themselves. A 16 dp
token against an 8 pt grid is a defect, not a 2-step value. If asked to convert
one to another, say that APEX refuses to and why: they are logical units on
different platforms with different density buckets.

On Android, only `sp` scales with the user's text size, and a role declared to
scale while sized in `dp` is a defect worth leading with.

## Exports

Five targets. **Only the plain Swift target has ever been compiled** — by the
real compiler, in APEX's own test suite. SwiftUI, Kotlin and Compose output has
never been compiled on the host that generates it, each file says so in its own
header, and so should you.

- A token in a unit the target's platform does not have is **excluded** with
  its reason, never converted, and every exclusion is in the generated header.
- An identifier collision is refused, naming both tokens, rather than renamed.
- `--export-to` is project-relative. Without `--preview`, a file is written only
  if the path is free or the existing file carries `Generated by APEX`.
  A refusal fails the command and leaves that file untouched.
- Always offer `--preview` first when a project has not been exported before.

## Screenshot evidence

APEX captures no screenshot and decodes no image. `compare` answers two
questions: are these two captures the same visual workload (twelve named
reasons they may not be), and are the bytes identical.

- **A pixel difference is not a regression** and does not fail the command.
- **An incompatible pair does fail**: the comparison asked for was not
  possible.
- `--pixel` reports `pixel_comparison_unsupported`. Do not describe APEX as a
  visual regression tool that compares pixels.
- `mechanism` says who captured it, and none of the values is APEX. A
  `synthetic` capture is a fixture, never a photograph of an interface.

## The human half

When asked to review a UI's design quality, keep the two halves separate and
say which is which:

1. Run `apex design audit` and report its defects. That is the automated half,
   and it is about declarations.
2. For composition, hierarchy, density, iconographic consistency and perceived
   responsiveness, use the thirteen questions in
   `Documentation/design/visual-review.md`. Those are judgements. State them as
   your judgement, with what you looked at.

Never convert the second into a number, and never present it as something APEX
established.

## Reporting back

State these separately, and omit none:

1. What the project declares, from `inspect`: the resolution outcome and the
   contract counts.
2. The outcome of each check, in APEX's own word.
3. The defects, with the subject and the evidence line APEX printed.
4. The observations, labelled as observations, with why each may be deliberate.
5. Which checks established nothing, and why.
6. What the audit explicitly does not establish — the limitations are in the
   output.

Good: "61 of 61 tokens resolved. Eleven checks passed and
`design.evidence.visual` is `not_executed`: `evidence/baseline.json` is
declared and could not be read, so nothing is established about the
screenshots. Two observations: `space.optical-nudge` is 6 pt against a declared
4 pt step, and the `body-copy` typography contract declares Dynamic Type, which
cannot be established from a point value. No defects. Nothing here says the
product looks good — composition, hierarchy and density are judgements and I
have not looked at a screen."

Good: "Three defects. `semantic.color.border.subtle` is 2.63:1 against its
declared 3:1 non-text requirement. `button.primary` requires a `pressed` state
and declares no tokens for it. The `checkout` flow requires an `offline`
destination and declares none. The contrast figure is WCAG 2.2 SC 1.4.11
arithmetic over declared sRGB values; it does not establish that the border is
visible on a device."

Bad: "The design system scores 85/100 and looks consistent."

Bad: "No contrast issues found." — when the check reported `not_applicable`
because no pair was declared.

## When this is the wrong skill

Running a project's own tools, reading test counts, auditing source-level
policy or benchmarking is the `apex-verification` skill's. Native platform
integrations, the capability policy and on-device models are the
`apex-ecosystem` skill's — including anything about health data, consent or
local inference, where the vocabulary is evidence levels and authorization
invariants rather than tokens and contracts.

## Reference

`Documentation/design/README.md` indexes seventeen pages; the ones worth
opening when a question gets specific:

- `token-schema.md` — aliases, cycles, themes, provenance, limits
- `dtcg-subset.md` — the ten implemented types, the three refused, the units
- `design-system.md` — every `.apex/design.json` field
- `native-exports.md` — targets, escaping, identifier rules, write refusals
- `visual-regression.md` — records, the twelve incompatibility reasons
- `visual-review.md` — the thirteen human questions
- `limitations.md` — everything on one page
- `playbooks/` — six product shapes and the contracts worth declaring for each
