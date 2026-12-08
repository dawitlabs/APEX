# Security policy

## Reporting a vulnerability

Report suspected vulnerabilities privately. Do not open a public issue for a
security problem.

Until APEX is published, use GitHub's private vulnerability reporting on the
repository, or contact the maintainers through the address in the repository
metadata. Please include:

- what you observed, and what you expected;
- the APEX version (`apex --version`) and the host platform;
- a minimal reproduction, ideally a small project tree;
- the impact you believe it has.

Expect an acknowledgement within 7 days and an assessment within 30 days. We
will tell you whether we treat the report as a vulnerability and, if we do, when
a fix is expected. Please give us 90 days before public disclosure, or less by
agreement if a fix ships sooner.

## What APEX does by default

- Runs entirely locally. No telemetry, no analytics, no cloud service.
- Never uploads source, reports or evidence anywhere.
- Never installs tools and never pulls container images.
- Reads project files; it does not modify the inspected project's sources,
  manifests or build scripts.
- Refuses to evaluate a manifest, run a build or run tests unless explicitly
  authorized for that run or in the project's configuration.

## What APEX is not

APEX is not a security scanner and does not provide application-security
certification. It makes no claim about the security of a project it inspects.

**The subprocess runner is not a sandbox.** When you authorize a build, a test
run or a manifest evaluation, project-controlled code runs with your user's full
privileges. APEX bounds output, applies timeouts and passes arguments without a
shell, which prevents accidents, not a determined attacker. Verify untrusted
projects inside a container or VM you are willing to lose.

## Threat model

The threats APEX is designed against, and the boundaries it does not cross, are
documented in [Documentation/engineering/threat-model.md](Documentation/engineering/threat-model.md).

## Supported versions

APEX is pre-1.0. Only the latest released minor version receives fixes.

| Version | Supported |
| --- | --- |
| 0.2.x | yes |
| 0.1.x | no |
