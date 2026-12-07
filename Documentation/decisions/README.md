# Architecture decision records

One file per decision that shapes the project. Numbered, immutable once
accepted: a reversal is a new ADR that supersedes the old one, not an edit.

| ADR | Decision | Status |
| --- | --- | --- |
| [0001](0001-swift-6-language-mode.md) | Swift 6.1 toolchain, Swift 6 language mode | Accepted |
| [0002](0002-no-third-party-dependencies.md) | No third-party dependencies, including a CLI parser | Accepted |
| [0003](0003-compiler-first-analysis.md) | Compiler-backed verification before syntax-tree analysis | Accepted |
| [0004](0004-no-plugin-system.md) | No dynamic plugin system in 0.1 | Accepted |
| [0005](0005-ai-independence.md) | AI-independent, with evidence agents can consume | Accepted |
| [0006](0006-containerized-toolchain.md) | Build and verify in a pinned container on hosts without Swift | Accepted |
| [0007](0007-no-overall-score.md) | No overall engineering score | Accepted |
| [0008](0008-static-adapter-registry.md) | A static adapter registry, not a plugin system, for multiple ecosystems | Accepted |
| [0009](0009-additive-schema-versioning.md) | Schema 2 is additive, and schema 1 keeps being read | Accepted |
| [0010](0010-kotlin-toolchain-strategy.md) | How Kotlin verification gets a toolchain, and what is blocked without one | Accepted |
| [0011](0011-distribution-without-a-swift-toolchain.md) | The Static Linux SDK is how a Kotlin developer gets APEX | Accepted |
| [0012](0012-sentinel-rule-engine.md) | A rule engine beside verification, with its own outcome vocabulary | Accepted |
| [0013](0013-lexical-source-analysis-boundary.md) | What a bounded lexer may claim, and the rules deferred until it cannot | Accepted |
| [0014](0014-performance-module-split.md) | Two performance targets, so the reporting layer still cannot run a process | Accepted |
| [0015](0015-host-process-measurement-boundary.md) | What APEX measures, and what it refuses to pretend to measure | Accepted |
| [0016](0016-interaction-evidence-module.md) | One module for interaction and media evidence, and why APEX records none of it | Accepted |
| [0017](0017-design-module-architecture.md) | One module for design evidence, and why APEX judges no aesthetics | Accepted |
| [0018](0018-visual-comparison-boundary.md) | Screenshot evidence without an image decoder | Accepted |
| [0019](0019-ecosystem-module-architecture.md) | Ten evidence levels, one module, and no guessed platform facts | Accepted |
| [0020](0020-intelligence-evidence-boundary.md) | On-device model evidence without a model parser | Accepted |
| [0021](0021-certification-module-architecture.md) | A release gate over evidence, with no build service and no decoded binary | Accepted |
| [0022](0022-mcp-protocol-subset.md) | A hand-written MCP subset, and the revision it speaks | Accepted |
| [0023](0023-agent-authorization-boundary.md) | The agent authorization boundary: structure, not advertisement | Accepted |
| [0024](0024-agent-context-engine.md) | The engineering context document: measured bytes, stated omissions | Accepted |
| [0025](0025-engineering-checkpoints.md) | Checkpoints: a handoff, not a second source of truth | Accepted |
| [0026](0026-agent-installation.md) | Installing into somebody else's configuration | Accepted |
| [0027](0027-evidence-trust-model.md) | An evidence envelope, and seven levels of trust | Accepted |
| [0028](0028-network-evidence-boundary.md) | Networking is interaction evidence, not a module | Accepted |

ADR 0004 said "no dynamic plugin system in 0.1". ADR 0008 is the decision taken
when a second ecosystem actually arrived: it extends 0004 rather than reversing
it, because a static registry is not a plugin system.

