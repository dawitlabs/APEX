# 0020 — On-device model evidence without a model parser

- Status: Accepted
- Date: 2026-12-06

## Context

On-device inference is now ordinary in mobile applications, and the engineering
questions around it are real: which model is shipped, how large it is, what it
takes and returns, which runtime and backend it asks for, what it costs to load
and to run, what happens when it fails, and whether a private input can leave
the device.

The obvious implementation is a model reader. Parse the Core ML
`.mlmodel` protobuf, the ONNX graph, the LiteRT FlatBuffer; report the real
input and output tensors, the real operator set, the real quantization. APEX
could then say what the model *is* rather than what its owner claims.

Three problems rule it out. The formats are large, versioned and
vendor-controlled, and a parser APEX wrote would be a third-party-free
reimplementation of three moving targets —
[ADR 0002](0002-no-third-party-dependencies.md) forbids taking the vendors'
own libraries, and writing them by hand is how a guessed binary parser produces
confident numbers that are wrong. Second, a model artifact is attacker-adjacent
input; a hand-rolled binary parser over it is the most dangerous code this
repository could contain. Third, and decisively, even a perfect parser answers
none of the interesting questions: what a model costs on a device, whether
quantization preserved accuracy, and whether anything was transmitted are not
properties of the file.

There is also a temptation to report model *quality*. Accuracy, precision,
recall, F1. Every one needs a labelled dataset and a task-specific evaluation
method, and APEX has neither.

## Decision

**No model interpreter, no model parser, no download, no execution.** APEX
reads `.apex/intelligence.json`, a declared document, and validates it.

**One real check on the artifact: its size.** The declared byte count is
compared with the file on disk, which is free, exact, and catches the commonest
defect — a document that has drifted from the model it describes. A declared
SHA-256 is validated for shape only and never recomputed, which is the same
stance [ADR 0018](0018-visual-comparison-boundary.md) takes on screenshot
digests. The limitation says so in those words: a digest that is well formed
and wrong is indistinguishable here from one that is right. The clean fixture
declares no digest at all, so that nothing shipped in this repository looks
verified when it is not.

**Everything else about the artifact is the owner's claim, labelled as such.**
The declared inputs, outputs, shapes, data types, quantization, runtime
identity and requested backend are recorded, cross-checked for internal
consistency, and reported as unverified. A format whose declared value
disagrees with the artifact's extension is a defect, because that is a
contradiction inside the document rather than a claim about the bytes.

**Incompleteness is not a defect.** Six of the fourteen problem codes mean APEX
could not check something: no artifact on disk, no input schema, no output
schema, no workload declared, no processing boundary. They are reported, they
never fail the gate, and they are never a pass either.

**Eight imported metrics, and no quality metric at all.** Model load latency,
first inference, warm inference, throughput, peak memory, storage size,
initialization failures and fallback activations. Every one is
`external_tool` / `mobile_application`, so it arrives through
`apex benchmark import` and can never be compared with a host-process
measurement — the boundary [ADR 0015](0015-host-process-measurement-boundary.md)
draws. There is deliberately no accuracy, precision, recall or F1 metric, and
quantization is never described as having preserved accuracy. A test asserts
that no metric id contains any of those words.

**Privacy is a declaration with contracts behind it, not an inference.** A
model declares a processing boundary, whether its inputs are account-scoped,
whether consent is required, and which boundaries are prohibited. Prohibited
boundaries with no declared fallback is a defect: nothing states what happens
when the permitted path is unavailable. The three authorization invariants in
`ApexExperience` are what actually judge consent at runtime, over a trace.

**A trace reporting local inference is not proof that nothing was
transmitted.** Only an observer outside the application can establish that, and
the limitation is stated on `AuthorizationPolicy` as well as here.

## Consequences

APEX can tell an owner that their model document is internally consistent and
that it describes the file that is actually there. It cannot tell them the model
works, is fast, is accurate, or keeps data on the device. That is a narrower
claim than the feature name suggests, and the commands say so in their own
output rather than in a footnote.

The declared-document approach has one real advantage over a parser beyond
safety: it works for every format, including ones that do not exist yet. The
`other` format case exists for exactly that.

## Alternatives rejected

- **Parsing Core ML, ONNX or LiteRT.** Three moving vendor formats, a
  hand-rolled binary parser over untrusted input, and it would still answer
  none of the questions that matter.
- **Running a model to measure it.** APEX would become a machine-learning
  runtime and a dependency of the thing it verifies.
- **Reporting accuracy from a declared figure.** A number APEX did not measure
  is not reported as one.
- **Inferring accelerator use from wall-clock timing.** A fast inference is not
  evidence that a neural accelerator ran it.
- **Treating a missing input schema as a defect.** It is something APEX could
  not check, and the two must stay separable or the gate stops meaning
  anything.
