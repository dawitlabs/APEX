# The checkpoint schema

`.apex/agent/checkpoint.json`. Schema version 1. Exactly one previous
generation is kept beside it as `checkpoint.previous.json`.

A decoder refuses an unsupported `schemaVersion`.

| Field | Type | Meaning |
| --- | --- | --- |
| `schemaVersion` | integer | 1 |
| `recordedAt` | date | When it was written |
| `sourceRevision` | string? | The revision it was derived at |
| `branch` | string? | The branch it was derived on |
| `uncommittedPathCount` | integer? | A count the operator supplied. Absent when none was given |
| `workingTreeNote` | string | Says explicitly that APEX attributes the changes to nobody |
| `objective` | string? | What the session is for |
| `completed` | [string] | What is finished |
| `verificationExecuted` | string | What actually ran, with the freshness it had |
| `outstandingFailures` | [string] | Gate failures, critical findings and release blockers at that revision |
| `unsupportedOperations` | [string] | What this host cannot do |
| `ownerDecisions` | [string] | Decisions to carry forward |
| `evidenceReferences` | [object] | Where the evidence is, with its freshness |
| `recommendedNextAction` | string? | A recommendation |
| `limitations` | [string] | Always includes that a handoff is not an authorization |

## Three things it is not

**Not a second source of truth.** Every engineering fact is a reference to
where an engine wrote it. The outstanding failures are derived from a context
document at one moment and carry the revision they were derived at.

**Not a transcript.** No prompt, no model output, no message, no completion. A
test asserts the encoded document contains none of those as keys, because a
prompt can carry a credential and a repository file holding prompts is a
repository file holding secrets.

**Not an authorization.** `recommendedNextAction` is a recommendation to put to
the owner. Every checkpoint the builder writes carries the limitation in its own
words.

## The working tree

APEX runs no `git status`. `uncommittedPathCount` is a number passed with
`--uncommitted <n>`, and `workingTreeNote` says who changed them is not
established. Inferring that uncommitted work belongs to the agent is how an
agent comes to overwrite a person's work.

## Reading one

```sh
apex checkpoint inspect .
apex checkpoint inspect . --format json
```

Check `sourceRevision` against the tree before acting on `outstandingFailures`.
A checkpoint goes stale the moment the tree changes, and the revision field is
there so that it can be noticed rather than assumed.
