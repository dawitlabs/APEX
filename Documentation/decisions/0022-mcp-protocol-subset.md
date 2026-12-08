# 0022 — A hand-written MCP subset, and the revision it speaks

- Status: Accepted
- Date: 2026-12-07

## Context

Round 08 exposes APEX's evidence to a coding agent. The transport the agents
converge on is the Model Context Protocol over stdio: Claude Code reads
`.mcp.json`, Codex reads `[mcp_servers.<name>]` in `config.toml`, and both
launch a child process and speak newline-delimited JSON-RPC to it.

Two decisions had to be made before a line was written.

**Whether to take a dependency.** An official Swift SDK exists. APEX has no
third-party dependency in any core target ([ADR 0002](0002-no-third-party-dependencies.md)),
and the brief for this round allows one if it is justified in an ADR.

**Which protocol revision to claim.** The specification has been revised
repeatedly: `2024-11-05`, `2025-03-26`, `2025-06-18`, `2025-11-25`, and the
revision published as current on 2026-07-28. The last of those removes the
`initialize` handshake. A server that answers `initialize` and advertises
`2026-07-28` would be claiming a compatibility it does not have.

## Decision

**No dependency.** `ApexAgent` implements the subset APEX needs: `initialize`,
`notifications/initialized`, `ping`, `tools/list`, `tools/call`. No resources,
no prompts, no sampling, no roots, no completion, no logging notifications, no
progress, no cancellation, no HTTP transport, no OAuth. That is five methods
and a framing rule, and it is a few hundred lines. An SDK would bring the whole
protocol surface — including the parts a read-only evidence server must not
have — into a build that currently has no dependency to audit at all.

**The revision claimed is `2025-11-25`**, with `2025-06-18`, `2025-03-26` and
`2024-11-05` accepted when a client asks for them. `2026-07-28` is recorded as
*known and not supported*: a client asking for it is answered with
`2025-11-25`, which is what the specification requires of a server that does
not speak the requested revision, and the server's own capability tool names
the revision it speaks. When APEX implements the handshake-free revision, this
ADR is amended; until then nothing in the repository says it does.

## Consequences

**What this buys.** Zero dependency change. A protocol surface small enough to
read in one sitting, which matters because the whole authorization argument in
[ADR 0023](0023-agent-authorization-boundary.md) rests on what the server can
be asked to do. And an honest compatibility claim.

**What it costs.** Every future protocol feature is work. If APEX ever needs
resources, subscriptions, sampling or an HTTP transport, the SDK question
reopens — and the answer may well change, because those features are where a
hand-written implementation starts being a liability rather than an asset.

**What it does not establish.** Conformance to the specification is asserted by
`scripts/mcp-conformance.py`, which is APEX's own client, plus a connection
from Claude Code 2.1.337. A self-authored fixture establishes that the server
behaves as its author expected; the second establishes interoperability with
one real client. Neither is a certification, and the documentation says which
produced which result.

## Alternatives considered

**Take the official SDK.** Rejected for the dependency and the surface. Worth
revisiting if the subset grows.

**Claim `2026-07-28`.** Rejected: the handshake is not implemented, so the
claim would be false, and a client that trusted it would send a first message
this server refuses.

**Offer an HTTP transport.** Rejected. stdio is what both clients use for a
local tool, it needs no listener, no port, no origin check and no token, and
the process's lifetime is the client's. An HTTP listener would be a network
service on a developer's machine, which is a threat surface APEX has no reason
to open ([ADR 0023](0023-agent-authorization-boundary.md)).
