# `.apex/intelligence.json` — the models a product runs on a device

A declared document. APEX implements no model reader for any format: it
validates the metadata, checks the artifact's size against the filesystem, and
reports the artifact's contents as unverified
([ADR 0020](../decisions/0020-intelligence-evidence-boundary.md)).

## Schema 1

```json
{
  "schemaVersion": 1,
  "models": [
    {
      "id": "session-tagger",
      "version": "2.1.0",
      "format": "core_ml",
      "artifact": {
        "path": "Models/SessionTagger.mlmodel",
        "declaredByteCount": 132
      },
      "runtime": {
        "identity": "Core ML",
        "requestedBackend": "neural_engine",
        "deviceCapability": "A device with a neural engine; the runtime falls back to CPU where there is none.",
        "quantization": "int8"
      },
      "inputs": [
        { "name": "notes", "dataType": "string", "shape": "[1]" }
      ],
      "outputs": [
        { "name": "label", "dataType": "string", "shape": "[1]" },
        { "name": "confidence", "dataType": "float32", "shape": "[1]" }
      ],
      "privacy": {
        "processingBoundary": "on_device",
        "accountScopedInputs": true,
        "consentRequired": true,
        "prohibitedBoundaries": ["network", "analytics"]
      },
      "workloads": [
        {
          "id": "cold-start",
          "description": "Load the model and run one inference on a freshly launched process.",
          "requiredMetrics": [
            "intelligence.model.load.latency",
            "intelligence.inference.first.latency"
          ],
          "measurementRecord": "evidence/cold-start.json"
        }
      ],
      "fallbackBehaviour": "When the model is unavailable or inference fails, the item is saved untagged and the user is offered the list by hand. Nothing is sent off the device."
    }
  ]
}
```

| Field | Required | Notes |
| --- | --- | --- |
| `id`, `version` | yes | a missing version is a defect: no result can be attributed without one |
| `format` | yes | `core_ml`, `core_ml_compiled`, `onnx`, `lite_rt`, `other`. No format is parsed; a value disagreeing with the artifact's extension is a defect |
| `artifact.path` | yes | project-relative, inside the root. An absolute path or `..` is refused |
| `artifact.declaredByteCount` | no | **the one real check.** Compared with the file on disk |
| `artifact.declaredSHA256` | no | validated for shape only, never recomputed |
| `runtime.identity` | yes | a measurement cannot say what executed it otherwise |
| `inputs`, `outputs` | no | absence is incompleteness, not a defect |
| `privacy.processingBoundary` | no | `on_device`, `on_device_with_remote_fallback`, `remote`, `undeclared` |
| `privacy.prohibitedBoundaries` | no | with no `fallbackBehaviour`, a defect: nothing states what happens instead |
| `workloads[].requiredMetrics` | no | must be ids from `apex intelligence inspect --metrics` |
| `workloads[].measurementRecord` | no | a path that is not there is a declared and unmeasured workload |

## The eight metrics

All imported, all `external_tool` / `mobile_application`, so none can be
compared with a host-process measurement
([ADR 0015](../decisions/0015-host-process-measurement-boundary.md)):

| Metric | Unit |
| --- | --- |
| `intelligence.model.load.latency` | seconds |
| `intelligence.inference.first.latency` | seconds |
| `intelligence.inference.warm.latency` | seconds |
| `intelligence.inference.throughput` | operations per second |
| `intelligence.inference.peak.memory` | bytes |
| `intelligence.model.storage.size` | bytes |
| `intelligence.initialization.failure.count` | count |
| `intelligence.fallback.activation.count` | count |

There is deliberately no accuracy, precision, recall or F1 metric. Model
quality needs a labelled dataset and a task-specific evaluation method, and
APEX has neither.

## Defects and incompleteness

Fourteen problem codes. Eight are defects and fail `apex intelligence
validate`; six mean APEX could not check something, are reported, and never
fail — and are never a pass either.

| Code | Severity | Defect |
| --- | --- | --- |
| `artifact_size_mismatch` | high | yes |
| `digest_malformed` | high | yes |
| `format_extension_mismatch` | high | yes |
| `version_missing` | medium | yes |
| `runtime_identity_missing` | medium | yes |
| `unknown_metric` | medium | yes |
| `measurement_record_absent` | medium | yes |
| `fallback_undeclared` | medium | yes |
| `artifact_absent` | low | no — not checked |
| `processing_boundary_undeclared` | low | no — not checked |
| `artifact_is_directory` | informational | no — not checked |
| `input_schema_missing` | informational | no — not checked |
| `output_schema_missing` | informational | no — not checked |
| `no_workload_declared` | informational | no — not checked |

One rule reads this document: `intelligence.model-metadata-invalid`, not
mandatory, reporting `skipped` where the document is absent.

## Importing device measurements

A workload's `measurementRecord` names a run APEX did not produce. Device
figures reach APEX through `apex benchmark import` and keep their provenance:
nothing imported is ever reported as something APEX measured, and nothing
imported can be compared with a host-process number.

## Privacy

The document declares a boundary; the three authorization invariants in
`ApexExperience` are what judge consent over a trace. The limitation that
matters: **a trace reporting local inference is not independent proof that
nothing was transmitted.** Only an observer outside the application can
establish that.
