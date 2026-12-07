# Engineering playbooks

Three documents, one per kind of application, for an engineer or a coding agent
about to build one. Each says what to decide, what breaks, what to declare to
APEX, which command judges it, and what needs a device and is therefore not
judged at all.

| Playbook | Read it for | Do not read it for |
| --- | --- | --- |
| [social-feed.md](social-feed.md) | A paginated list of other people's content, with composition, reactions and notifications | A static list, or one the device owns |
| [short-form-video.md](short-form-video.md) | A vertical sequence of autoplaying videos | A single embedded player with a play button |
| [fitness-health.md](fitness-health.md) | A live recording session, a health store, a wearable | A step count read once |

## Not the same thing as the design playbooks

[Documentation/design/playbooks/](../design/playbooks/) holds six **design**
playbooks, three of which cover the same product shapes as these. They are the
`.apex/design.json` declarations for a shape — component contracts, flow
contracts, colour pairs, typography — and they are advisory.

These three are the engineering whole: architecture, native implementation,
failure scenarios, performance, privacy, and which command judges what. Section
7 of each one **points at** its design counterpart rather than restating it, so
there is one list of declarations per shape and it lives on the design side.

If you are declaring a design system, read the design playbook. If you are
building the client, read this one and follow the link.

## What these are not

**Not a runtime.** There is no playbook engine, no `apex playbook` command and
no new module. Every verification a playbook names is an existing command over
an existing document format, and the reference application
(`Fixtures/ReferenceApplication`) is a project that declares them all.

**Not generic advice.** Anything that would be equally true of a settings screen
is deliberately absent. Each playbook names the decisions specific to its shape:
cursor contracts and cache ownership for a feed, player generations and decoder
budgets for video, monotonic timing and idempotent imports for a session.

**Not a source of numbers.** APEX ships no thresholds, and neither do these.
They name *which* quantities to put a figure on; the figure is the product
owner's, derived on its own hardware, and
[measurements.md](../performance/measurements.md) is how this repository derived
its own.

## The shape every one of them has

1. When to read it, and when not to
2. Product and user requirements
3. Architecture options, with what each one costs
4. Native implementation, Apple and Android
5. Failure scenarios
6. Performance considerations
7. Security and privacy boundaries
8. Design-system requirements
9. The APEX tools it uses
10. Verification methodology, as declarable contracts
11. What needs a device, and is therefore not verified
12. Release readiness
13. Limitations

Sections 11 and 13 are not a disclaimer at the end. They are the reason the
other eleven can be trusted: a playbook that did not say what it cannot
establish would be read as saying the opposite.

## Loading one

Load the one that matches, not all three. Each stands alone, is under 250 lines,
and names the ADRs and limitation documents to read before writing a sentence
about what a verdict establishes. `Skills/apex-native/SKILL.md` points here;
`Skills/apex-master/SKILL.md` is the index for the rest of APEX.
