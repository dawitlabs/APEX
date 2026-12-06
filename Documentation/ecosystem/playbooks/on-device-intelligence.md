# On-device intelligence

## When this is the right choice

When inference must work offline, must be fast enough to feel immediate, or
must not send the input anywhere: classification of something the user typed or
photographed, ranking, detection, transcription, embedding for local search.

When it is not: anything where a server model would be materially better and
the input is not sensitive, and anything where the model would have to be large
enough to dominate the download. A 200 MB model for a feature used once is a
bad trade the user pays for.

## What each platform offers

**Apple.** Core ML, with `.mlmodel` compiled to `.mlmodelc` at build time, and
a runtime that chooses between CPU, GPU and the neural engine — you can request
a backend, not require one. `Vision` for image and document tasks and
`NaturalLanguage` for text, both of which are built on models you do not ship
and are usually the right answer when they fit.

**Android.** LiteRT (formerly TensorFlow Lite) with delegates (GPU, NNAPI
successors, vendor accelerators) whose availability varies by device far more
than Apple's does, and ML Kit for the common tasks with models that can be
bundled or downloaded.

The asymmetry is hardware diversity. On Apple you can reason about a handful of
accelerator generations; on Android the same model may run on a dedicated NPU
or on a CPU ten times slower, on devices shipping the same OS version.

## Declare these

| Apple | Android |
| --- | --- |
| the model artifact in the bundle or downloaded | the model in assets or downloaded |
| `apple.core-ml`, `apple.vision`, `apple.natural-language` as capabilities | `android.litert`, `android.ml-kit` as capabilities |

And, for APEX, `.apex/intelligence.json`: the model's identity, version,
format, artifact path and size, runtime, declared schema, privacy boundary,
workloads and fallback
([the schema](../../intelligence/model-evidence.md)).

## Ownership

A model is a **large versioned artifact with a privacy boundary**:

1. **Inputs are account-scoped if they are the user's.** A model that embeds a
   user's notes produces a vector that is derived personal data, stored under
   that account and deleted with it.
2. **A model replacement invalidates derived state.** Embeddings from version 1
   are not comparable with embeddings from version 2. The derived store records
   the model version that produced it and is rebuilt when that changes —
   silently keeping it is the characteristic defect here.
3. **Activation and replacement are ordered.** One active model version at a
   time, replaced explicitly, with in-flight inference cancelled rather than
   left to land.
4. **A cancelled inference must not overwrite a newer result.** The user typed
   more; the old answer arriving late and winning is a visible bug.
5. **Consent changes apply to inference.** If the input is health data or
   anything else consented per-type, a withdrawn consent stops the inference,
   not just the sync.
6. **Fallback is designed, not improvised.** When the model is missing,
   incompatible or fails to load, the feature degrades to something stated —
   and if the declared boundary forbids a remote path, the fallback cannot be
   "ask the server".

## What fails

- **The model fails to load** — corrupt download, incompatible version,
  insufficient memory.
- **The requested backend is unavailable** and the runtime falls back to CPU,
  silently, and the feature becomes slow rather than broken.
- **The first inference is slow** and the warm one is fast, so a cold-start
  measurement and a steady-state one describe different features.
- **Inference is cancelled** and the result arrives anyway.
- **The input is the wrong shape** — a schema drift between the model and the
  code.
- **The model was replaced** and the derived store was not rebuilt.
- **Memory pressure kills the process mid-inference.**
- **The device is too old** for the model to be worth running at all.
- **Consent was withdrawn** between the input being captured and the inference
  running.

## Privacy

The reason to run locally is usually privacy, which makes the claim worth being
careful about:

- **Declare the boundary explicitly** — `on_device`,
  `on_device_with_remote_fallback`, or `remote` — and declare the boundaries
  that are prohibited.
- **A declared local boundary is a declaration.** Nothing in a trace proves
  that no network call happened; only an observer outside the application can
  establish that. Say "processing is declared on-device", not "nothing is
  transmitted", unless someone has watched the network.
- **Derived outputs are personal data.** An embedding of a private note is not
  anonymous.
- **Never log inputs or outputs.**
- **A remote fallback is a boundary crossing** and needs its own consent, not
  the original feature's.

## Performance

What matters, in order: model load time (paid once per process, and it is not
an inference), first inference (includes compilation and warm-up), warm
inference (the steady state the user feels), peak memory (the thing that gets
the process killed), and artifact size (the thing the user downloads).

Two traps. **Folding load into first inference hides both.** And **wall-clock
time does not tell you which backend ran** — a fast inference is not evidence
that an accelerator executed it.

APEX measures none of this on a device. The eight intelligence metrics are
imported through `apex benchmark import`, labelled `external_tool` /
`mobile_application`, and can never be compared with a host-process
measurement
([ADR 0015](../../decisions/0015-host-process-measurement-boundary.md)).

## Quality, which is not performance

Accuracy, precision, recall and F1 need a labelled dataset and a
task-specific evaluation method. APEX has neither and reports none of them;
there is deliberately no metric for one. **Quantization is never described as
having preserved accuracy** without a comparative evaluation against both the
original and the quantized model on that dataset. Keep performance evidence and
quality evidence in separate documents, because conflating them is how a 4×
speed-up ships with a 20% accuracy loss nobody measured.

## What APEX can verify portably

- The capability is declared: `apex ecosystem validate`.
- **The model document describes the artifact that is actually there:** `apex
  intelligence validate` compares the declared byte count with the file, checks
  the digest's shape, catches a format that disagrees with the extension, a
  missing version or runtime identity, an unknown metric, a workload whose
  measurement record is absent, and prohibited boundaries with no fallback.
- **Lifecycle, over a trace:** a cancelled inference overwriting a newer result
  is `ownership.stale-generation`; two inferences holding one model
  exclusively is `ownership.exclusive-overlap`; an inference that never
  finishes is `lifecycle.operation-terminal-missing`; a completion after
  cancellation is `lifecycle.completion-after-cancellation`.
- **Consent, over a trace:** `authorization.use-without-grant`,
  `authorization.use-after-revocation` and
  `authorization.grant-owner-mismatch`, with the scope naming the input class.

What APEX does not do: parse the model, load it, run it, or tell you anything
about its contents
([ADR 0020](../../decisions/0020-intelligence-evidence-boundary.md),
[limitations](../../intelligence/limitations.md)).

## What needs a device

Every number. Load time, inference latency, which backend the runtime chose,
peak memory, thermal behaviour over a sustained run, and battery cost. And the
one thing no measurement gives you: whether the output is good enough, on real
inputs, judged by a person.

## Physical device requirements

The neural engine and the GPU behave nothing like the simulator, which runs
everything on the host CPU, so every Apple figure needs a real device — and
more than one generation, because the accelerator is the variable. Android needs
the spread deliberately: a current flagship and a mid-range device three years
old will differ by an order of magnitude on the same model, and the mid-range
device is the one that decides whether the feature ships. Thermal and battery
behaviour need a sustained run on hardware, not a benchmark loop.
