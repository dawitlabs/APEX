# Installing APEX into a coding agent

APEX works without any AI. This guide wires it into one, which adds three
things: a read-only MCP server with eleven tools, eleven skills, and the context
and checkpoint commands.

Everything here was checked against **Claude Code 2.1.337** and **Codex CLI
0.174.0** on 2026-12-07. Configuration formats change; `apex agent doctor`
reports what it finds rather than what this file says.

## The one-line version

```sh
apex agent install --claude            # project scope
apex agent install --codex            # project scope
apex agent install --claude --codex --dry-run   # see the plan first
```

Then, in the project, confirm the client can reach the server:

```sh
claude mcp list            # Claude Code connects and reports health
codex mcp list --json      # Codex reads configuration; see the caveat below
```

## What gets written

| Client | Scope | Files |
| --- | --- | --- |
| Claude Code | project (default) | `.claude/skills/<name>/SKILL.md`, `.mcp.json` |
| Claude Code | `--scope user` | `~/.claude/skills/<name>/SKILL.md`, plus a printed `claude mcp add` command |
| Codex CLI | project (default) | `.agents/skills/<name>/SKILL.md`, a delimited block in `.codex/config.toml` |
| Codex CLI | `--scope user` | `$CODEX_HOME/skills/<name>/SKILL.md`, a delimited block in `$CODEX_HOME/config.toml` |

APEX also writes `.apex/agent/installed.json`, the manifest that makes a safe
uninstall possible.

**Why user-scope MCP for Claude Code is a printed command rather than a file.**
A user-scope MCP server lives in `~/.claude.json`, which also holds
authentication state. APEX does not write files that hold credentials
([ADR 0026](../decisions/0026-agent-installation.md)).

## The server command

The installer writes `apex mcp serve <project>` using the `apex` on `PATH`
unless told otherwise:

```sh
apex agent install --claude --command "/absolute/path/to/apex mcp serve /absolute/project"
```

Pass `--command` when `apex` is not on the agent's `PATH`, when the client
starts the server from a different working directory, or when the binary only
runs inside a container.

**In this repository the binary only runs inside the container**, because the
development host has no Swift runtime. `scripts/apex-mcp.sh` is the wrapper:

```sh
apex agent install --claude --command "$PWD/scripts/apex-mcp.sh"
```

It runs `docker run --rm -i` with `--network=none`, the repository mounted at
`/workspace` and nothing else visible. The `-i` is the point: a stdio server
needs standard input, and `scripts/swift-docker.sh` does not attach it.

## Codex: project trust

Codex reads `.codex/config.toml` only for a project the operator has marked
trusted. An untrusted project gets the skills and not the server. Trust is the
operator's decision, made in Codex, and APEX does not and should not set it.

Verified on 0.174.0: skills are discovered from all four of
`$CODEX_HOME/skills`, `$HOME/.agents/skills`, `<project>/.agents/skills` and
`<project>/.codex/skills`. The published documentation lists `.agents/skills`
only; APEX installs there.

## Codex silently truncates this repository's own contract

Codex applies a project-instruction budget, `project_doc_max_bytes`, which
defaults to 32768. `AGENTS.md` here is about 47 KB, so a Codex session loads
roughly the first two thirds of the engineering contract and **drops the rest
without failing**. Observed on 0.174.0, in the session that invoked the tools:

```
Loaded only 32768 of 47147 bytes from `/…/AGENTS.md` in environment `local`
under the 32768-byte project instruction budget.
```

It is reported as an `error` item in the event stream and as a notice in
interactive use, and a session that scrolls past it looks normal. What gets cut
is the tail, which is where the limitation sections live — so the half most
likely to be dropped is the half that says what APEX cannot establish. Raise
the budget before relying on it:

```toml
# $CODEX_HOME/config.toml, or <project>/.codex/config.toml
project_doc_max_bytes = 65536
```

`apex agent install` does not set this, for the same reason it does not set
project trust: it is the operator's configuration, and APEX writes only its own
delimited block. Claude Code has no equivalent limit at this size — `CLAUDE.md`
is about 34 KB and is read whole.

## What "verified" means for each client

| Claim | Evidence | Status |
| --- | --- | --- |
| Claude Code connects to the server | `claude mcp list` → `apex: … ✔ Connected`, Claude Code 2.1.337, isolated `CLAUDE_CONFIG_DIR` | **Verified** |
| The skills and the manifest are valid to Claude Code | `claude plugin validate .` → `success: true`, no errors, no warnings | **Verified** |
| Codex discovers the installed skills | `codex debug prompt-input` lists all ten with their descriptions, Codex 0.174.0, isolated `CODEX_HOME`, 2026-12-07 | **Verified** for the ten that existed then. `apex-network` was added afterwards and was not in that run; the installer writes all eleven |
| Codex connects to the server and invokes tools | `codex exec` spawned the server over stdio, discovered the tools and called `apex_project_inventory`, `apex_list_rules` and `apex_audit_project`, Codex 0.174.0, 2026-12-08. `codex mcp list --json` reads configuration only and establishes nothing about connecting | **Verified** |
| A model actually calls a tool | — | **Not established.** It needs an authenticated, billed session, which is the owner's to run |

A configuration file that parses is not a working integration, and this table
is the reason the README says "prepared" where it does.

The last row is the open one, and
[model-validation.md](model-validation.md) is what closing it would take: seven
stages, the four that are unverified, and the exact instructions and prompt for
a session the owner authorizes.

## Uninstalling

```sh
apex agent uninstall --claude --codex --dry-run
apex agent uninstall --claude --codex
```

Only files the manifest recorded, whose bytes are still the bytes APEX wrote,
are removed. Anything edited since is listed as `PRESERVED` and left alone. The
`apex` key is taken out of `.mcp.json` and every other server stays; the
delimited block is cut out of `config.toml` and the rest of the file is
untouched.

## Status and diagnosis

```sh
apex agent status            # per file: installed, modified, absent
apex agent doctor            # the files, the client binaries, the server command
```

`doctor` resolves `claude`, `codex` and the server command against `PATH`. That
is a lookup, not an execution: APEX does not run either client.

## Hooks

APEX installs none, and this is deliberate. A hook that ran a verification on
every file edit would make an editor slow in a way nobody connects back to
APEX, and an agent-side hook is not a substitute for CI.

If you want one, add it yourself.

Claude Code, in `.claude/settings.json` — audit after a commit:

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          { "type": "command", "command": "sh -c 'case \"$CLAUDE_TOOL_INPUT\" in *\"git commit\"*) apex audit . --format json > .apex/agent/last-audit.json;; esac'" }
        ]
      }
    ]
  }
}
```

Codex, in `$CODEX_HOME/hooks.json` or `<project>/.codex/hooks.json` — the same
idea with Codex's own event names; check `codex hooks --help` on your version,
because the event set is still moving.

Neither snippet blocks. A blocking hook that calls a verification is how a
developer comes to disable all hooks.

## What APEX cannot do about the agent

Both clients have their own shell, file-write and network tools, applied to the
same project, under their own permission systems. APEX's read-only boundary
covers APEX. Installing it does not restrain the agent, and a prompt-injection
payload in a repository can still ask the agent to act with its own tools.
See [the threat model](threat-model.md).
