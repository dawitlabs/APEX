# Working an incident with APEX

A playbook, in the same sense as the three in `Documentation/playbooks/`: a
document over existing commands. There is no `apex incident`, no incident
runtime and no new module, and adding one is an ADR.

APEX is not a monitoring system. It sends nothing anywhere, collects nothing
and watches nothing. What it can do during an incident is answer, from
evidence, questions people otherwise answer from memory — and refuse to answer
the ones the evidence cannot settle.

## Before an incident: declare what you will want to ask

The invariants are opt-in. A trace recorded during an outage is judged against
the contract that was in the repository before it, so the work that makes an
incident tractable happens now.

```json
{
  "id": "sync",
  "description": "A queued upload is retried with backoff, applied once, and its record is written durably",
  "scenarios": ["sync.*"],
  "requiredProvenance": "recorded",
  "operations": [
    {
      "operations": "sync.upload.*",
      "requireTerminalEvent": true,
      "retry": {
        "maximumAttempts": 3,
        "retryableFailures": ["unavailable", "timeout"],
        "requireNonDecreasingBackoff": true,
        "minimumBackoffNanoseconds": 500000000,
        "requireIdempotencyKey": true,
        "forbidDuplicateSideEffects": true
      }
    }
  ],
  "records": [
    { "records": "order-*", "requireTerminalEvent": true, "requireRecoveryAfterInterruption": true }
  ]
}
```

The figures in there are a product's own. APEX ships none.

## 1. What does the evidence say happened?

```sh
apex reliability validate . --file incident/trace.json
```

Read three things in this order.

**`Evaluated: N`.** If it is 0, nothing was asked and nothing was established.
That is the commonest way an incident review goes wrong: a clean report over a
contract that declares nothing.

**The violations.** Each names its subject, the events it rests on and what it
does not establish.

**The inconclusive entries.** These are the ones worth acting on first, because
they say the instrumentation cannot answer a question somebody is about to
answer from memory — a failure with no category, a deadline nothing declared, a
retry paired across two clock domains.

## 2. Was the side effect applied twice?

`reliability.duplicate-side-effect` is the only question here with a crisp
answer, and only when attempts carry an idempotency key. Without one, two
completions are two completions and nothing establishes whether the effect
happened once.

If the contract declares `requireIdempotencyKey` and the trace reports
`reliability.idempotency-key-missing`, the answer is: **nobody can tell from
this evidence.** That is the finding.

The key establishes that the producer intended the effect to happen once. It
does not establish that the receiver honoured it — that is the receiver's
property, and APEX reads nothing of the receiver.

## 3. Did the retry loop make it worse?

`reliability.backoff-below-minimum` and `reliability.backoff-decreasing` are
how a thundering herd becomes visible in evidence rather than in a theory. A
client that retried a timeout immediately, on every device, is a client that
amplified one slow dependency.

`reliability.retry-exhausted-silently` is the other shape: work that stopped
and told nobody. Read the producer's `knownGaps` beside it — an operation
legitimately in flight when the recording stopped produces the same finding.

## 4. Was anything lost?

`persistence.commit.ratio` and `persistence.interruption-unrecovered` answer
the recorded version of the question. **They do not answer the real one.** A
commit event is the application believing a write is durable; whether the bytes
survived depends on the filesystem, the journal mode, `fsync` ordering and the
device's write cache, none of which APEX reads.

So the honest report is: *N writes began, M committed, K were interrupted and J
of those were never recovered, as the application recorded it.* Not: *no data
was lost.*

## 5. Is the fix verifiable here?

Two of the three usual fixes are:

```sh
apex verify . --checks swift.concurrency   # a data-race the compiler can see
apex audit .                               # a rule that catches the pattern
```

The third — "it does not happen any more" — is not a question APEX answers. It
needs the fix in production and time.

## What not to write in the review

- "No data was lost." See above.
- "Durability verified." APEX verified no durability.
- "The retry is now safe." A contract that declares a retry policy establishes
  that the recorded attempts were consistent with it. It does not read the
  retry code.
- "Success rate 100%." Check whether the ratio was `unavailable`. An empty
  denominator is not a rate.
- A rate across users. A trace is one session, from one producer, and APEX
  aggregates nothing across traces.
- Any figure APEX reported as `unavailable`, `inconclusive` or `not_evaluated`,
  restated as a number.

## Fault injection

The failure engineering here is a **vocabulary for recording what a product's
own test harness did**, in its own isolated directory. APEX injects nothing.

Never inject a fault into a production service, an owner's project or a real
database, and never against a real account, a real payment or real health data.
`Tests/ApexTests/DurableWriteRecoveryTests.swift` is the shape that is allowed:
a temporary directory, files the test wrote itself, an interruption the test
caused, and a trace of what happened.
