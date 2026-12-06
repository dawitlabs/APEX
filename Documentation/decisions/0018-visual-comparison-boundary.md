# 0018 — Screenshot evidence without an image decoder

- Status: Accepted
- Date: 2026-12-06

## Context

Visual regression testing is the part of design engineering with the most
convincing-looking tooling and the least examined evidence. The usual shape is:
capture a screenshot, compare it pixel by pixel with a stored one, report a
difference percentage, fail the build over a threshold. Teams run it for years
and accumulate a folder of approved images nobody can account for.

Three problems are specific to APEX.

The first is that APEX has no image decoder. It ships no dependencies
([ADR 0002](0002-no-third-party-dependencies.md)) and the Swift standard library decodes no
image format. A per-pixel comparison would mean a hand-written PNG decoder: a
DEFLATE implementation, a filter reconstruction pass, interlacing, bit depths,
colour types and palettes. Defects in it would not surface as crashes; they
would surface as confident, wrong difference percentages, which is the worst
possible failure mode for a verification tool.

The second is that APEX captures nothing. It has no device, no simulator and no
display ([ADR 0015](0015-host-process-measurement-boundary.md)). Every
screenshot is produced by somebody else's instrumentation, so every record is
imported evidence with a producer's claim attached.

The third is the inference, which no amount of decoding fixes: **a pixel
difference is not a regression.** Two captures differ because the font stack
changed, because the clock moved, because the simulator rounded a shadow
differently, or because somebody deliberately improved the screen. The
difference is a fact; the verdict is a judgement. A tool that converts the
first into the second has invented a finding.

## Decision

**Compare capture metadata and, where both captures carry one, the SHA-256 of
the image bytes. Decode nothing. Report a requested pixel comparison as
unsupported.**

`VisualComparer` answers two questions in order:

1. **Are these two captures the same visual workload?** Twelve reasons they may
   not be are checked by name: different screen, component, state, platform,
   viewport, pixel density, appearance, text scale, locale, layout direction,
   masked regions, or one synthetic and one rendered. An incompatible pair is
   reported `incompatible` with its reasons and **fails** the command: the
   comparison asked for was not possible.
2. **Are the bytes the same?** With both digests present, the outcome is
   `identical` or `differs`. With either missing, it is
   `not_compared_no_digest`, which establishes nothing and says so. A
   difference does **not** fail the command, because deciding whether it is a
   regression is the reviewer's job.

`--pixel` is accepted and answered honestly: the outcome is
`pixel_comparison_unsupported`, the summary says this build decodes no image,
and nothing is approximated.

`PNGHeader` reads thirty-three bytes — the signature and the IHDR — and nothing
else. That is enough to establish the one thing worth establishing without a
decoder: whether a record's declared viewport and density agree with the
image's own pixel dimensions. It returns nil rather than throwing for bytes it
does not recognise, because a capture may legitimately be a format this build
does not read, and `maximumDimension` bounds what a header may claim so a
declared twenty-thousand-square capture cannot drive an allocation anywhere
downstream.

## Consequences

APEX can tell a team that their dark-mode capture of the home screen is
byte-identical to the baseline, that the large-text capture is not comparable
because the viewport changed, and that a third record carries no digest and
therefore establishes nothing. It can refuse a record whose masks fall outside
its own declared viewport, whose digest is not a SHA-256, or whose image path
leaves the project root.

It cannot tell them what changed inside an image, how much of it changed, or
whether the change matters. Four of the five comparison outcomes are not a
pass: of the five, only `identical` establishes that two captures are the same,
and `apex design compare` prints that a pixel-identical capture is not evidence
of good design next to every result.

## What would change this

A decoder available on the host — Foundation gaining one, or the host being an
Apple platform with ImageIO — would make a bounded per-pixel comparison
possible without a dependency. The outcome enum already carries
`pixel_comparison_unsupported` as a distinct case rather than folding it into
`differs`, so adding real pixel comparison is a new case's worth of work and
not a redesign. Until then the honest answer is the one shipped.

## Alternatives rejected

- **A hand-written PNG decoder.** Rejected above: its defects would read as
  confident percentages.
- **Shelling out to a system tool.** `ApexDesign` cannot spawn a process by
  construction ([ADR 0017](0017-design-module-architecture.md)), and a tool
  present on one host and absent on another makes the verdict depend on the
  machine.
- **Treating a byte difference as a failure.** It would fail on a moved clock
  and pass on a deleted button that happened to be masked.
- **Storing baseline images in the repository.** APEX stores records, not
  images: a digest and the metadata around it. Whoever captures the screenshots
  owns them, and no automatic upload exists anywhere in this build.
