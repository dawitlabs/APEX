# Round 11 — networking and distributed systems

What this round added, what it found by using it, and what a reader must not
conclude from any of it.

The one-line summary: APEX can now judge whether an application's own record
of its network behaviour broke a contract the application's owner wrote down.
It still opens no socket.

## Why there is no new module

The obvious shape was a sixteenth target. A request is something an
interaction did — it happens inside a scenario, on a declared clock, with a
sequence number, under a byte budget, subject to the same structural
validation and the same redaction — so `ApexNetwork` would have had to either
duplicate `ApexExperience` or depend on it and add nothing but a namespace.
Round 10 had already taken this decision for reliability and it had held.

The full reasoning, and what would have to change for a split to be right, is
in [ADR 0028](../decisions/0028-network-evidence-boundary.md). Fifteen
targets, fifteen layers and 143 forbidden edges are unchanged, and
`scripts/generate-architecture-policy.sh --check` passes without
regeneration.

## What was built

| Piece | Count | Where |
|---|---|---|
| Event kinds | 24 | `EventCategory.network` |
| Attribute fields | 27 | `NetworkAttributes`, nested under `EventAttributes` |
| Contract policies | 7 | `NetworkPolicy` on `ScenarioContract` |
| Invariants | 26 | `InvariantCatalogue`, `.network` as a view over `.all` |
| Metrics | 10 | `ExperienceMetricCatalogue` |
| Simulated faults | 11 | `NetworkFault`, one of them `clean` |
| CLI subcommands | 3 | `apex network inspect / validate / simulate` |
| Skills | 1 | `Skills/apex-network/`, the eleventh |
| Fixtures | 2 | `NetworkProject`, `BrokenNetworkProject` |
| Mutation controls | 10 | `scripts/mutation-tests.sh`, 84 in total |
| New Sentinel rules | 0 | `experience.lifecycle-violation` v2 reports these too |
| New targets | 0 | — |
| New dependencies | 0 | — |

## Four defects found by running it

All four were in code that had unit tests and had never been driven through
the CLI against a realistic project. That is the fourth bullet of "Before you
say it works", and it earned its place again.

**A total timeout budget ran to the operation's first terminal event.** An
operation that failed, retried and then completed finished at the completion,
but the budget was measured to the failure that caused the retry — so no
retried operation could ever exceed a total budget. The clean fixture passed
and the broken fixture, which blows a five-second budget in nine, also passed.
It runs to the last terminal event.

**A stream resumption satisfied every reconnection before it.** The check
asked whether any `stream.resumed` appeared later in the scenario, so one
resumption late in a session answered for every earlier drop that had
restarted delivery. It is now bounded by the next drop or reconnection, and
the violation names the reconnection that went unanswered.

**`requireTerminalEvent` accepted any `stream.interrupted`.** An interruption
followed by a reconnection is not an ending: a stream that dropped,
reconnected and whose trace simply stops had said nothing about how it
finished, and reported clean. The last recorded event must be terminal.

**The heartbeat window closed at the first terminal event.** A stream that
dropped two seconds in and then went silent for eighty seconds was never
measured, because the window stopped at that first interruption. Every gap
measured is already between two recorded events, so the truncation could only
hide evidence; it is gone.

Two narrower ones, both false positives found the same way. A request sent to
*follow* a redirect was judged as a retry of the 3xx that caused it, so every
redirect-following client violated
`http.retry-after-non-retryable-status`. And a stream resuming *at* the last
offset delivered was reported as a regression, which made every correct
resumption a violation; only a resume *behind* the high-water mark redelivers
anything.

Each of the four is now a mutation control, so reintroducing it turns the
suite red.

## What a reader must not conclude

Read [Documentation/network/limitations.md](../network/limitations.md) in
full. The short version:

- **APEX opened no socket.** No name was resolved, no handshake performed, no
  packet read. A `transportSecurity: tls` field is the application's claim
  about its own client.
- **A pass is a pass against what the project declared.** Nothing defaults:
  no timeout, retry ceiling, backoff curve, heartbeat interval, redirect
  limit, queue bound or freshness lifetime is shipped for anybody. An
  invariant nothing declares is never evaluated, and `Evaluated: 0` means
  nothing was asked.
- **Silence is not a pass.** A request recording neither a scheme nor a
  transport is inconclusive, not secure. So is a redirect that does not say
  whether it was cross-origin, a queue whose enqueues declare no capacity, and
  a cache read with no age or lifetime.
- **A simulation establishes nothing about an application.** `apex network
  simulate` judges events APEX generated against APEX's own contract. Its
  traces declare `synthetic`, and a contract requiring `recorded` refuses
  them.
- **No number here is a server-side measurement.** The latencies are
  intervals between two events the application recorded, nearest-rank. They
  are not round-trip times, not service levels, and not comparable with a
  host-process measurement from `apex benchmark`.
- **Nothing establishes a distributed guarantee.** Not linearizability, not
  exactly-once delivery, not partition tolerance. What is established is
  whether the recorded events broke a clause somebody wrote down.
- **The retry is safe only in the sense the contract meant.** A keyed retry
  satisfies the invariant. Whether the server treats that key as idempotent is
  the server's behaviour, which APEX never saw.

## The numbers

- `swift build`: exit 0.
- `swift test`: exit 0. **1258 registered, 4 skipped, 1254 executed, 0
  failures.** The four skipped are the Kotlin toolchain tests, excluded by
  `.enabled(if: kotlinToolchainAvailable)` because there is no `kotlinc` on
  this host.
- `scripts/generate-architecture-policy.sh --check`: exit 0, 15 layers, 143
  forbidden edges.
- `scripts/mutation-tests.sh`: 21 controls executed (10 new networking, 11
  existing over the files this round touched), **21 of 21 caught**. The full
  84-control sweep is reserved for release certification. One control was
  refused on its first run with `STALE ANCHOR: the mutation did not apply, so
  nothing was tested` — which is the harness doing its job, and the reason its
  output is read rather than its exit code alone.
- `apex audit Fixtures/NetworkProject`: exit 0,
  `experience.lifecycle-violation` **passed**, 0 findings.
- `apex audit Fixtures/BrokenNetworkProject`: exit 1,
  `experience.lifecycle-violation` **findings**, 31 findings.
- `apex network simulate`: 11 of 11 faults behave — 10 fire their target
  invariant, and `clean` violates nothing.
- APEX's own repository declares no network policy, so both Experience rules
  stay `not_applicable` on it. Its self-audit is unchanged at 89 evaluations
  over 30 rules: 34 passed, 37 not applicable, 18 skipped, 0 findings.
