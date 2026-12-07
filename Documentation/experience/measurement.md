# Derived measurements

Eighteen interaction and media metrics, every one computed by subtracting two
events in a trace APEX did not record, or dividing two such intervals.

They are eighteen of the thirty-five in `ExperienceMetricCatalogue`. The other
seventeen are documented where they are declared:
[reliability/limitations.md](../reliability/limitations.md) for the seven
reliability metrics and [network/limitations.md](../network/limitations.md) for
the ten networking ones, one of which APEX derives from nothing at all because
the producer supplied the figure.

## The catalogue

| Metric | Unit | From |
| --- | --- | --- |
| `interaction.response.latency` | seconds | `interaction.started` to the first `operation.started` |
| `interaction.commit.latency` | seconds | `interaction.started` to `interaction.committed` |
| `interaction.interruption.count` | count | `animation.interrupted` events |
| `operation.stale-completion.count` | count | completions at a superseded generation |
| `motion.transition.duration` | seconds | `animation.started` to `animation.completed` |
| `haptic.emission.latency` | seconds | `haptic.requested` to `haptic.emitted` |
| `image.readiness.latency` | seconds | `image.requested` to `image.display.ready` |
| `image.decode.duration` | seconds | `image.cache.miss` to `image.decoded` |
| `image.decoded.bytes` | bytes | `decodedBytesMeasured` |
| `image.decoded.bytes.estimated` | bytes | `decodedBytesEstimated` |
| `image.cache.admitted.cost` | bytes | `cacheCostBytes` |
| `media.readiness.latency` | seconds | `playback.requested` to `playback.ready` |
| `media.playback.latency` | seconds | `playback.requested` to `playback.started` |
| `media.buffering.initial.duration` | seconds | see [media-playback.md](media-playback.md) |
| `media.buffering.rebuffer.duration` | seconds | as above |
| `media.stall.count` | count | `playback.stalled` events |
| `media.session.duration` | seconds | `playback.started` to `playback.completed` |
| `media.rebuffering.ratio` | fraction | as above |

## Every one is labelled trace-derived

`method` is `trace_derived` and `scope` is `interaction_trace` on all eighteen.
Neither value existed before this round; both were added to `ApexPerformance`
so that an interval taken from somebody else's clock **cannot be compared with
a host-process measurement by accident**. `PerformanceComparator` refuses a
comparison across methods or scopes, which is why those values had to exist
rather than being a sentence in a document.

Restated, because the distinction is the whole point: a trace-derived interval
is not a host-process measurement, not a device measurement, not an app
measurement and not a frame measurement. See
[ADR 0015](../decisions/0015-host-process-measurement-boundary.md).

## Several subjects, one number

A scenario with twelve images has twelve readiness latencies. The rule:

- **Latency metrics report the worst subject.** A screen where one image of
  twelve took four seconds is a screen that took four seconds, and that is what
  a budget on the scenario should hold.
- **Counters sum.**
- **The observation's `detail` names how many subjects contributed**, so a
  reader can tell a worst-of-twelve from a single sample.

## Nothing is invented

A metric the events cannot yield is `unavailable` with the missing event named:

```
media.rebuffering.ratio    —    not_measured
  the ratio needs every event in both of its terms, and the scenario is
  missing a playback.completed
```

Never zero. `MeasurementProvenance` carries this through: `imported` for a
derived value, `estimated` for one computed from an estimate — excluded from
every statistic — `unsupported` where the clock cannot support a duration, and
`unavailable` where the events are absent.

With `requiredMetrics` on the contract, an absent metric is also
`evidence.required-metric-missing`, a high-severity violation. That is what
stops a scenario passing because nobody measured it.

## Reaching a budget without a second engine

`apex experience measure` writes an ordinary `BenchmarkRun`:

```sh
apex experience measure . --file traces/checkout.json
apex benchmark gate . --benchmark checkout.tap-to-commit
apex benchmark compare . --baseline <earlier run>
apex benchmark accept .
```

The mapping:

| Benchmark concept | Interaction concept |
| --- | --- |
| benchmark id | scenario id |
| one measured iteration | one run of that scenario in the trace |
| `source` | `imported_external`, always |
| `workload.inputIdentity` | the trace schema and the contract id |
| `outcome` | `partially_measured` when a required metric is missing |

There is no `apex experience compare` and no `apex experience gate`. A second
comparison engine would be a second place for tolerance arithmetic, baseline
handling and unit checking to be subtly different, and the existing one already
refuses a cross-method comparison — which is exactly the protection
trace-derived numbers need.

The run's limitations say plainly that APEX derived the numbers and measured
nothing, and that one iteration is one recorded run of the scenario under
conditions APEX cannot see. A statistic over four runs of a checkout describes
those four runs, not a population.

## Registering the metrics

The eighteen live in `ExperienceMetricCatalogue` and register into
`MetricRegistry`, not into `MetricCatalogue.all`. That keeps two properties:

- `MetricCatalogue.defaultMetricIDs` — what a benchmark collects by default —
  is unchanged, so a host benchmark does not start trying to collect
  `media.rebuffering.ratio`.
- `MetricCatalogue.descriptor(id)` resolves all of them, so
  `PerformanceBudget.validated()` can check a budget's unit against the metric
  it names.

A registration colliding with a host metric id is refused, and so is
re-registering one id with a different descriptor. Registering the same
catalogue twice is fine, which matters because the CLI does it at startup and
the tests do it per suite.

## Self-measurement

APEX's own interaction benchmarks, their measured figures and how each budget
was derived are in
[measurements.md](../performance/measurements.md#round-05-the-interaction-benchmarks).
