# What a model declaration does not establish

## The one sentence version

APEX reads a document the owner wrote, checks one thing about the file it names,
and reports the rest as claims.

## What is actually checked

| Checked | How |
| --- | --- |
| The artifact exists | a filesystem stat through the bounded reader |
| Its size matches the declaration | the stat, compared with `declaredByteCount` |
| The declared digest is well formed | 64 hexadecimal characters. **Never recomputed** |
| The format agrees with the extension | a lookup, not a parse |
| Required metrics exist | against the eight-metric catalogue |
| A named measurement record is present | a filesystem stat |
| The document is internally consistent | version, runtime identity, fallback against prohibited boundaries |
| Every path is inside the project | `..` and absolute paths refused |

## What is not

**No model artifact is parsed, in any format.** Not Core ML, not ONNX, not
LiteRT. The declared inputs, outputs, shapes, data types and quantization are
the owner's claims and nothing checks them against the bytes.

**A declared SHA-256 is never recomputed.** A digest that is well formed and
wrong is indistinguishable here from one that is right. The clean fixture in
this repository declares no digest, so nothing shipped here looks verified when
it is not.

**No model is loaded and no inference is run,** on any device or on this host.
Every performance figure for a model arrives through `apex benchmark import`.

**No accuracy, precision, recall or F1 figure is reported,** and no metric
exists for one. Quantization is never described as having preserved accuracy:
that needs a comparative evaluation on a labelled dataset against both the
original and the quantized model, and APEX has none of those three things.

**A wall-clock time is not evidence of which backend ran.** A fast inference
does not establish that a neural accelerator or a GPU executed it. The
`requestedBackend` field says what the application asked for; what the runtime
chose is not in the document and not knowable from a timing.

**A declared processing boundary is a declaration.** `on_device` in this
document means the owner says so. An authorization trace can show that the
application's own account of its consent state is consistent, which is a
different and weaker thing: **a trace reporting local inference is not
independent proof that nothing was transmitted.** Only an observer outside the
application — a proxy, a packet capture, a platform report — can establish
that.

**Nothing here is a privacy or regulatory compliance claim.** Not GDPR, not
HIPAA, not any store's machine-learning policy.

## Why it is shaped this way

A parser for three moving vendor binary formats, hand-written to keep the
no-dependency position, over attacker-adjacent input, would be the most
dangerous code in this repository — and it would still answer none of the
questions that matter, because what a model costs on a device, whether
quantization preserved accuracy and whether anything was transmitted are not
properties of the file.
[ADR 0020](../decisions/0020-intelligence-evidence-boundary.md) records the
reasoning and the alternatives.
