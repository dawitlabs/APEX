# 0004 — No dynamic plugin system in 0.1

- Status: Accepted
- Date: 2026-12-05

## Context

Ten engineering modules are planned. An obvious design is a plugin system so
modules load dynamically and third parties can add checks.

No module beyond the core exists yet, so a plugin interface would be designed
against zero real implementations.

## Decision

No dynamic plugin loading, no check registry discovered at runtime, and no
empty module targets created in advance. A check is a type in a module that
returns `CheckEvidence`, registered in `VerificationEngine.availableCheckIDs`.
A module appears in `Sources/` when it has a working check.

## Consequences

Good:

- The check interface is being discovered from checks that exist. The five in
  0.1 already produced a shared `Builder` for evidence assembly and the
  authorization pattern, neither of which was foreseen before writing them.
- No dynamic loading means no code APEX did not build running inside APEX, and
  no API frozen prematurely.
- `apex verify --checks` can list every available check, because the set is
  known at compile time.
- No directory of empty targets implying work that does not exist.

Costs:

- Third parties cannot add a check without forking or upstreaming. Acceptable
  at this stage; upstreaming is preferred while the evidence model is settling.
- Adding a check requires a rebuild.

Revisit when: several modules exist and their checks share a stable shape, or
an external party has a concrete check that cannot be upstreamed.
