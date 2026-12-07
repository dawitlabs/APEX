# What APEX's network verdicts do and do not establish

APEX opens no socket. It resolves no hostname, performs no handshake,
sends no request and reads no packet. Every network verdict in this
repository is arithmetic over events an application recorded about traffic
it believes it produced, and the whole of this document follows from that
one fact.

Read this before writing a sentence about what a network reading
establishes.

## The evidence

A network event is an `InteractionEvent` in the `network` category, in an
interaction trace the application's own instrumentation wrote. APEX reads
the document from a path. That means:

- **The provenance is rewritten to `imported` on every import**, and the
  producer's own claim is carried beside it. A document that says
  `recorded` and was read from a file is `imported`.
- **An event is a claim, not an observation.** `connection.established`
  with `transportSecurity: tls` is the application's account of its own
  client. No handshake was observed, no certificate was checked, no cipher
  suite was read.
- **A missing event is not an absent behaviour.** A retry performed inside
  a networking library that emits nothing appears in no trace. Each
  scenario's `knownGaps` is the producer's chance to say so, and APEX
  reports those gaps rather than filling them in.
- **The byte budget can drop events.** Attempts are read from the
  `attempt` field, never counted from repetitions, for exactly this
  reason.

## There is no URL anywhere

`NetworkAttributes` has no URL field, no host field and no query field,
and adding one is an ADR. A URL carries credentials in its query string,
session tokens in its path and account identifiers in both, and a trace is
a file that gets committed, attached to a ticket and pasted into a chat.

What a producer records instead:

| Field | What it is |
|---|---|
| `endpoint` | A path-shaped label the producer chose, for example `/v2/activities`. Not parsed, not resolved. |
| `scheme` | `https`, `http`, `wss`, `ws`. Compared only against itself. |
| `cacheKeyDigest` | A digest the producer computed. APEX never recomputes it and establishes nothing about what was hashed. |
| `correlationID` | An identifier the producer emitted for its own tracing. |

A cache-isolation violation therefore reports a digest and the fact that
two distinct owner tokens read it. It does not name an account, and the
owners are compared in memory.

## Nothing defaults

There is no timeout, retry ceiling, backoff curve, jitter factor,
heartbeat interval, redirect limit, queue bound or freshness lifetime
shipped in APEX, for any project. Every clause of `NetworkPolicy` is `nil`
or `false` until the project declares it.

Two consequences:

1. **An invariant nothing declares is never evaluated.** `Evaluated: 0`
   means nothing was asked. It is not a pass, and the CLI says so in those
   words.
2. **APEX's own repository declares no network policy**, because it makes
   no requests. `Fixtures/NetworkProject` and
   `Fixtures/BrokenNetworkProject` are where the invariants are
   demonstrated.

This is the same decision as
[ADR 0015](../decisions/0015-host-process-measurement-boundary.md) and the
reason there is no universal design value: refresh rates, mobile radios,
carrier behaviour and server budgets differ so widely that a shipped
number would be a figure a reader acts on and APEX never measured.

## Inconclusive is a real outcome

Five outcomes exist and only one is a pass. Where the recorded events
cannot decide a declared invariant, the invariant reports inconclusive
with the missing field named. Examples, each of which is a verdict in its
own right:

- A `request.sent` that records neither `scheme` nor `transportSecurity`:
  the transport is **not established**. It is not a secure request and it
  is not a cleartext one.
- A `redirect.followed` that does not record `redirectCrossOrigin`:
  nothing is established about credential forwarding.
- A `queue.enqueued` with no `queueCapacity`: the queue is not known to be
  unbounded, and the bound is not known to hold.
- A `cache.hit` with no `ageNanoseconds` or no
  `freshnessLifetimeNanoseconds`: freshness is undecidable, not fresh.
- An operation whose first request and terminal event are on two clock
  domains: the interval between them is not a duration APEX can compare,
  so no budget verdict is possible.
- An operation still in flight: it has not exceeded its budget and it has
  not met it.

An attacker who makes a field absent must not thereby make a violation
read as clean, which is why none of these falls through to a pass.

## What the numbers are

All ten metrics are `trace_derived` and scoped to `interaction_trace`,
except the bandwidth estimate, which is `external_tool` /
`mobile_application` because the producer computed it and APEX only
carried it. None is comparable with a host-process measurement from
`apex benchmark`.

- **Latencies** are the interval between a `request.sent` and the
  `response.received` for its own attempt, summarised nearest-rank. Not a
  server-side latency, not a round-trip time, not a service level. A
  request the trace never shows answered contributes nothing, and the
  metric says so rather than reporting zero.
- **Amplification** is requests over the operations that recorded sending
  one. An operation that recorded no request is in neither term, and an
  empty denominator is `unavailable` with its reason rather than 1.
- **The cache hit ratio** counts a hit and a revalidation in the
  numerator, and a miss and a stale serve against it. A scenario with no
  cache lookups has an empty denominator.
- **Byte counts** sum only the responses that recorded one. A response
  with no byte count is not counted as zero, and the metric's detail says
  how many were silent.
- **The bandwidth estimate** is the producer's own figure in bits per
  second, recorded as a count because APEX has no rate unit and will not
  invent a conversion. Two producers' estimates are not comparable with
  each other.

## What a simulation is for

`apex network simulate` builds a trace from a `VirtualClock` and a seeded
sequence and judges it against APEX's own contract. Its purpose is to make
the invariants fail on demand: a rule that has never fired is not a rule.

It establishes that the named invariant fires on those generated events.
It establishes nothing about any application, server or network, its
traces declare `synthetic`, and a contract declaring
`requiredDeclaredProvenance: recorded` refuses them. The same fault and
seed produce the same bytes; a different seed produces different ones.

The exit code is inverted on purpose: the fault's own violation is the
expected result and its absence is the failure, so a simulator whose
scenarios have quietly stopped reproducing their defects cannot read as a
clean run.

## What is deliberately not here

- **No transport.** APEX is not an HTTP client, a WebSocket client, a
  proxy or a packet capture tool, and no third-party dependency was added.
- **No real-network test.** Nothing in the suite touches a public network.
  A test that reached one would be the thing that fails when a coffee shop
  has a captive portal.
- **No TLS inspection.** No certificate chain is parsed, no pinning
  configuration is read, no cipher suite is judged. A trace's claim about
  its transport is a claim.
- **No universal retry policy.** `FailureCategory.changesWithoutIntervention`
  stays advisory: a `conflict` is retryable on a document and must not be
  on a payment, so the contract decides.
- **No distributed-consistency proof.** Nothing here establishes
  linearizability, serializability, exactly-once delivery or a partition
  tolerance property. What it establishes is whether the events the
  application recorded broke a clause the application's owner wrote down.
- **No server-side anything.** No status-code semantics beyond the class
  boundaries in RFC 9110, no rate-limit arithmetic, no service level.

## The static half

Four Sentinel rules read the configuration rather than the traffic:
`apple.ats-arbitrary-loads`, `android.cleartext-traffic`,
`android.network-security-cleartext` and `supply.credential-in-url`. The
invariants in this document read the requests that went out. A project
wants both and neither establishes the other: a correct ATS configuration
says nothing about whether a cleartext request was made through a
framework that bypassed it, and a clean trace says nothing about what the
build permits.
