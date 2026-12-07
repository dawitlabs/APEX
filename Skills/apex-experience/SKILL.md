---
name: apex-experience
description: Validate interaction, media, haptic, accessibility and authorization evidence from a mobile application with APEX, from an imported interaction trace the application itself recorded. Use when asked about touch handling, gesture conflicts, scroll or playback behaviour, haptic feedback, video or audio pipelines, reduced-motion support, screen-reader and Dynamic Type support, touch target sizes, or whether a user authorized something before the app used it. Also use when somebody claims an app is accessible, or that a haptic fired, and the claim needs checking.
---

# APEX experience

The one module that reads evidence APEX did not produce. An application
records an interaction trace; APEX imports it, bounds it, validates its
lifecycle invariants and derives metrics from it.

## Five things to get right

Get any of these wrong and the report says more than the evidence does
(`Documentation/decisions/0016-interaction-evidence-module.md`,
`Documentation/experience/limitations.md`).

1. **Every import rewrites provenance to `imported`** and keeps the producer's
   own claim. APEX did not observe the interaction; it read somebody's record
   of it.
2. **An emitted event is never proof of physical output.** A haptic event is a
   *request* for a haptic. A readiness callback is a callback. Nothing here
   establishes that a motor moved or a frame appeared.
3. **Every invariant is opt-in.** Absence of a finding is not a pass, and five
   outcomes exist that are not one.
4. **Every derived number is `trace_derived` / `interaction_trace`** and cannot
   be compared with a host-process measurement from `apex benchmark`.
5. **A metric the events cannot yield is `unavailable`, with the missing event
   named** — never zero.

## Commands

```sh
apex experience contracts <path>                    # the invariants this project declared
apex experience validate <path>                     # judge the declared traces
apex experience validate <path> --file <trace> --metrics
apex experience inspect <path>
apex experience measure <path>
apex experience accessibility <path>
apex experience synthesize <path> --scenarios 3     # a trace for testing the tooling itself
```

A project with no `.apex/experience.json` has no interactions for APEX to
judge, and both Experience rules correctly report `not_applicable`. That is the
right answer, not a gap.

## Producing a trace

The portable producer in APEX's own test suite
(`Tests/ApexTests/PortableProducerExample.swift`) is the one that has actually
been executed. The two native sketches in `Examples/instrumentation/` have
**never been compiled**: there is no Xcode, no iOS SDK and no Gradle on the
development host. Treat them as sketches and say so.

A trace needs a monotonic clock declaration. A wall clock that jumped
backwards makes a duration meaningless, and the validator says so rather than
reporting a negative number.

## Accessibility

What APEX can judge is arithmetic over declarations: a contrast ratio from two
declared colours, a touch target from a declared size, a reduced-motion
declaration, a Dynamic Type claim.

What it cannot judge, and must not be said to have judged:

- Whether a screen reader actually announces anything. No assistive technology
  is reached.
- Whether a contrast ratio holds on a real display at a real brightness.
- Whether a Dynamic Type claim derived from a point value survives at the
  largest accessibility size.

There is no universal touch-target minimum shipped here: Apple, Material and
WCAG disagree, in units that do not convert. Use the published standard for the
platform you are shipping to, and name which one.

## Authorization — how privacy is actually judged

Three invariants, and they are the privacy mechanism, not the declared
`processingBoundary`, which is a declaration:

- a grant is required before use;
- use after revocation is forbidden;
- the grant's owner must match the resource's owner.

A satisfied clause establishes **the application's own account of its
authorization state, internally consistent**. It is never the operating
system's actual grant, which APEX does not read. And a trace reporting local
inference is not independent proof that nothing was transmitted.

## Media

APEX parses no native trace format and will not: a guessed binary parser
produces confident numbers that are wrong. What it reads is the events the
application chose to emit — a playback request, a readiness callback, a stall,
a seek — and what it derives are intervals between them.

For a media pipeline question, treat APEX as the thing that checks the
application's own account is internally consistent, and an on-device profiler
as the thing that measures the pipeline.

## References

- `Documentation/decisions/0016-interaction-evidence-module.md`
- `Documentation/experience/limitations.md` — read before writing a sentence
  about what a trace establishes
- `Fixtures/InteractionProject` — the demonstration whose audit genuinely fails
