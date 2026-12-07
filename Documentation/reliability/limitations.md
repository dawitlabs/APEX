# What reliability evidence establishes, and what it does not

APEX's reliability verification is arithmetic and predicate evaluation over
events a producer recorded. It runs no application, kills no process, reads no
crash log format and touches no device. This page is the list of sentences that
must not be written about it.

## The one absolute boundary

**A `persistence.committed` event is the producer saying it believes a write is
durable.** It is not a durability measurement. Whether bytes survive power loss
depends on the filesystem, its journal mode, whether `fsync` returned before
the write was acknowledged, and whether the device's write cache honoured a
barrier. APEX reads none of that.

So:

- Never write that APEX verified durability, crash safety or data integrity
  under power loss.
- Never write that a commit ratio of 1.0 means no data was lost. It means every
  write that reached a terminal event reached a commit, as recorded.
- Never compare a `persistence.recovery.latency` with a measurement taken on a
  device or in a host process. It is `trace_derived` / `interaction_trace`, and
  it is the distance between two events on a producer's clock.

### What the one executed test does establish

`Tests/ApexTests/DurableWriteRecoveryTests.swift` writes real files in a
temporary directory, interrupts a write part-way, and recovers. It establishes
that the write-temporary-then-rename pattern leaves a readable store after an
interruption and that truncate-and-write-in-place does not, **on the host
filesystem, in one process**.

It does not kill the process: the interruption is a return before the commit,
which is what a portable test can do honestly. No barrier is tested, no `fsync`
ordering is exercised, and nothing about a mobile filesystem is established.
The recorded trace declares that gap in its own `knownGaps`, and the trace
validator reports it as a defect rather than letting it sit in a field nobody
reads.

## APEX ships no reliability numbers

There is no default retry count, no backoff curve, no jitter factor, no
deadline, and no availability objective. The right figures depend on what an
operation costs, what the user is waiting for and what the dependency can take.
Every field of `RetryPolicy`, `DeadlinePolicy` and `PersistenceContract` is
`nil` or `false` until an owner states it, and this repository ships none for
anybody's project.

`FailureCategory.changesWithoutIntervention` is advisory and explains a finding;
it never decides one. The contract's declared `retryableFailures` is what the
verifier evaluates, because a `conflict` is retryable on a collaborative
document and not on a payment.

## Every invariant is opt-in, so absence of a finding is not a pass

Thirteen reliability invariants exist and none is evaluated unless a contract
asks for it. A verification records `evaluatedInvariants` precisely so that
"this was checked and held" and "this was never checked" stay different facts.

Three outcomes are not a violation and not a pass:

- **inconclusive** — the evidence cannot decide. A retry whose preceding
  failure carries no `failureCategory`; a deadline nothing declared; a backoff
  measured across two clock domains; a record partitioned by account where no
  commit names an owner.
- **not evaluated** — the contract declares nothing, so nothing was asked.
- **a structural defect** — the producer's trace contradicts itself, which is
  reported against the producer rather than the product.

## Deadlines and clocks

APEX supplies no deadline. `deadlineNanoseconds` is read from the producer's own
events, as an absolute instant on that event's clock. An operation with no
declared deadline anywhere is `inconclusive`, never compliant.

Two clock domains have no established ordering, so no interval is computed
across them. A backoff whose failure and retry are on different clocks is
reported as inconclusive rather than measured, and the same holds for a
deadline declared on one clock and a terminal event on another.

## Attempts are read, not counted

The number of attempts comes from the `attempt` field, never from counting
`operation.retried` events. A trace truncated by a byte budget holds fewer
repetitions than the producer emitted, so counting them would under-report
exactly when it matters. A `operation.retried` with no `attempt` is a
structural defect, and the budget invariant reports inconclusive rather than
assuming the budget was respected.

An operation retried inside a dependency's own client, with no event recorded,
contributes one attempt and the trace cannot know otherwise.

## Ratios have validated denominators

`operation.success.ratio` and `operation.cancellation.ratio` share one
denominator: operations with any terminal event. An operation still in flight
when the recording stopped is in neither term — counting it as a failure would
make a truncated trace look like an outage, and counting it as a success would
hide one. An empty denominator makes the metric `unavailable` with the reason
named. **A ratio over no observations is not 100% and not 0%.**

The cancellation ratio deliberately has no preferred direction. A user who
changed their mind is not a product failure, and a product that cannot be
interrupted is worse rather than better.

## Idempotency

An idempotency key establishes that the producer intended a side effect to
happen once. It does not establish that the receiving system honoured it: that
is the receiver's property and APEX reads nothing of the receiver.

Keys are compared and never printed. A product that derives one from a payment
reference or an account id has put that value in its trace, so
`ExperienceRedaction` hashes it for reports and strips it from a redacted
trace — and says in the trace's limitations that the duplicate-side-effect
invariant can no longer be evaluated against it.

## What is deliberately not here

- **No crash log parser.** Not for `.ips`, not for a tombstone, not for an ANR
  trace. A guessed binary parser produces confident numbers that are wrong.
- **No hang detector.** A main-thread stall is measured on a device by a
  profiler, and a number APEX invented for it would be quoted.
- **No telemetry, no hosted service, no collector.** Nothing is sent anywhere.
- **No fault injection against anything but a fixture.** The failure
  engineering here is a vocabulary for recording what a product's own test
  harness did, in its own isolated directory.
- **No availability objective.** An error budget is a product decision about
  one product's users.
