---
name: apex-network
description: Judge networking and distributed-systems behaviour in a mobile application with APEX, from an interaction trace the application recorded about its own requests. Use when asked about HTTP semantics, timeouts and deadlines, cancellation, retry safety, backoff, retry storms, circuit breakers, idempotency, duplicate delivery, cache freshness, ETags and conditional requests, request coalescing, cross-user cache contamination, WebSocket or SSE lifecycle, heartbeats, reconnection and resumption, offline queues and bounded outboxes, TLS and cleartext, redirect safety, credential leakage across origins, bandwidth estimation, or distributed tracing and correlation. Also use when somebody claims a retry is safe, a cache is partitioned, a stream resumes, a queue is bounded or an offline sync cannot lose data, and the claim needs checking.
---

# APEX network

Networking evidence lives in `ApexExperience`, not in a module of its own:
a request is something an interaction did, and the trace format, the byte
budget, the structural validation, the redaction and the clock discipline
already exist there. There is no `ApexNetwork` target and adding one is an
ADR.

## Five things to get right

**APEX opens no socket.** It resolves no name, sends no request, performs
no handshake and reads no packet. Every verdict is arithmetic over events
an application recorded about traffic it believes it produced. Nothing
here establishes what a server received, stored or returned, what a
middlebox did, or what was on the wire. A trace saying `transportSecurity:
tls` is the application's claim about its own client, not an observed
handshake.

**No event carries a URL.** There is no URL field anywhere in
`NetworkAttributes`, and there will not be one, because a query string
carries credentials, session tokens and identifiers. What a trace records
is a path-shaped `endpoint`, a `scheme`, and a `cacheKeyDigest` the
producer hashed. A cache-isolation violation therefore names a digest and
two owner tokens, never two accounts.

**Nothing defaults.** APEX ships no timeout, no retry ceiling, no backoff
curve, no jitter factor, no heartbeat interval, no redirect limit, no queue
bound and no freshness lifetime, for anybody's project including its own.
Every clause of `NetworkPolicy` is nil or false until the owner declares
it, and an invariant nothing declares is never evaluated. `Evaluated: 0`
means nothing was asked, not that nothing was wrong.

**Where the events cannot decide, the answer is inconclusive.** A request
that records neither a scheme nor a transport is not a secure request; a
redirect that does not say whether it was cross-origin establishes nothing
about credential forwarding; a queue whose enqueues declare no capacity is
not unbounded. Each of those reports inconclusive with the missing field
named. Silence is never a pass.

**A simulation is not evidence about an application.** `apex network
simulate` generates events from a virtual clock and a seed and judges them
against APEX's own contract. It establishes that an invariant fires on
those events and nothing whatever about any application, server or
network. Its traces declare `synthetic`, and a contract that requires
`recorded` refuses them.

## The commands

```sh
apex network inspect <path>                    # what a contract can declare
apex network validate <path> --file trace.json # network invariants only
apex network simulate --fault retry-storm --seed 7
```

`validate` runs the same `LifecycleVerifier` as `apex experience validate`
and reports only the network invariants and metrics, in the shape of `apex
reliability`. It is a filtered view, not a second engine: the invariants
outside the view were evaluated and are not in its document, which that
document says.

`simulate`'s exit code is **inverted**. The named fault's own violation is
the expected result, so a simulation whose scenario has stopped
reproducing its defect exits 1. Eleven faults exist, one of them `clean`,
which is the negative control: it must violate nothing.

## What the invariants are grouped into

Twenty-six invariants, all opt-in, under seven policies:

- `http` — an unsafe method retried with no idempotency key, a retry after
  a status the contract does not retry, a missing correlation identifier, a
  method outside the allowed list.
- `timeouts` — a total budget exceeded, a cancellation the client ignored,
  a response delivered after a cancellation.
- `amplification` — requests above the per-operation ceiling, a circuit
  that never opened under consecutive failures, a request sent while the
  circuit was open.
- `cache` — an entry served past its own freshness lifetime, a stale serve
  never revalidated, one key read under two owners, two in-flight requests
  for one key where coalescing was required.
- `streams` — an overdue heartbeat, reconnection backoff that shrinks, a
  reconnection with no resumption, an offset that goes backwards, a stream
  that never says how it ended.
- `queue` — a queue at capacity with nothing recorded leaving it, a drop
  with no reason, a drop at all where the contract forbids one.
- `security` — a cleartext request, a credential carried across an origin,
  a redirect that downgrades the scheme, a chain deeper than the policy.

## The sentences to refuse to write

- "APEX verified the connection was encrypted." It read a field the
  application wrote.
- "The retry is safe." A keyed retry satisfies the invariant the contract
  declared. Whether the server treats the key as idempotent is the
  server's behaviour, which APEX never saw.
- "No requests leaked credentials." Only the redirects that recorded
  `redirectCrossOrigin` and `credentialForwarded` were decidable; the rest
  are inconclusive and named as such.
- "The cache is correctly partitioned." One trace's keys were read under
  one owner each. A key the trace never touched establishes nothing.
- "Offline sync cannot lose data." A bounded queue that accounted for
  every drop is what held. APEX reads no filesystem journal and runs on no
  device.
- "The p95 latency is 410 ms." It is the p95 of the intervals between a
  `request.sent` and the `response.received` for its own attempt, as the
  application recorded them, nearest-rank. It is not a server-side
  latency, a throughput measurement or a service level, and it cannot be
  compared with a host-process measurement.
- "Retry amplification is 1.0." Check the denominator: an operation that
  recorded no request is in neither term, and an empty denominator is
  `unavailable` with its reason, never a ratio.

## The static half already ships

Four Sentinel rules read the configuration rather than the traffic, and
they are not duplicated here: `apple.ats-arbitrary-loads`,
`android.cleartext-traffic`, `android.network-security-cleartext` and
`supply.credential-in-url`. Those read what the build declares; these
invariants read the requests that went out. A project wants both, and
neither establishes the other.

## Where the limits are written down

[Documentation/network/limitations.md](../../Documentation/network/limitations.md)
first, then
[ADR 0028](../../Documentation/decisions/0028-network-evidence-boundary.md)
for why there is no new module and what a simulation is for.
`Fixtures/NetworkProject` is the clean demonstration and
`Fixtures/BrokenNetworkProject` the one that fires twenty-five invariants.
