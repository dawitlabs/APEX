# 0026 — Installing into somebody else's configuration

- Status: Accepted
- Date: 2026-12-07

## Context

`apex agent install` writes into files a developer owns and did not ask APEX to
manage: `.mcp.json`, `.codex/config.toml`, a skills directory, and at user
scope the configuration of their editor. Every installer that has ever
overwritten a hand-written config did so with good intentions and a template.

Three specific hazards:

- **Overwriting an owner's file.** A project may already have an `.mcp.json`
  with four servers in it. A `config.toml` may carry a model choice, an
  approval policy and a sandbox setting.
- **Uninstalling somebody's work.** An uninstaller that removes a path it
  recorded will happily remove the file the owner has since rewritten.
- **Touching credentials.** Claude Code's `~/.claude.json` holds authentication
  state alongside MCP registrations. Codex's `auth.json` holds a token. An
  installer that writes either is an installer that can corrupt a login, and
  one that reads them is one that has read a credential.

## Decision

**Project scope is the default.** A project-scoped install touches only files
inside the project, which is the blast radius a developer can reason about.
User scope is never the default and always explicit.

**A file APEX did not write is never overwritten.** Three strategies, chosen by
file type:

- A skill file: created, or left alone when identical, or updated when APEX
  wrote the previous copy and nobody has edited it. An edited copy is a
  conflict, reported and preserved.
- `.mcp.json`: merged key by key. Every other server survives; only the `apex`
  key is APEX's.
- `config.toml`: a delimited block is appended, between
  `# >>> apex agent install` and `# <<< apex agent install`. **APEX does not
  parse TOML.** Appending a block it can find again by its delimiters needs no
  parser, cannot reformat the owner's file, and cannot lose a comment. A
  pre-existing block is replaced in place.

When any conflict exists the install refuses to write anything and reports what
to move aside. There is no `--force`: a flag that overwrites an owner's file is
a flag that will be used by somebody who did not read the conflict.

**A manifest records what APEX wrote, with a hash of the bytes it wrote**
(`.apex/agent/installed.json`). Uninstall removes only files the manifest knows
about whose hash still matches, and reports every file it preserved because the
hash differs. The hash is FNV-1a and is documented as non-cryptographic: it
answers "has this changed since we wrote it", not "is this authentic".

**No credential is read or written.** `~/.claude.json` and `auth.json` are
never touched. User-scope MCP registration for Claude Code is therefore not a
file APEX writes: it prints `claude mcp add apex --scope user -- …` for the
operator to run, because the alternative is editing the file that holds their
login.

**The skills are read from the repository, not embedded in the binary.** One
canonical `SKILL.md` per skill, installed to whichever directory the client
reads. A skill compiled into the binary would be a second copy to drift.

## Consequences

**What this buys.** Running the installer twice writes nothing the second time.
Running it in a project with an existing agent configuration adds APEX and
changes nothing else. Uninstalling leaves anything the owner touched.

**What it costs.** A conflict needs a human. That is the intended cost.

**What it does not establish.** That a client will use what was installed. A
configuration file that parses is not a connected server: Claude Code 2.1.337
was observed connecting to the server and discovering ten skills; Codex 0.174.0
was observed discovering the skills, and in Round 13 a Codex session spawned
the server and invoked three tools, so its registration is no longer
configuration-validated only. The installation guide says which client
established what, and at which version.

## Alternatives considered

**Writing `~/.claude.json` directly for user scope.** Rejected: credentials.

**Parsing and rewriting `config.toml`.** Rejected: a round-trip through a
hand-written TOML parser will eventually reformat or lose something in a file
APEX does not own.

**A `--force` flag.** Rejected: see above.

**Installing hooks by default.** Rejected. A hook that verifies on every edit
is slow and surprising; both guides carry an opt-in snippet instead.
