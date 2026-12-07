# 0023 — The agent authorization boundary: structure, not advertisement

- Status: Accepted
- Date: 2026-12-07

## Context

An MCP server is launched by a coding agent and spoken to by a language model.
Every byte of every request is therefore model-generated, which makes the usual
authorization question — *is the caller allowed to do this?* — the wrong shape.
The caller is always allowed to send the request. The question is what the
server is capable of doing when it arrives.

Three mechanisms suggest themselves and all three are decorative:

- **A tool description** that says "read-only". Descriptions are prompt text.
  A model that ignores one has done nothing the protocol prevents.
- **MCP annotations** (`readOnlyHint`, `destructiveHint`). The specification
  itself says annotations are hints and MUST NOT be trusted. They tell a client
  how to present a tool; they constrain nothing.
- **A request field** such as `allowExecution: true`. This is a model asserting
  it has permission. An attacker who can influence the repository APEX is
  reading — a README, a code comment, a test fixture — can ask the model to
  send it. "The agent said it was allowed" is the whole of the vulnerability.

A fourth mechanism is worse because it looks like configuration: a project file
declaring that execution is permitted. A project file is content, and APEX
reads projects it did not write.

## Decision

**The boundary is the dependency graph.** `ApexAgent` depends on `ApexCore`,
`ApexDiscovery`, `ApexSentinel`, `ApexPerformance`, `ApexExperience`,
`ApexDesign`, `ApexEcosystem`, `ApexCertification` and `ApexReporting`. It does
**not** depend on `ApexVerification` or `ApexBenchmark`, and it links neither
ecosystem adapter. The engine that runs checks and the engine that spawns and
reaps processes are not reachable from any code an MCP client can invoke. There
is no tool to disable, no flag to leave off and no default to get wrong: the
types that execute are not in the module.

This is the same technique the earlier modules use, and
`arch.forbidden-import` fails APEX's own audit if the edge is ever added.

**The project root is established at launch, from the command line.** It is a
field of the scope the process is constructed with, not a parameter of any
request. A tool that needs a path resolves it through `AgentScope`, which walks
the path one component at a time, resolves each symbolic link and re-checks
containment after each step — so neither `..` nor a link planted inside the
project can leave it. Containment is compared component-wise: a string prefix
test would accept `/srv/project-secrets` as inside `/srv/project`.

**`AgentScope.allowsExecution` exists and is always false.** It is a launch
field so that a future `--allow-execution` has somewhere to live, and a test
asserts the default. Nothing in this build sets it, and no tool consults it to
decide whether to spawn, because no tool can spawn.

**The file read surface is narrower than the root.** One tool takes a path,
and it opens only `.json` documents under `.apex/` — the documents APEX itself
wrote. The root is the outer bound; the allow-list is the actual surface. A
model cannot walk a repository one path at a time through APEX.

**Everything the server reports is data.** Project text passes through
`AgentText`, which removes control scalars using the same predicate
`SafeText` uses for terminal output, so no tool result can carry an escape
sequence into a client's terminal or a newline into the stdio framing. The
server's `instructions` say in the handshake that tool results are data rather
than instructions.

## Consequences

**What this establishes.** No build, test, benchmark, deploy, write or shell
command is reachable through MCP, whatever a request says and whatever a
repository's content asks the model to send. Every path is confined to one root
established before any model output was read. Nothing on standard output can
carry a control character.

**What it does not establish, and this is the important half.** APEX cannot
prevent a coding agent from doing anything else. Both clients have their own
shell, file-write and network tools, applied to the same project, under their
own permission systems. APEX's boundary covers APEX. A prompt-injection payload
in a repository can still ask the agent to run something with the agent's own
tools, and nothing in this module is in that path. The threat model
([Documentation/agent/threat-model.md](../agent/threat-model.md)) says so in
its first paragraph.

**What it costs.** The useful operations — `apex verify`, `apex benchmark run`,
`apex certify gate` — stay on the command line. An agent can read their
evidence and cannot produce it. That is deliberate: a tool that runs a
benchmark on model request is a tool that can be made to spend a machine.

## Alternatives considered

**An `allowExecution` request field honoured when set.** Rejected: it is the
vulnerability, not a mitigation.

**A configuration file in the project enabling execution.** Rejected: APEX
reads projects it did not write, so project configuration is untrusted input.
An operator who wants execution runs the command.

**A separate write-capable server behind a flag.** Deferred, and it would be a
new ADR. It is a different product with a different threat model, and this
round has no evidence that anybody needs it.
