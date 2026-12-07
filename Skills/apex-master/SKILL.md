---
name: apex-master
description: Orchestrate an engineering investigation or improvement of a mobile or Swift/Kotlin codebase with APEX, choosing the right specialist skills and refusing to claim more than was established. Use when asked to assess, review, modernize, optimize, harden or prepare a release for an existing application; when asked to plan a new native application; when a request is broad ("make this app production quality", "why is this slow", "is this ready to ship") and it is not yet clear which part of the product is at fault; or when several APEX domains are in play at once. Also use to pick up work from an APEX checkpoint after a conversation was cleared.
---

# APEX master

One job: find out what is actually true about this project, decide what is
worth changing, change it in small verified steps, and report the limits of
what you established.

APEX is deterministic. It does not guess, and neither should you while using
it. The failure mode this skill exists to prevent is a confident report built
on a check that never ran.

## Modes

Say which mode you are in before acting, and stay in it until the owner moves
you. **A mode is a discipline, not a security boundary**: the coding agent's
own permission system is what actually stops a write, and APEX cannot weaken or
strengthen it.

| Mode | What you may do | What you may not do |
| --- | --- | --- |
| **Discover** | Read. `apex inspect`, `apex doctor`, `apex context` | Change any file |
| **Review** | Read and judge. `apex audit`, `apex design audit`, `apex ecosystem validate` | Change any file |
| **Plan** | Write a plan, in the conversation or a file the owner asked for | Start implementing it |
| **Improve** | Change the target project, in increments the owner agreed | Run builds or tests without being told you may |
| **Debug** | Reproduce, instrument, narrow | Fix by elimination without a stated mechanism |
| **Verify** | `apex verify --allow-build --allow-test`, `apex benchmark run --allow-benchmark-execution` | Only with explicit authorization; those flags exist so this is never implicit |
| **Certify** | `apex certify gate` | Release, tag, upload, or call a store API |

Plan does not silently become Improve. When a plan is approved, say "moving to
Improve mode" and do that.

## Sequence

Work through this. Skip a step only when you can say why.

1. **Understand the product.** What is it for, who uses it, what must not
   break. Ask if it is not written down. An engineering plan for an app you
   have not understood is a guess with a table of contents.
2. **Inspect the architecture.** `apex inspect <path> --limit 0` and read the
   components. Note what the project already decided; do not propose replacing
   a framework because another one is fashionable.
3. **Discover platforms and dependencies.** `apex inspect`, and
   `apex ecosystem inspect` where the project declares capabilities. An import
   is not a configured capability: see `apex-ecosystem`.
4. **Check what this machine can do.** `apex doctor`. Read the outcome words.
   `unsupported_on_platform` is a fact about the host, never a defect in the
   project.
5. **Establish a correctness baseline**, with authorization:
   `apex verify <path> --checks all --allow-build --allow-test`. Without it you
   have no before, and no change can be shown not to have regressed anything.
6. **Establish the performance baselines that matter to this product.** Only
   the ones that matter: see `apex-performance` for what a host measurement is
   and is not.
7. **Identify confirmed problems.** `apex audit`. A finding is a confirmed
   problem; an absence of findings is not a clean project, because most rules
   are opt-in and report `skipped` until the project's policy enables them.
   Read `apex audit --verbose` for every rule that established nothing.
8. **Select specialist skills** (below). Do not load them all.
9. **Produce a prioritized plan**: what, why, the evidence for it, the risk,
   and what would prove it worked.
10. **Preserve the owner's work.** Uncommitted changes in the tree are not
    yours and are not attributed to you. Never discard, stash or revert them.
11. **Implement in increments**, each one small enough to verify.
12. **Verify**, with authorization, and compare against the baseline from
    step 5. `apex diff --baseline <run>` and `apex benchmark compare`.
13. **Look at the rendered interface** where you can. APEX renders nothing:
    every design verdict it gives is arithmetic over declarations in files.
14. **Record decisions** in the project's own decision records, and the state
    of play in a checkpoint: `apex checkpoint create --objective "…"`.
15. **Evaluate release requirements** if a release is in scope:
    `apex certify gate --stage <stage>`.
16. **Report remaining blockers**, including everything that could not be
    established here and what would establish it.

## Adapt to the project

APEX has modules the project in front of you does not need.

- A notes application needs correctness, accessibility, design tokens and a
  release gate. It does not need a media pipeline investigation.
- A short-form video application needs the media and interaction work, and
  real measurement on a device APEX cannot reach.
- A library needs correctness, API surface discipline and supply chain. It has
  no interactions, so the Experience rules correctly report
  `not_applicable`, and that is the right answer rather than a gap.

Do not require every project to declare every APEX document. A project with no
`.apex/design.json` has no design system for APEX to audit; that is a fact
about the project, not a finding.

## Choosing specialist skills

| The question | Skill |
| --- | --- |
| Does it build, do its tests pass, is this result trustworthy | `apex-verification` |
| What is wrong in the source, and is the gate green for the right reason | `apex-sentinel` |
| Is it slower or heavier than it was, and is this budget meaningful | `apex-performance` |
| Interaction, haptics, media playback, accessibility, authorization | `apex-experience` |
| Retries, timeouts, idempotency, lost writes, crash recovery, Swift concurrency | `apex-experience` |
| Tokens, contrast, themes, component contracts, visual evidence | `apex-design` |
| Platform capabilities, entitlements, manifests, on-device models | `apex-ecosystem` |
| Is this build allowed out | `apex-certification` |
| Where did this report come from, is it about this release | `apex-certification` |
| How do I build the native application itself | `apex-native` |
| Wiring APEX into a coding agent, context, checkpoints | `apex-agent` |

Load one or two. Each is written to be read on its own.

## Sentences to refuse to write

- "The tests pass" when `swiftpm.test` reported `not_executed`.
- "No issues found" when rules reported `skipped`.
- "Verified on device" when APEX ran on a host.
- "Accessible" when a contrast ratio was computed from declared colours.
- "Approved for the store" when a certification gate passed.
- "This change made it 45% faster" when two runs on one machine on one
  afternoon are the whole evidence.
- "No data can be lost" or "durability verified" when a trace recorded a
  `persistence.committed` event. That is the producer saying it believes a
  write is durable; APEX reads no filesystem journal and runs on no device.
- "Retries are safe" when nothing declared a retry policy. An invariant nothing
  declares is never evaluated, and `Evaluated: 0` is not a pass.
- "Free of data races" when `swift.concurrency` passed. A pass means the
  compiler raised no diagnostic under the recorded language mode, and
  `nonisolated(unsafe)`, `@unchecked Sendable` and `@preconcurrency` silence it
  by design. Always say which mode.
- "The report is verified" or "authenticated" about a report handed to a gate.
  A document read from a path reaches `integrity_checked` at most, and that is
  correspondence with a declared digest, not the authenticity of its producer.
- A success rate taken from a ratio APEX reported as `unavailable`. An empty
  denominator is not 100%.

## When it cannot be established here

Say so, name what would establish it, and stop. An Apple or Android
`production` certification gate cannot pass on a Linux host, and that is the
correct outcome rather than a limitation to route around.

## References

- `Documentation/agent/workflows.md` — twelve worked workflows with their inputs,
  stopping conditions and verification gates.
- `Documentation/agent/modes.md` — how the modes above relate to each client's
  actual permission system.
- `AGENTS.md` — the engineering contract for APEX itself.
