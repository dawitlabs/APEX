# 0028 — Networking is interaction evidence, not a module

- Status: Accepted
- Date: 2026-12-07

## Context

Round 11 added networking and distributed-systems verification: HTTP
semantics, deadlines and cancellation, retry amplification and circuit
breakers, idempotency and duplicate delivery, cache freshness and
isolation, stream lifecycle and resumption, offline queues, transport
security and redirect safety, and a deterministic fault simulator.

The obvious shape was a sixteenth target. Three things argued against it.

The trace format already existed. A request is something an interaction
did: it happens inside a scenario, on a declared clock, with a sequence
number, under a byte budget, subject to the same structural validation and
the same redaction. `ApexExperience` already imports a document, rewrites
its provenance to `imported`, bounds it, validates it, groups it into a
`ScenarioIndex` and derives metrics from it. A new target would have had
to either duplicate all of that or depend on `ApexExperience` and add
nothing but a namespace.

The layer graph is enforced, not described. `.apex/config.json` declares
fifteen layers and 143 forbidden edges, derived from the manifest by
`scripts/generate-architecture-policy.sh`. A sixteenth target is a real
cost: new edges to get right, a regenerated policy, and one more module in
the diagram that every reader has to hold.

There was a precedent and it had worked. Round 10 put reliability into
`ApexExperience` for the same reasons and recorded that there is no
`ApexReliability` module and that adding one would be an ADR. Networking
is the same kind of evidence with the same producer and the same
limitations.

## Decision

**Networking extends `ApexExperience`.** There is no `ApexNetwork` target,
and adding one is an ADR.

What that means concretely:

- A `network` event category with twenty-four kinds, and a
  `NetworkAttributes` value nested under `EventAttributes` rather than
  twenty-seven more properties flattened onto every event.
- A `NetworkPolicy` on `ScenarioContract`, with seven sub-policies, every
  field `nil` or `false` until the project declares it.
- Twenty-six invariants in the existing `InvariantCatalogue` and ten
  metrics in the existing `ExperienceMetricCatalogue`, with
  `InvariantCatalogue.network` as a view over `all` rather than a second
  registry.
- `LifecycleVerifier.evaluateNetwork`, called from the one place every
  other evaluator is called from, over the `ScenarioIndex` built once.
- No new Sentinel rule. `experience.lifecycle-violation` already reports
  every violation the verifier produces, so a network violation reaches
  `apex audit` through the rule that already exists; its version went to
  2 and its description now names the network invariants.
- `apex network` as a filtered CLI view in the shape of `apex
  reliability`, not a second engine.

The layer graph is unchanged: fifteen layers, 143 forbidden edges, and
`scripts/generate-architecture-policy.sh --check` passes without
regeneration.

**APEX does not become a client.** No socket is opened, no name resolved,
no handshake performed, no packet read, and no third-party dependency
added. The boundary and everything that follows from it are in
[Documentation/network/limitations.md](../network/limitations.md).

**No event carries a URL.** `NetworkAttributes` has no URL, host or query
field. A query string carries credentials and a trace is a file that gets
committed and pasted into tickets. Producers record a path-shaped
`endpoint`, a `scheme` and a `cacheKeyDigest` they computed. Adding a URL
field is an ADR.

**Faults are simulated deterministically, and a simulation is labelled as
one.** `apex network simulate` builds a trace from a `VirtualClock` and a
seeded LCG. Eleven faults exist, one of them `clean`. The traces declare
`synthetic`, so a contract requiring `recorded` refuses them, and the
command's exit code is inverted: the named fault's violation is the
expected result and its absence is the failure.

## Consequences

A network verdict carries every limitation an interaction verdict carries,
which is the point: the provenance is `imported`, an event is the
application's claim, an absent field is inconclusive rather than clean,
and a derived number is `trace_derived` and not comparable with a
host-process measurement.

`ApexExperience` is now the largest module in the graph and reads four
kinds of evidence APEX did not produce. If a fifth arrives that does not
fit a scenario on a clock, that is the ADR that splits it, and the split
should follow the evidence shape rather than the subject matter.

Three things were specifically not built, and each would be a new ADR:

- **A real-transport integration test.** The brief allowed controlled
  local integration tests. None was added: a loopback server proves the
  test harness can talk to itself, every invariant here is a judgement
  over recorded events, and the simulator already makes each one fail on
  demand without a port, a timeout or a flake.
- **A TLS, certificate or pinning check.** That needs a handshake APEX
  does not perform. The configuration half already ships as four Sentinel
  rules.
- **A distributed-consistency property.** Nothing here establishes
  linearizability, exactly-once delivery or partition tolerance, and a
  rule that claimed to would be the worst possible change.
