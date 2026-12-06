# Design systems, tokens and visual evidence

APEX renders no interface. It reads what a project declares — DTCG token
documents and an `.apex/design.json` — resolves the token graph, and checks the
declarations against each other and against the accessibility standards the
project names. Everything on these pages follows from that one fact, and from a
second: there is no score.

| Page | What it covers |
| --- | --- |
| [design-system.md](design-system.md) | `.apex/design.json` field by field, and what each contract establishes |
| [token-schema.md](token-schema.md) | Resolution: aliases, cycles, themes, platform overrides, provenance and limits |
| [dtcg-subset.md](dtcg-subset.md) | The ten DTCG types implemented, the three recognised and refused, and the units |
| [typography.md](typography.md) | Type contracts, the sp rule, and why Dynamic Type cannot be established here |
| [color.md](color.md) | Declared colour pairs, sRGB only, and the four WCAG standards selectable |
| [layout.md](layout.md) | Spacing rhythm as an observation, required insets, and touch targets per standard |
| [iconography.md](iconography.md) | The icon registry, accessibility labels, and the absent symbol inventory |
| [materials.md](materials.md) | Shadows, borders, translucency, and what a contrast ratio cannot say about them |
| [components.md](components.md) | Required states, state ownership, and the slot-level token check |
| [ux-flows.md](ux-flows.md) | Flow graphs: dangling references, reachability, and declared recovery paths |
| [accessibility.md](accessibility.md) | What the design checks establish, and the eight workflows only a device can |
| [motion.md](motion.md) | Nominal durations, easing, reduced motion, and why no duration ships |
| [native-exports.md](native-exports.md) | Five targets, which one has been compiled, and the escaping and collision rules |
| [visual-regression.md](visual-regression.md) | Screenshot records, the twelve incompatibility reasons, and the absent decoder |
| [visual-review.md](visual-review.md) | The human review: thirteen dimensions, no score, and how to run one |
| [playbooks/README.md](playbooks/README.md) | Six product-shape playbooks, advisory and independently written |
| [measurements.md](measurements.md) | What resolution, audit and export were measured to cost, and the floor they sit on |
| [limitations.md](limitations.md) | Everything on one page, for a reader deciding whether to trust an audit |

## The shortest useful path

```sh
# What the project declares, and what APEX can evaluate from it
apex design inspect .

# Parse the token documents, following no alias
apex design tokens validate .

# Resolve the graph, in the base theme and in a declared one
apex design tokens resolve . --theme dark

# Check every declaration against every other
apex design audit .

# One ad-hoc contrast ratio, with no project at all
apex design contrast --foreground "#1A1A1A" --background "#FFFFFF"

# Generate constants, into a directory you name
apex design export . --target swift --export-to Generated --preview
```

`Fixtures/DesignSystemProject` is a complete, valid example — an invented
product called Ledger, not a recommendation — and
`Fixtures/BrokenDesignSystem` exercises every defect the checks can report. The
second one's audit genuinely fails.

## What an audit never says

- That the product looks good. Composition, hierarchy, density, iconographic
  consistency and perceived responsiveness are judgements;
  [visual-review.md](visual-review.md) is the workflow for them.
- That a screen was rendered, an image was opened, a simulator was run or an
  assistive technology was exercised. None of that happens anywhere in this
  build.
- That a token file is what the application actually uses. A generated constant
  is the value the documents declare; whether the code reads it is not
  established here.
- That a pixel difference is a regression, or that a pixel-identical capture is
  evidence of anything beyond two files being the same file.
- That absence of an observation is a pass. A check reported `not_applicable`,
  `skipped`, `not_executed` or `inconclusive` established nothing.
