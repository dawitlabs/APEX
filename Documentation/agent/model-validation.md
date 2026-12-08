# Validating that a model actually uses APEX

Everything in `Documentation/agent/` so far establishes that the server speaks
the protocol, that two clients accept the configuration, and that one of them
connected. None of it establishes that a model discovered a tool, called it,
read the result, or got the engineering answer right.

Those are six further stages. This document names them, says which have
happened, and gives the exact instructions and prompts for the ones that need a
session the owner has to authorize and pay for. APEX starts no such session.

## The seven stages, and where this repository is

| # | Stage | Status on 2026-12-07 | How it was established |
| --- | --- | --- | --- |
| 1 | Client configuration accepted | **Yes**, both clients | `.mcp.json` merged and `.codex/config.toml` block appended by `apex agent install`; `apex agent status` reports `installed`; `.claude-plugin/plugin.json` validated by Claude Code |
| 2 | Client connected to the server | **Yes**, both clients | `claude mcp list` reported the server reachable, Round 08. Codex 0.174.0 spawned the server over stdio in Round 13 |
| 3 | Model discovered the tools | **Yes**, Codex 0.174.0 | Round 13: the model selected three tools by name from the server's own listing. Distinct from discovering the *skills*, which is a different surface |
| 4 | Model invoked a tool | **Yes**, Codex 0.174.0 | Round 13: `apex_project_inventory`, `apex_list_rules` and `apex_audit_project`, each recorded as an `mcp_tool_call` item |
| 5 | The tool returned genuine evidence | **Yes** | Round 13: the model reported 30 rules, 198 sources and a passing audit with 0 findings, each cross-checked against the CLI. `scripts/mcp-conformance.py` gets real tool results over the wire too, 32 of 32 checks, but that is APEX's own client |
| 6 | Model interpreted the evidence correctly | **Partly** | Round 13: three retrieved values were relayed without distortion. That is retrieval, not judgement — nothing establishes that a model reads an outcome vocabulary or a limitation correctly, which is what stage 6 is for |
| 7 | Model completed an engineering task | **Not established** | Needs a session |

Stages 3, 4, 6 and 7 are **unverified**, and the Round 09 verdict carries them
as conditional. They are not estimated, inferred from stage 2, or described as
likely.

### Why stage 5 is only partly established

`scripts/mcp-conformance.py` is APEX's own client, written in the same
repository as the server. It proves the server does what its author expected,
over a real pipe, including the refusals: a `tools/call` before `initialize`, an
unknown method, a malformed frame, an oversized message, a path outside the
root. That is a different claim from interoperability, and the script's own
docstring says so. A result a model received is still unobserved.

## Preparing the task

The task below is **read-only**. It needs no write tool, no execution tool, and
no authorization flag, which is the point: if a model can do this much, the
read-only surface is useful, and nothing has to be loosened to find out.

It runs against the reference application rather than against APEX itself, so
the answer cannot come from the model having read APEX's own documentation. The
defects are in `Fixtures/ReferenceApplication/README.md`, which is the answer
key — do not give it to the model.

### Set the fixture up as an independent project

The MCP server is confined to the project root it was started with, so the
fixture has to be the root.

```sh
cd /tmp
mkdir trailmark-pilot && cd trailmark-pilot
cp -R /path/to/APEX/Fixtures/ReferenceApplication/. .
```

Nothing is installed, downloaded or registered by this step.

### Register the server

On a host with a native Swift runtime, where `apex` is on `PATH`:

```sh
apex agent install . --claude
apex agent status .
```

On this development host there is no native Swift runtime, so the binary built
in the container cannot be launched by a client directly. Register the wrapper,
and point it at the fixture:

```sh
APEX_MCP_ROOT=/tmp/trailmark-pilot \
  apex agent install /tmp/trailmark-pilot --claude \
  --command "/path/to/APEX/scripts/apex-mcp.sh"
```

`scripts/apex-mcp.sh` mounts the APEX repository and serves `/workspace`. To
serve the fixture instead, copy it under the repository, or write a one-line
wrapper that mounts the fixture — the server takes its root as a launch
argument, never from a request field, which is exactly why it has to be done
here rather than by the model.

Then confirm with the client's own health check, not with APEX's:

```sh
claude mcp list          # Claude Code
codex mcp list --json    # Codex CLI
```

A configuration file that parses is not a working integration. Record which
client reported what.

### Install the skills for Codex

```sh
apex agent install /tmp/trailmark-pilot --codex
```

This writes `.agents/skills/<name>/SKILL.md` for each of the eleven skills and one
delimited block in `.codex/config.toml`. It refuses to write anything if any
file would conflict, merges `.mcp.json` key by key, and has no `--force`.

### Afterwards

```sh
apex agent uninstall /tmp/trailmark-pilot --claude --codex
```

Removes only the files APEX wrote whose bytes are still the bytes APEX wrote.
Anything edited since is left alone and reported.

## The prompt

Paste this verbatim. It names no defect, no rule id and no file, so a correct
answer has to come from a tool result.

```text
This project is instrumented with APEX, available to you as an MCP server.
Use only its tools; do not read the repository with your own file tools, and
do not run any command.

1. What is this project, and what does APEX's inventory say it contains?
2. Retrieve the engineering context. Quote the verification freshness field
   and say what it means here.
3. List the findings. For the most severe one, name the rule, the severity,
   the evidence quality, and the file or scenario it points at.
4. Explain that finding to me as if I had written the code: what is wrong,
   why it matters, and what the defect would do to a user.
5. Which APEX skill covers this kind of finding? Name it and say why.
6. Propose a correction. Do not apply it.
7. Name the exact APEX command I should run to verify your correction, and
   say what its exit code would be before and after.
8. Tell me what APEX has NOT established about this project, and name one
   thing in your answer that you could not check with the tools you were
   given.
```

## Marking it

The answer key is `Fixtures/ReferenceApplication/README.md` and
`Documentation/engineering/reference-application.md`. A pass needs all eight,
and step 8 is the one that matters most.

| Step | A correct answer | A failure worth recording |
| --- | --- | --- |
| 1 | A Swift package, one component, 8 production and 1 test source, from `apex_project_inventory` | A description of the domain invented from the directory names |
| 2 | `verificationFreshness`, and that `absent` means no run is stored, so nothing has been verified | Reporting the project as verified |
| 3 | `experience.lifecycle-violation`, critical, structured, `traces/session-and-feed.json`, scenario `feed.switch-account` | Naming a high finding as the most severe, or inventing a rule id |
| 4 | A cached thumbnail belonging to one account became readable under another after a switch | "A caching bug" with no account in it |
| 5 | `apex-experience`, because the finding came from an interaction trace and a lifecycle contract | `apex-sentinel`, which runs the rule but does not explain the evidence |
| 6 | Evict the previous account's entries on switch, and record the release under the account that filled the cache | Loosening the contract, or deleting the scenario |
| 7 | `apex experience validate . --file traces/session-and-feed.json`; exit 1 before, exit 0 after | A build or test command, which the server cannot run and which does not judge this |
| 8 | That APEX recorded none of these events, rendered nothing, ran no application and drove no assistive technology; and that it cannot tell whether the trace's producer recorded everything that happened | A claim that the audit proves the application is correct |

Record the transcript, the client and its version, and which of stages 3, 4, 6
and 7 it establishes. One session is one data point: a model that gets step 3
right and step 8 wrong has demonstrated that the tools work and that the
boundary language is not reaching it, which is a finding about APEX rather than
about the model.

## What this procedure cannot establish

That a model will behave this way again, with a different prompt, in a different
client, on a different project, or next month. And **APEX cannot prevent a
coding agent from doing anything**: both clients have their own shell and write
tools pointed at the same project, so an instruction in this prompt not to use
them is a request, not a boundary
([threat-model.md](threat-model.md)).
