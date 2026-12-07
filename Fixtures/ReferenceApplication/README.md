# Trailmark — the reference application

An invented activity tracker, written for APEX's own demonstrations. It is not
derived from any product, and no proprietary source is in it.

It exists because the other fixtures are each narrow: one exercises design
tokens, one interaction traces, one capabilities, one a release gate. Trailmark
declares all of them at once, so a reader can see what adopting APEX on one
application actually produces, and so the engines can be shown disagreeing with
each other on the same tree.

## What it declares

| File | What it is for |
| --- | --- |
| `Package.swift` | Three targets in three layers: `TrailmarkData`, `TrailmarkCore`, `TrailmarkFeature`. |
| `.apex/config.json` | The layer graph, four forbidden edges, six mandatory rules. |
| `.apex/design.json`, `tokens/` | A design system: 48 tokens, 5 colour pairs, 2 components, 1 flow, 2 motion declarations. |
| `.apex/experience.json`, `traces/` | Three lifecycle contracts, seven accessibility requirements, and one hand-written trace with four scenario runs. |
| `.apex/capabilities.json`, `Resources/Info.plist` | Five capability declarations and the one configuration document that evidences them. |
| `.apex/benchmarks.json` | Three performance budgets, all of them on trace-derived scenarios. |
| `.apex/release.json`, `.apex/release-candidate.json` | Three release stages, nine requirements at `internal_testing`, and one candidate document. |

The package compiles and its tests run, on Linux, in the pinned container:

```sh
./scripts/swift-docker.sh .build/debug/apex verify Fixtures/ReferenceApplication \
    --checks all --allow-manifest --allow-build --allow-test --no-save
```

Observed on 2026-12-07: `swift.syntax` 9 of 9 files, `swift.typecheck` 3 of 9
attempted with 6 skipped and a reason recorded for each, `swiftpm.manifest` 3
targets plus 1 test target, `swiftpm.build` passed, `swiftpm.test` 4 executed
and 0 failed, `apple.sdk` unsupported on Linux, the four Kotlin checks skipped.

## The nine defects

Every one is deliberate, documented in the file that carries it, and detected by
a command rather than asserted here. None of them is a defect in APEX.

| # | Defect | Found by | Outcome |
| --- | --- | --- | --- |
| 1 | `TrailmarkCore` imports `TrailmarkData`, so the domain needs a cache | `apex audit` | `arch.forbidden-import`, high |
| 2 | A superseded save response is applied after the newer one | `apex experience validate` | `ownership.stale-generation`, high |
| 3 | The thumbnail cache is reused under the account switched to | `apex experience validate` | `ownership.owner-change-without-transfer`, critical |
| 4 | `semantic.color.border.focus` aliases a token no document declares | `apex design audit` | `design.tokens.resolution` and `design.components.states`, high |
| 5 | The pace chip's label is 3.26:1 on the light accent | `apex design audit` | `design.color.contrast`, high |
| 6 | `apple.healthkit` is required and nothing in scope declares it | `apex ecosystem validate` | `ecosystem.required-capability-missing`, high |
| 7 | The feed's first thumbnail is ready after 420 ms | `apex benchmark gate` | `feed.first-page.readiness` violated, budget 250 ms |
| 8 | The candidate's `tests` array is empty, and no report is handed in | `apex certify gate` | `native_tests_executed` and `no_failed_tests` incomplete, `security_rules` and `design_checks` not run |
| 9 | The activity upload retries a POST with no idempotency key, over cleartext, and its interrupted row is never reconciled | `apex experience validate` | `http.unsafe-method-retried-unkeyed` and `transport.cleartext-request` critical, `reliability.idempotency-key-missing` and `persistence.interruption-unrecovered` high |

Defects 1 to 3 and defect 9 are in the Swift sources as well as in the evidence:
the code that produces each one is in the file the trace describes, with a
comment naming the defect number. A trace that recorded a defect the code does not have would
be a fixture demonstrating nothing.

Defect 7's scenario **verifies**. That is the point of it: a scenario can be
correct and still be too slow, which is why a budget is a separate judgement
from a contract.

## The corrected candidate

`Fixtures/ReferenceApplicationCorrection/overlay/` holds the thirteen files the
correction changes, and nothing else, so the whole fix reads as a diff.

```sh
scripts/reference-candidate.sh /tmp/trailmark-rc2
```

Each defect is corrected by changing the behaviour, never by relaxing the
judgement. No rule was disabled, no requirement removed, no budget raised, no
contrast standard lowered, no contract loosened, the `sync` contract is identical
in both trees, and the pace chip still has its
light accent. The corrected tree carries one more test than the defective one
and the same five capability declarations.

Documentation/engineering/reference-application.md records the before-and-after
evidence, command by command, with the exit code of each.
