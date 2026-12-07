# 0025 — Checkpoints: a handoff, not a second source of truth

- Status: Accepted
- Date: 2026-12-07

## Context

An engineering session with an agent ends — the context window fills, the
terminal closes, the day finishes. What survives is whatever was written down.
Round 08's brief asked for "local engineering memory", and the obvious
implementations are all wrong in the same way.

**Storing the conversation.** A transcript is the easiest thing to persist and
the worst thing to own. Prompts carry credentials: a pasted connection string,
an API key in a stack trace, a token in a URL. A repository file holding
prompts is a repository file holding secrets, and `.gitignore` is not a
security control.

**Storing conclusions as facts.** A memory file saying "the audit passes" is a
claim with no evidence behind it, and it outlives the truth of the code. A
second store of engineering state is a second thing to disagree with the first,
and when they disagree nobody knows which one is lying.

**Storing decisions.** The repository already has a place for those:
`Documentation/decisions/`. A parallel store for architecture decisions is how
a project ends up with two architectures.

## Decision

A checkpoint is a **structured handoff**, written to
`.apex/agent/checkpoint.json`: the source revision, the branch, an objective,
completed work, which verification actually executed, outstanding failures,
unsupported operations, owner decisions, evidence references, a recommended
next action, and limitations.

Three constraints make it safe to keep:

**It is not a second source of truth.** Every engineering fact in it is a
reference to where the engine wrote it, not a copy of the finding. The
outstanding failures are derived from the context document at the moment of
writing, and the checkpoint records the revision they were derived at — so a
reader can see that they are about a different tree.

**It is not a transcript.** No prompt, no model output, no message, no
completion. A test asserts that the encoded document contains none of those
words as keys, which is a cheap way of noticing if somebody adds one.

**It is not an authorization.** A recommended next action is a recommendation
to put to the owner. The limitation is written into every checkpoint the
builder produces: *a checkpoint is a handoff, not an authorization to continue
implementing.*

**Uncommitted changes are counted, never attributed.** APEX runs no
`git status`; the count is a number the operator passes, and the note beside it
says who changed them is not established. Inferring that uncommitted work
belongs to the agent is how an agent comes to overwrite a person's work.

Exactly one previous generation is kept, as `checkpoint.previous.json`. A
checkpoint is cheap to rewrite and the generation before it is the one somebody
occasionally wants back; a full history is a log, and a log of engineering
state is the second source of truth this ADR rejects.

## Consequences

**What this buys.** A session can be resumed from a file that says what was
being done, what is still broken, what was never run, and what the owner
decided — with every engineering number still living in the engine that
produced it.

**What it costs.** A checkpoint goes stale the moment the tree changes, and
reading a stale one is on the reader. The revision field is there so that it
can be noticed rather than assumed.

**What it does not establish.** Nothing about what ran. `verificationExecuted`
is copied from the context document's freshness, so a checkpoint written
against stale evidence says the verification was stale.

## Alternatives considered

**A database or an index.** Rejected. One JSON document, one generation back,
no schema migration, no process, and the whole mechanism is readable with
`cat`.

**Appending to a log.** Rejected: see above.

**Storing the conversation for continuity.** Rejected on credentials alone,
and separately because a transcript is not evidence.
