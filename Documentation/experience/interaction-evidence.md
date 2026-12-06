# The interaction trace

A JSON document your instrumentation writes and APEX reads. Schema version 1.
Additive under [ADR 0009](../decisions/0009-additive-schema-versioning.md): a
field added later is optional, and a version APEX does not know is refused
rather than partially read.

## Shape

```json
{
  "schemaVersion": 1,
  "apexVersion": "0.1.0",
  "traceID": "checkout-2026-12-06-001",
  "generatedAt": "2026-12-06T09:00:00Z",
  "producer": { "name": "example-ios-instrumentation", "version": "1.0.0" },
  "declaredProvenance": "recorded",
  "scenarios": [
    {
      "scenarioID": "checkout.tap-to-commit",
      "title": "Tap Pay through to a committed charge",
      "contractID": "checkout",
      "clocks": [{ "id": "monotonic", "kind": "monotonic" }],
      "environment": { "platform": "ios", "displayRefreshHz": 120, "reducedMotionEnabled": false },
      "events": [
        { "id": "e1", "kind": "interaction.started", "timestampNanoseconds": 0,
          "clockID": "monotonic", "sequence": 1, "interactionID": "tap-pay" }
      ],
      "knownGaps": [],
      "notes": []
    }
  ],
  "limitations": []
}
```

## Identity

Every event carries an `id` unique within the trace, a `kind` from a closed
set, a `timestampNanoseconds`, a `clockID` naming a clock the scenario
declared, and a `sequence` the producer assigned. Two events sharing an id is a
structural defect, not a tie to break.

Subjects are named by `interactionID`, `operationID` and `resourceID`. An
event whose kind is about one of those and omits it is a defect: an
`operation.started` with no `operationID` describes nothing.

`generation` is the producer's version counter for an operation. It is what
makes latest-intent ownership decidable: generation 1 completing after
generation 2 started is a stale completion, and without the counter APEX
reports inconclusive rather than guessing from timestamps.

## Clocks

A scenario declares its clocks. `kind` is `monotonic`, `wall_clock` or
`unspecified`.

- **Within one clock**, events order by timestamp, then by the producer's
  `sequence`, then by id. The same events sort the same way on every machine
  and every run.
- **Across two clocks, APEX does not order anything.** An interaction whose
  events span two clock domains yields no verdict and no interval: every
  invariant that needed the order reports inconclusive, naming the domain
  count. Two monotonic clocks have unrelated origins, and subtracting one from
  the other produces a number with no meaning.
- A `wall_clock` domain can step backwards, so no duration is taken from it.
  Intervals asked of one are `unsupported`, not zero.
- A monotonic clock that does step backwards between consecutive events is an
  `ordering_violation`. It is reported, never silently sorted away.

## Provenance

`declaredProvenance` is what the producer claims: `recorded`, `imported`,
`synthetic` or `inferred`, in descending strength. **Every import rewrites the
effective provenance to `imported`** and keeps the claim. APEX read a file; it
did not watch the application.

A contract can require a minimum declared provenance. A synthetic trace offered
where `recorded` is required is `evidence.provenance-insufficient` — a
violation, not a pass and not a skip.

## Limits

Read bounds live in the suite's `limits`, and a document breaching one is
refused before it is trusted:

| Limit | Default |
| --- | --- |
| `maximumFileBytes` | 16 MiB |
| `maximumScenarios` | 1 000 |
| `maximumEventsPerScenario` | 200 000 |
| `maximumTotalEvents` | 500 000 |
| `maximumIdentifierLength` | 256 |
| `maximumClocksPerScenario` | 16 |

The whole document is decoded before anything is verified, so the byte limit is
the one that bounds memory: about 1.2 KiB an event, measured in
[measurements.md](../performance/measurements.md).

An identifier over the length limit is a structural defect rather than a
refusal — it cannot exhaust anything, and the defect names which identifier it
was.

## Untrusted input

A trace is a document from outside. APEX:

- bounds its size and counts before parsing;
- refuses a schema version it does not know, and a `kind` it does not know;
- refuses a timestamp that is not a finite integer;
- records the document's byte count and an FNV-1a 64-bit digest of its bytes,
  which detects an accidental change and not a deliberate one;
- **never executes anything a trace contains.** A `note` holding
  `$(rm -rf /)` is a string that gets printed. There is no shell anywhere in
  this path, and `ApexExperience` cannot spawn a process even if there were.

## What the document reports, and what it does not

`knownGaps` is the producer saying it knows it missed something. APEX surfaces
each one and never treats it as a defect in the document — a producer honest
about its gaps is more useful than one that is not.

`limitations` is free text the producer wants carried into every report.

Neither is a substitute for the standing limitation APEX adds itself: this
trace establishes what it reports. APEX did not record these events, did not
run the application, and cannot tell whether the producer recorded everything
that happened or recorded it truthfully.
