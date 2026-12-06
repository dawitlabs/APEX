# What was measured about APEX's own design engine

Produced by `scripts/generate-design-fixtures.sh` on the maintainer's machine,
in the pinned `swift:6.1` container, against a **release** build. Nothing here
is estimated or taken from another machine, and the most important thing on the
page is the floor: at the sizes most projects have, the figure is container and
process start rather than work.

## The machine and the conditions

| | |
| --- | --- |
| CPU | Intel Core i5-6300U @ 2.40 GHz, 4 logical CPUs, cgroup quota 3 |
| Memory | 15 860 MiB host, 6 144 MiB container limit |
| Toolchain | Swift 6.1.3, release build |
| Load average at the runs | 7.26 and 3.41 (one-minute, at each run's start) |

The load average is a real confound and it is why two runs are reported rather
than one. This is a two-core-equivalent laptop that was doing other work.

## The floor

```
apex --version, through the same runner: 594 ms, 612 ms, 667 ms
```

Roughly **600 ms** of container start, process start and dynamic linking before
any design work happens. Every figure below includes it, because that is what a
caller actually waits for.

## The three synthetic graphs

Generated, not anybody's product: a primitive layer of literals, one to three
semantic layers that alias the layer below, and components whose every state
slot aliases the top layer. A flat graph of literals would measure parsing
rather than resolution, which is the part that could go quadratic.

| Size | Tokens resolved | Token files | Input bytes | Components | Colour pairs | Flows |
| --- | --- | --- | --- | --- | --- | --- |
| small | 68 | 2 | 8 759 | 2 | 2 | 1 |
| representative | 750 | 3 | 88 094 | 24 | 24 | 4 |
| large | 7 426 | 4 | 746 449 | 160 | 160 | 24 |

`representative` is sized from what a real design system looks like: a few
hundred tokens across a primitive and a semantic layer, a couple of dozen
components. `large` is deliberately past anything plausible — 160 components
with five required states each, all aliasing a three-layer graph.

## The figures

Fastest of three per cell, two separate runs, at the two load averages above.

| Size | `tokens resolve` | `design audit` | `design export --target swift` | Export bytes |
| --- | --- | --- | --- | --- |
| small | 603 ms / 1 165 ms | 568 ms / 1 107 ms | 582 ms / 742 ms | 12 466 |
| representative | 729 ms / 618 ms | 665 ms / 578 ms | 673 ms / 580 ms | 112 215 |
| large | 1 967 ms / 2 487 ms | 1 449 ms / 1 793 ms | 1 553 ms / 1 558 ms | 1 179 344 |

## What this says, and what it does not

**It says:** at the small and representative sizes, the whole command is
indistinguishable from the ~600 ms floor. The spread between the two runs at
those sizes (603 ms against 1 165 ms for the same work) is larger than the work
itself, so no figure there should be quoted as the cost of resolution. Only the
large case rises clearly above the floor: roughly 1.4–1.9 s of real work for
7 426 tokens, 160 components and 746 KiB of input, which is about 1.3–2.3 s
over the floor.

**It does not say** that resolution is linear. Two points above the noise are
not a curve, and the generated graphs have a shape — uniform alias chains of
one to three hops — that a real system does not. A system with a 20-hop chain
on every token would exercise the chain limit rather than this path.

**It does not say** anything about memory. No memory figure was taken, and
`maximumTokens` (100 000 by default) is the bound that exists for it rather
than a measured headroom.

**It does not say** anything about a device, an app, a frame or a rendering
cost. Nothing here is a device measurement
([ADR 0015](../decisions/0015-host-process-measurement-boundary.md)).

## Reproducing it

```sh
./scripts/swift-docker.sh swift build -c release
./scripts/generate-design-fixtures.sh
rm -rf .apex/design-scale
```

The script writes the three graphs into `.apex/design-scale`, which git
ignores, and prints the table. Expect different numbers on a different
machine, and expect the small and representative rows to stay inside their own
noise.
