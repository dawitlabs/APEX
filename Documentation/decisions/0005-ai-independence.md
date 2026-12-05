# 0005 — AI-independent, with evidence agents can consume

- Status: Accepted
- Date: 2026-12-05

## Context

APEX is useful to AI coding agents, which routinely overstate verification:
reporting a build as passing when it was not run, or a suite as green when it
executed nothing. That is precisely what APEX's evidence model prevents.

It would be easy to go further and embed a model: generate fix suggestions,
summarise diagnostics, triage failures.

## Decision

APEX never requires or contains AI. No LLM client, no API key, no network call,
no model-dependent behaviour. It works identically with no AI tooling present.

Instead, APEX is built to be *consumed* by agents:

- A documented, versioned JSON evidence schema.
- Exit codes that answer the question without parsing.
- `limitations` on every check, stating what must not be concluded.
- Outcomes that distinguish "ran and passed" from "did not run", so an agent
  cannot read an absence as a success.
- `AGENTS.md` and `CLAUDE.md` as an engineering contract, and a reusable skill
  in `Skills/`.

## Consequences

Good:

- APEX is verifiable. A deterministic tool can be tested; a model's output
  cannot be asserted the same way.
- No cost, no API key, no rate limit, no provider dependency, no data leaving
  the machine. The privacy guarantee is simple because there is nothing to
  qualify.
- Agents get the thing they actually lack: evidence that distinguishes an
  unrun check from a passing one.

Costs:

- No natural-language explanation of failures from APEX itself. Diagnostics are
  the compiler's, the summary is one sentence. An agent reading the JSON can
  explain it; that is the agent's job.
- No automated fix suggestions.

Rejected: an optional LLM integration behind a flag. Optional in a verification
tool still means a code path where evidence could be model-generated, and the
value of APEX's output is that it never is.
