# Interaction, media and accessibility

APEX records no interaction events. It reads a versioned trace that your own
instrumentation produced and evaluates it against contracts you declare, and
everything on these pages follows from that one fact.

| Page | What it covers |
| --- | --- |
| [interaction-evidence.md](interaction-evidence.md) | The trace format: event identity, clocks, provenance, limits, and what an import does to a document |
| [lifecycle-contracts.md](lifecycle-contracts.md) | `.apex/experience.json`, and the twenty-seven interaction invariants |
| [instrumentation.md](instrumentation.md) | Producing a trace, and what the overhead of doing so was measured to be |
| [measurement.md](measurement.md) | The eighteen interaction and media metrics, and how they reach a budget without a second engine. The reliability and networking metrics are in their own limitations documents |
| [haptics.md](haptics.md) | Feedback contracts, and why there is no strength score |
| [motion.md](motion.md) | Animation contracts, reduced motion, and why there are no spring constants |
| [gestures.md](gestures.md) | Gesture ownership, cancellation and the latest-intent question |
| [rendering.md](rendering.md) | Frame evidence, variable refresh rates, and why no native trace is parsed |
| [images.md](images.md) | Decode and cache policies, and the difference between a cache limit and process memory |
| [media-playback.md](media-playback.md) | Playback lifecycle, and the exact definition of every buffering figure |
| [audio-and-camera.md](audio-and-camera.md) | Session ownership, why mixing is legitimate, and what APEX will not touch |
| [accessibility.md](accessibility.md) | Contrast arithmetic, touch targets per standard, and the workflows only a device can verify |
| [accounts.md](accounts.md) | Account-scoped resources, and keeping identifiers out of portable reports |
| [limitations.md](limitations.md) | Everything on one page, for a reader deciding whether to trust a report |

## The shortest useful path

```sh
# What can be declared, and what each invariant needs
apex experience contracts --invariants

# Write .apex/experience.json, then
apex experience validate . --file traces/checkout.json

# Derive the metrics as an ordinary performance run
apex experience measure . --file traces/checkout.json
apex benchmark gate . --benchmark checkout.tap-to-commit
```

Without a trace of your own, `apex experience synthesize` writes a reproducible
one. It declares itself synthetic, so a contract requiring a recording refuses
it — which is the point.

## What a report never says

- That a haptic fired. An emitted event is a request the application recorded.
- That a frame was displayed. A readiness callback is a callback.
- That a sound was heard, or an image was seen.
- That the trace is complete. APEX cannot tell what the producer left out.
- That a device, an app, a frame or a battery was measured. Nothing here is a
  device measurement; see [ADR 0015](../decisions/0015-host-process-measurement-boundary.md).
