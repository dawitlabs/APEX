# Changelog

All notable changes to APEX are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and APEX uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

While APEX is below 1.0, the CLI surface, the configuration schema and the
evidence schema may change between minor versions. Each schema carries its own
version number and refuses input it does not understand.

## [Unreleased]

## [0.1.0] - 2026-12-05

The foundation release: a working CLI, a real verification engine over the
installed Swift toolchain, and a versioned evidence model.

### Added

- `apex` executable with `init`, `doctor`, `inspect`, `verify` and `report`,
  each with its own help and a documented exit-code contract.
- Configuration at `.apex/config.json`, schema version 1, with validation,
  idempotent initialization and explicit failure on an unsupported schema.
- Environment diagnostics that resolve each tool and run its version command,
  distinguishing available, present-but-failing, missing, unsupported on this
  platform, and not checked.
- Read-only project discovery for Swift packages, Xcode projects and
  workspaces, CocoaPods and Carthage, with configurable exclusions, symlink
  boundary enforcement, traversal-loop protection and deterministic ordering.
- Verification checks: `swift.syntax` (compiler frontend parse),
  `swiftpm.manifest`, `swiftpm.build`, `swiftpm.test` and `apple.sdk`.
- Execution authorization: evaluating a manifest, building or testing requires
  explicit per-run or configured consent, because each runs project code.
- A process-execution abstraction with file-backed output capture, timeouts,
  cancellation, bounded parallelism and no shell interpolation.
- Evidence schema version 1 distinguishing passed, failed, skipped,
  unsupported, not executed, inconclusive and infrastructure error.
- Zero-test detection: a test command that exits 0 having executed no tests is
  recorded as inconclusive and never as a passing suite.
- Test-output parsing for the XCTest and Swift Testing formats shipped with the
  toolchain, counting each framework once and refusing to collapse an unknown
  count to zero.
- `apex report` rendering persisted evidence as terminal text, JSON or
  Markdown, with no overall engineering score.
- Redaction of credential-shaped arguments and rewriting of absolute paths as
  `<project>` and `<home>` placeholders in persisted reports.
- Sample packages covering a passing suite, a genuinely failing test and a test
  target that executes zero tests.
- 152 automated tests, including real compiler and SwiftPM runs.

### Known limitations

- No Apple-platform build, binary-inspection or device-certification checks.
- macOS capability probes are implemented but have not been executed on macOS.
- The CI workflow is prepared and has not been dispatched.
- Xcode project and workspace discovery records their presence; it does not
  read their build settings or target graph.

[Unreleased]: https://github.com/
[0.1.0]: https://github.com/
