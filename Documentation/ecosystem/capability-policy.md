# `.apex/capabilities.json` — what the product requires

The document that turns a capability inventory into a gate. Without it,
`apex ecosystem inspect` produces an inventory and `apex ecosystem validate`
exits 2 naming this file. APEX ships no default policy: a policy it guessed
would pass for reasons nobody chose.

## Schema 1

```json
{
  "schemaVersion": 1,
  "declarations": [
    {
      "capability": "apple.user-notifications",
      "requirement": "required",
      "rationale": "A session summary is delivered by notification, so the product does not work without it.",
      "requireConfigurationEvidence": true
    },
    {
      "capability": "apple.widgetkit",
      "requirement": "optional",
      "rationale": "A home screen summary is planned but not shipped."
    },
    {
      "capability": "apple.core-location",
      "requirement": "prohibited",
      "rationale": "The product deliberately collects no location: a session is entered by hand."
    }
  ]
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `capability` | yes | an id from `apex ecosystem list`. An id this build does not know stays unknown rather than reading as absent. |
| `requirement` | yes | `required`, `optional` or `prohibited`. There is no default. |
| `rationale` | for `required` and `prohibited` | why. A requirement nobody can explain is a requirement nobody can review. |
| `requireConfigurationEvidence` | no | `required` only. A framework import alone no longer satisfies it. |

A capability absent from the document is not judged. Declaring everything is
not the goal: fifteen declarations somebody argued about are worth more than
forty-one copied out of the catalogue.

## Outcomes

| Outcome | Fails the gate | When |
| --- | --- | --- |
| `satisfied` | no | required, and evidence was found at the level the declaration asked for |
| `optional_present` | no | optional, and something declares it |
| `optional_absent` | no | optional, and nothing does |
| `prohibited_absent` | no | prohibited, and nothing in the readable scope declares it |
| `evidence_missing` | **yes** | required, and nothing in a fully readable scope declares it |
| `configuration_evidence_missing` | **yes** | required with configuration evidence, and only a source import was found |
| `prohibited_present` | **yes** | prohibited, and something declares it |
| `unknown_capability` | **yes** | this build has no descriptor for the id, so it looked for nothing |
| `inconclusive` | **yes** | required, nothing declares it, and a document in scope could not be read |

The last two are the ones that matter. Neither is a verdict about the project:
both say APEX established nothing, and both fail rather than pass, because a
gate that passes when it has learned nothing is not a gate.

`configuration_evidence_missing` is worth understanding before using it. An
`import HealthKit` says somebody wrote the line. An entitlement and a usage
string in `Info.plist` say the product is configured for it. Only the second is
evidence that the capability was set up, and only a declaration asking for it
gets it checked.

## What a satisfied policy establishes

That signals were found in files somebody committed. Nothing more. It is not
evidence that the capability is in the built product, available on a device,
granted by a user, or that any native code ran: five further levels exist and
APEX reaches none of them
([ADR 0019](../decisions/0019-ecosystem-module-architecture.md),
[limitations](limitations.md)).

## Rules

Two Sentinel rules read this document, neither mandatory, both reporting
`skipped` where it is absent:

- `ecosystem.required-capability-missing` — `high`, `policy_violation`
- `ecosystem.prohibited-capability-present` — `high`, `privacy`

Both are project-scoped: the policy is one document about one product and
carries no component key. To narrow detection to one component, use
`apex ecosystem inspect --component <id>`.
