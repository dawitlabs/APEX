# The skill catalogue

Ten skills, each a directory under `Skills/` holding a `SKILL.md` with YAML
front matter declaring `name` (which must match the directory) and
`description`. That is the installed skill layout for both Claude Code and
Codex, so one canonical file serves both and nothing is duplicated per client.

| Skill | What it covers |
| --- | --- |
| `apex-master` | Which skill to load, the seven engineering modes, the sequence, and the sentences to refuse to write |
| `apex-verification` | Discovering, verifying, auditing and benchmarking a Swift or Kotlin project |
| `apex-sentinel` | The rule engine: eight outcomes, evidence quality, the gate, baselines against suppressions, architecture rules |
| `apex-performance` | Velocity and Efficiency: the host-measurement boundary first, then budgets and comparison |
| `apex-experience` | Interaction and media evidence: imported provenance, opt-in invariants, the authorization clauses that actually judge privacy |
| `apex-design` | Tokens, contrast, contracts, exports and visual evidence, with the human half kept separate from the arithmetic |
| `apex-ecosystem` | Native platform capabilities, the ten evidence levels, the capability policy, declared on-device models |
| `apex-certification` | The release gate: artifact inspection without extraction, seven outcomes, waivers |
| `apex-native` | Mobile engineering judgement — SwiftUI, Compose, navigation, concurrency, media, offline, release — marked *Checked* or *Not checked* throughout |
| `apex-agent` | The agent layer itself: the context document, checkpoints, the MCP tools, the installer |

## Why ten and not more

The brief for this round suggested thirteen. These ten are the honest shape of
the product:

- **Velocity and Efficiency are one engine**, so they are one skill. Two would
  imply two boundaries where there is one.
- **Touch, media and accessibility are one module** (`ApexExperience`), and the
  thing a reader most needs to get right — that an emitted event is not proof
  of physical output — is the same sentence in all three.
- **On-device intelligence lives in the ecosystem module** and its boundary is
  one paragraph: no model artifact is parsed, loaded or run, in any format.
- **Verify and certify are existing skills**, not new ones.

A skill per command would be a catalogue a reader has to search. A skill per
engine is a catalogue they can hold.

## Progressive disclosure

Each `SKILL.md` leads with the boundary, then the commands, then the
limitations, then links to the documentation that goes deeper. The pattern is
deliberate: the first paragraph is the thing that stops a wrong sentence being
written, and a reader who stops after it has still got the important part.

`apex-master` is the entry point and carries the selection table, so loading
one skill is enough to find the right one.

## What a skill is not

**Not a permission.** Both clients still apply their own tool approval. A
skill tells an agent how to use APEX; it grants nothing.

**Not an analyzer.** `apex-native` is mostly engineering judgement, and says so
in its first line. Where a claim is checked by a deterministic analyzer the
skill says *Checked*; where it is not it says *Not checked*. Pretending
otherwise would be the characteristic failure of a skill about mobile
engineering.

## Installing them

```sh
apex agent install --claude      # .claude/skills/<name>/SKILL.md
apex agent install --codex      # .agents/skills/<name>/SKILL.md
```

Or copy a directory into `~/.claude/skills/` by hand. The installer reads them
from `Skills/` rather than from the binary, so there is one copy to edit.

Claude Code can validate them without a model session:

```sh
claude plugin validate .
```

On 2026-12-07, against Claude Code 2.1.337, that reported `success: true` with
no errors and no warnings.
