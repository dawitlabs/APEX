# Building, testing and running APEX

## Requirements

- Swift 6.1 or newer, **or** Docker with the `swift:6.1` image.
- No network: APEX has no third-party dependencies, so builds resolve nothing.

APEX is developed on a host with no native Swift toolchain, so the container
path is the one that is exercised daily. Both are supported.

## With a native toolchain

```sh
swift build                      # debug build, binary at .build/debug/apex
swift build -c release           # release build
swift test                       # the whole suite
swift test --filter CLI          # one suite
.build/debug/apex --help
```

## Without a native toolchain

`scripts/swift-docker.sh` runs any command inside the pinned image with the
repository as the only mount, no network, no credentials, no SSH agent and no
Docker socket, as a non-root user, with bounded memory and CPU.

```sh
./scripts/swift-docker.sh swift build
./scripts/swift-docker.sh swift test
./scripts/swift-docker.sh .build/debug/apex --help
```

Environment overrides:

| Variable | Default | Purpose |
| --- | --- | --- |
| `APEX_SWIFT_IMAGE` | `swift:6.1` | Toolchain image, ideally pinned by digest |
| `APEX_ALLOW_NETWORK` | `0` | Set to `1` only when a build must fetch a project's dependencies |
| `APEX_CONTAINER_MEMORY` | `6g` | Memory ceiling |
| `APEX_CONTAINER_CPUS` | `3` | CPU ceiling |

### Which binary runs where

A binary built inside the container links that container's Swift runtime. On a
host with no Swift installed it will not run:

```sh
$ .build/debug/apex --version
error while loading shared libraries: libswiftSwiftOnoneSupport.so: cannot open shared object file: No such file or directory
```

That is expected. On such a host, run APEX inside the container, which is also
where `swift` and `swiftc` exist for it to invoke:

```sh
./scripts/swift-docker.sh .build/debug/apex verify /workspace --checks swift.syntax
```

The repository is mounted at `/workspace`, so use container paths when passing a
project path.

## Verifying another project

Mount the project read-write next to the repository and run APEX against it:

```sh
docker run --rm \
  --user "$(id -u):$(id -g)" --env HOME=/tmp \
  --network=none \
  --volume "$PWD:/workspace" \
  --volume "/path/to/target:/target" \
  --workdir /workspace \
  swift:6.1 \
  .build/debug/apex verify /target --checks swift.syntax
```

Keep `--network=none` unless an authorized build needs to fetch the target's
dependencies. Mount no credentials: an authorized build or test run executes the
target's code.

## The test suite

152 tests across unit and integration coverage, in a single `ApexTests` target.

Suites that need a real toolchain are declared `.enabled(if: swiftToolchainAvailable)`
and are **skipped, not passed**, where none is present. If you see a suspiciously
fast green run, check the suite actually executed:

```sh
swift test --filter CLI 2>&1 | grep 'Suite "CLI"'
```

The slowest part is `Real SwiftPM verification`, which builds the three sample
packages in `Fixtures/` for real. Expect roughly 80 to 120 seconds for the full
suite on a modest machine.

Fixtures are copied to a temporary directory before being built, so the working
tree stays clean.

### Negative controls

Two of these tests are gates on claims APEX makes about itself, and a gate that
has never failed is not a gate. To prove the zero-test rule actually fires,
break it and watch the test go red:

```sh
cp Sources/ApexVerification/SwiftPMChecks.swift /tmp/SwiftPMChecks.bak
sed -i 's/guard executed > 0 else {/guard executed > -1 else {/' \
    Sources/ApexVerification/SwiftPMChecks.swift
swift test --filter zeroTestsPackageIsNotAPass     # must FAIL
cp /tmp/SwiftPMChecks.bak Sources/ApexVerification/SwiftPMChecks.swift
```

Restore from the copy, not from git: `git checkout -- <path>` would also discard
any other uncommitted work in that file.

## Dogfooding

APEX verifies itself. Its own configuration is committed at `.apex/config.json`,
and it excludes `Fixtures/SyntaxFixtures`, which contains a deliberately
malformed source.

```sh
./scripts/swift-docker.sh .build/debug/apex verify /workspace --checks all --allow-manifest
./scripts/swift-docker.sh .build/debug/apex report /workspace --format markdown
```

## Layout

```
Sources/ApexCore          configuration, process execution, evidence, redaction
Sources/ApexDiscovery     read-only inventory
Sources/ApexVerification  capability probing and checks
Sources/ApexReporting     persistence and rendering
Sources/ApexCLI           argument parsing, help, dispatch
Tests/ApexTests           the suite
Fixtures/                 sample packages and syntax fixtures
Documentation/            architecture, decisions, engineering, development
Skills/                   reusable agent skill
scripts/                  container build harness
```

## Release checks

Before tagging:

1. `swift build -c release` with no warnings.
2. `swift test` green, and the executed count recorded in the changelog entry.
3. `apex verify` on APEX itself with `--checks all --allow-manifest --allow-build --allow-test`.
4. Example output in `README.md` regenerated from the built binary, never edited
   by hand.
5. `CHANGELOG.md` updated, including a known-limitations section.
6. Schema versions raised where a schema changed, with the compatibility note
   in `Documentation/engineering/evidence-schema.md`.
