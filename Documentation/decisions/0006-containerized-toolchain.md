# 0006 — Build and verify in a pinned container on hosts without Swift

- Status: Accepted
- Date: 2026-12-05

## Context

The development host runs Arch Linux with no native Swift toolchain:

```
$ which swift swiftc
which: no swift in (...)
$ docker images | grep swift
swift:6.1   5dae70886eca   4.48GB
```

APEX cannot verify anything without a compiler, and must not install one by
itself.

## Decision

Build, test and run APEX inside the pinned `swift:6.1` image via
`scripts/swift-docker.sh`, with the repository as the only mount. Prefer a
native toolchain where one exists; the script is for hosts without one.

The container is deliberately stripped of everything a verification run should
not reach:

| Setting | Reason |
| --- | --- |
| `--network=none` by default | APEX makes no network calls; a build that needs dependencies must opt in with `APEX_ALLOW_NETWORK=1` |
| No credential, SSH-agent or Docker-socket mount | Authorized project code runs with the user's privileges; it must not reach these |
| `--user $(id -u):$(id -g)` | Build artifacts stay owned by the developer, not root |
| `--memory`, `--cpus`, `nice -n 19` | APEX runs on machines people are using |
| Repository-only volume | Nothing outside the project is visible |

Never pull or replace an image automatically. `apex doctor` reports the
configured image's local digest and, when it is absent, says which `docker
pull` command the developer may choose to run.

## Consequences

Good:

- A reproducible toolchain, pinned and recorded in every result's toolchain
  identity.
- Offline builds, because APEX has no dependencies (ADR 0002), so
  `--network=none` costs nothing.
- The same mechanism is the recommended way to verify a project you do not
  trust.

Costs:

- Two execution contexts to keep straight. A binary built in the container
  links the container's Swift runtime and will not run on a host without it, so
  on such a host APEX is run inside the container too. This is documented in
  `Documentation/development/building.md`.
- `apex doctor` run inside this container correctly reports `docker` as
  missing, because no Docker socket is mounted. That is accurate, and it is why
  the capability is reported rather than assumed.
- A tag is not a digest. Pin by digest where that matters.

Not claimed: this is not a security sandbox. See the threat model.
