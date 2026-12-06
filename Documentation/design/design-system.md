# `.apex/design.json`

The one document APEX reads to know what a project's design system claims. It
is optional: a project without one gets `not_applicable` from every design
rule, which is not a pass. Every contract inside it is also optional, and an
absent contract is never inferred — APEX pairs no colours, chooses no grid and
requires no component state by itself.

Schema version 1. Every collection and every optional field has a documented
default, so a document may declare only what it means to be held to. A key
APEX does not know is ignored by the decoder, which is the one place a typo can
cost you: a misspelled `colorPairs` leaves the contrast check
`not_applicable`, and `apex design inspect` prints the counts it read so that
is visible rather than silent.

## The whole document

```json
{
  "schemaVersion": 1,
  "id": "example.ledger",
  "name": "Ledger",
  "version": "0.4.0",
  "tokenFiles": ["tokens/primitives.json", "tokens/semantic.json"],
  "platforms": ["apple"],
  "brand": { "...": "..." },
  "themes": [ { "...": "..." } ],
  "typography": [ { "...": "..." } ],
  "colorPairs": [ { "...": "..." } ],
  "layout": { "...": "..." },
  "icons": [ { "...": "..." } ],
  "components": [ { "...": "..." } ],
  "flows": [ { "...": "..." } ],
  "motion": [ { "...": "..." } ],
  "visualEvidence": ["evidence/baseline.json"],
  "limits": { "maximumChainLength": 32, "maximumValueDepth": 16, "maximumTokens": 100000 }
}
```

`id`, `name`, `version` and `tokenFiles` are required. Every path is
project-relative and refused if it leaves the project root.

## What each section establishes

| Section | Check | Establishes | Does not establish |
| --- | --- | --- | --- |
| `tokenFiles` | `design.tokens.resolution` | Every declared token resolves to a typed value | That the application reads any of them |
| `brand` | `design.brand.protected-tokens` | Each protected token still resolves | That the brand is recognisable |
| `themes` | all | Each theme's overrides apply to declared tokens | That a theme was ever rendered |
| `typography` | `design.typography.contracts` | Font size unit and line-height bounds hold | That text is legible, or that Dynamic Type works |
| `colorPairs` | `design.color.contrast` | Each declared pair meets its declared standard | That the pair ever appears together on screen |
| `layout.rhythms` | `design.layout.rhythm` | Which spacing tokens are off the declared step | That the grid is the right grid |
| `layout.touchTargets` | `design.layout.touch-targets` | Declared sizes against a named standard | That a finger can reach the control |
| `layout.requiredInsetTokens` | `design.layout.rhythm` | Each named inset token resolves | That the insets are applied |
| `icons` | `design.icons.registry` | Every icon a component shows is declared, and labelled | That the icons look drawn by one hand |
| `components` | `design.components.states` | Every required state is declared, with resolving tokens | That the states are implemented |
| `flows` | `design.flows.graph` | No dangling or unreachable destination; declared recovery paths exist | That the flow is navigable |
| `motion` | `design.motion.policy` | Nominal durations against the project's own limits | What any animation actually took |
| `visualEvidence` | `design.evidence.visual` | Each record is internally consistent | Anything about the images |

## `platforms`

The platforms this system targets: `apple`, `android`, `portable`. It decides
which units `design.units.platform` accepts and which icon platform names are
expected. A system declaring both platforms is checked against both.

## `brand`

```json
"brand": {
  "name": "Ledger",
  "statement": "Quiet, dense, legible at a glance.",
  "protectedTokens": ["color.signal.600", "color.ink.900"],
  "assets": ["brand/wordmark.svg"]
}
```

A protected token that no longer resolves is a defect. A theme that overrides
one is an **observation**, not a defect: a brand colour legitimately changes in
dark mode, and whether a given change is still the brand is a judgement APEX
does not make. The override is reported with the value it sets so a reviewer
can decide.

## `themes`

```json
{
  "id": "dark",
  "title": "Dark",
  "appearance": "dark",
  "overrides": { "color.paper": { "value": "#14161A" } },
  "platformOverrides": { "android": { "size.body": { "value": 16, "unit": "sp" } } }
}
```

`appearance` is `light`, `dark`, `increased_contrast` or `unspecified`. An
override is applied to the token's **written** value before substitution, so an
override may itself be an alias. A platform override is applied after the
theme's own, so it is the most specific. Overriding a token no document
declares is reported, not applied.

Every check that depends on resolved values is evaluated once per declared
theme as well as in the base, and a colour pair naming a theme the system does
not declare is a defect.

## `limits`

```json
"limits": { "maximumChainLength": 32, "maximumValueDepth": 16, "maximumTokens": 100000 }
```

Bounds on resolution, so a hostile or accidental document cannot drive
unbounded work. Exceeding one is reported with the limit named; see
[token-schema.md](token-schema.md).

## Validation

`apex design inspect` loads and validates the document without resolving
anything expensive. It refuses:

- a duplicate id among themes, typography contracts, colour pairs, touch
  targets, icons, components, flows or motion declarations
- a path that leaves the project root, in `tokenFiles`, `visualEvidence` or
  `brand.assets`
- a schema version other than 1
- a component declaring the same state twice

A document that fails validation makes every design rule `inconclusive`. It is
never a pass.
