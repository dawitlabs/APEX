# Contracts and invariants

`.apex/experience.json` is where a project says what must hold. Nothing is
assumed: a project that declares no contract gets no verdicts, and a contract
that declares no invariant is reported as unable to fail rather than as clean.

## The suite

```json
{
  "schemaVersion": 1,
  "traces": ["traces/checkout.json"],
  "limits": { "maximumFileBytes": 16777216 },
  "contracts": [
    {
      "id": "checkout",
      "description": "The payment sheet owns one charge at a time.",
      "scenarios": ["checkout.*"],
      "requireInteractionTerminalEvent": true,
      "operations": [
        { "operations": "charge-*", "ownership": "latest_intent", "requireTerminalEvent": true },
        { "operations": "banner-*", "ownership": "concurrent" }
      ],
      "resources": [
        { "resources": "payment-sheet", "exclusive": true,
          "requireReleaseWithinScenario": true, "ownerScope": "session" }
      ],
      "haptics": { "forbidAfterCancellation": true, "forbidAgainstUserPreference": true },
      "motion": { "requireTerminalEvent": true },
      "images": { "maximumDecodedPixels": 2073600, "forbidDecodeAboveRequestedSize": true },
      "playback": { "exclusivePlayback": true, "forbidStaleReadiness": true },
      "requiredDeclaredProvenance": "recorded",
      "requiredMetrics": ["interaction.commit.latency"]
    }
  ],
  "accessibility": { }
}
```

`scenarios` is a list of patterns. A pattern is an exact id, or a prefix ending
in a single `*`. The same grammar applies to `operations` and `resources`.

A scenario's own `contractID` wins if it names one. If it names a contract the
suite does not hold, no contract claims it — APEX does not quietly fall back to
a pattern match, because a trace naming the wrong contract is a mistake worth
seeing.

## The four outcomes that are not a pass

| Outcome | What it means |
| --- | --- |
| `violations` | At least one declared invariant was broken |
| `inconclusive` | An invariant could not be decided — a missing event, an absent owner, two clock domains |
| `not_applicable` | No contract claims this scenario, so its events established nothing |
| `no_invariant_declared` | A contract claims it and declares nothing it could fail |
| `evidence_defective` | The trace contradicts itself, so its events cannot establish behaviour |

All five exit non-zero. `verified` is the only passing outcome, and it means
every declared invariant the events could decide held.

## The twenty-seven invariants

Each needs a declaration, and `apex experience contracts --invariants` prints
what each one needs alongside its limitations.

Twenty-four are tabulated below. The remaining three are the authorization
clauses — `authorization.use-without-grant`,
`authorization.use-after-revocation` and `authorization.grant-owner-mismatch` —
which are declared in `.apex/experience.json` like the rest but documented
beside the capabilities they judge, in
[../ecosystem/README.md](../ecosystem/README.md) and the ecosystem playbooks,
because what they establish is the application's own account of its
authorization state and never the operating system's grant. They are the
clauses that actually judge privacy, so they are listed here rather than left
to be found.

Twenty-seven is the interaction, media and accessibility set. Reliability adds
thirteen and networking twenty-six, documented in
[../reliability/limitations.md](../reliability/limitations.md) and
[../network/limitations.md](../network/limitations.md): sixty-six in all.

### Lifecycle

| Invariant | Severity | Needs |
| --- | --- | --- |
| `lifecycle.interaction-terminal-missing` | high | `requireInteractionTerminalEvent` |
| `lifecycle.duplicate-commit` | high | `requireInteractionTerminalEvent` |
| `lifecycle.commit-after-cancellation` | critical | `requireInteractionTerminalEvent` |
| `lifecycle.operation-terminal-missing` | medium | an operation contract with `requireTerminalEvent` |
| `lifecycle.terminal-reentry` | high | an operation contract |
| `lifecycle.duplicate-completion` | high | an operation contract without `allowDuplicateCompletion` |
| `lifecycle.completion-after-cancellation` | critical | an operation contract without `allowCompletionAfterCancellation` |

`completion-after-cancellation` fires on either cancellation: the operation's
own, or the cancellation of the interaction that owns it. A tap abandoned while
its request is still in flight is the commoner of the two.

### Ownership

| Invariant | Severity | Needs |
| --- | --- | --- |
| `ownership.stale-generation` | high | `ownership: "latest_intent"` and `generation` on the events |
| `ownership.exclusive-overlap` | high | `exclusive: true` |
| `ownership.release-missing` | medium | `requireReleaseWithinScenario` |
| `ownership.owner-change-without-transfer` | critical | `ownerScope` |

**Latest-intent is opt-in because not every operation wants it.** A search box
that discards all but the newest query does; a pipeline that delivers every
result does not. `ownership: "concurrent"` declares the second, and the stale
invariant is then never evaluated at all rather than evaluated and passed.

**Exclusivity is opt-in because sharing is usually legitimate.** Two decoders,
two audio players and a shared read-only cache are all normal. A resource is
exclusive only where the owner says so.

A `resource.transferred` event satisfies the release requirement: the resource
left the holder, which is what the requirement is about.

### Haptics, motion and images

| Invariant | Severity | Needs |
| --- | --- | --- |
| `haptic.duplicate-feedback` | medium | `forbidDuplicatePerInteraction` |
| `haptic.after-cancellation` | high | `forbidAfterCancellation` |
| `haptic.against-user-preference` | high | `forbidAgainstUserPreference`, and the preference on the event |
| `motion.reduced-motion-alternative-missing` | high | `requireReducedMotionAlternative`, and the preference recorded |
| `motion.animation-terminal-missing` | low | `motion.requireTerminalEvent` |
| `image.decoded-above-policy` | medium | `maximumDecodedPixels` |
| `image.cache-cost-above-policy` | low | `maximumAdmittedCacheCostBytes` |
| `image.decode-above-requested-size` | low | `forbidDecodeAboveRequestedSize` |

The reduced-motion invariant is only evaluated when something recorded whether
the preference was on — the scenario's `environment`, or an
`accessibility.preference` event. With neither, it is inconclusive. Assuming
the preference was off would turn a missing fact into a pass.

### Playback and evidence

| Invariant | Severity | Needs |
| --- | --- | --- |
| `playback.exclusive-overlap` | high | `exclusivePlayback` |
| `playback.stale-readiness` | critical | `forbidStaleReadiness` |
| `playback.resource-retained-while-hidden` | medium | `requireReleaseWhenHidden` |
| `evidence.provenance-insufficient` | high | `requiredDeclaredProvenance` |
| `evidence.required-metric-missing` | high | `requiredMetrics` |

`evidence.required-metric-missing` is the one that stops a quiet pass. A metric
the events could not yield is a violation naming which event was absent, never
a zero, and the scenario's export is `partially_measured` rather than
`measured` so a budget on that metric cannot be satisfied by nothing.

## Severities and the gate

An invariant's severity becomes the Sentinel finding's severity, and
`sentinel.failOn` decides what gates. `apex experience validate` exits 1 on any
outcome that is not `verified`, regardless of severity: the command is not a
policy gate, `apex audit` is.

## The two Sentinel rules

| Rule | What it reports |
| --- | --- |
| `experience.lifecycle-violation` | Every invariant the declared traces show broken |
| `experience.evidence-incomplete` | Evidence that cannot support a verdict: a missing trace, a defect, an unclaimed scenario, a contract with no invariant, provenance weaker than required |

Both require configuration, so neither fires on a project that declares
nothing. Both read their traces through the bounded, root-confined
`ProjectFileReader` every rule uses.

The second rule exists because the dangerous failure is not a violation — it is
a green audit that is green because the evidence never arrived.
