# 0010 — Kotlin toolchain strategy, and what it costs this release

- Status: Accepted
- Date: 2026-12-05

## Context

APEX compiles and runs inside the pinned `swift:6.1` container
([ADR 0006](0006-containerized-toolchain.md)). The development host carries no
native Swift toolchain. Adding Kotlin verification raised a question that image
cannot answer: **a Swift container has no JVM, no Kotlin compiler and no
Gradle.**

Measured on the development host on 2026-12-05, not assumed:

| Tool | Host | `swift:6.1` container |
| --- | --- | --- |
| `kotlinc` | absent | absent |
| `gradle` | absent | absent |
| `java` | `~/.local/share/jdk/jdk-21.0.13.1+2/bin/java` | absent |
| `javac` | same JDK | absent |
| `mvn` | absent | absent |
| `~/.gradle/wrapper/dists` | does not exist | n/a |
| `~/.m2` | does not exist | n/a |
| Android SDK | `~/Android/Sdk` holds `cmdline-tools` only: no `platforms`, no `build-tools` | n/a |

Mounting a host tool into the container does not bring its runtime: `kotlinc`
is a shell script that needs a JVM and the Kotlin compiler jars, and `gradle`
needs a JVM and its distribution. A read-only bind mount of the host JDK into
`swift:6.1` was tried and **does** give a working `java`, so the JVM half is
solvable that way. The Kotlin compiler and Gradle are not present anywhere on
this machine to mount.

The round's brief forbids installing Java, Kotlin, Gradle, Android SDK
components or new container images. That constraint is the reason this ADR
exists rather than a `docker pull`.

## Decision

Four separate toolchain roles, never conflated:

1. **APEX's development toolchain** — Swift 6.1, in the pinned container. Needed
   to build APEX. Unrelated to what APEX verifies.
2. **APEX's runtime** — a single binary. A Kotlin developer running a prebuilt
   APEX needs no Swift compiler; see
   [ADR 0011](0011-distribution-without-a-swift-toolchain.md).
3. **The target project's toolchain** — `kotlinc`, `java`, Gradle, the Android
   SDK. APEX locates these, reports their state, and refuses to invent them.
4. **The container identity** — recorded, not trusted blindly.

The Kotlin adapter is therefore built in three layers, by what each needs:

| Check | Needs | State on this host |
| --- | --- | --- |
| `kotlin.gradle.wrapper` | nothing: reads files | **executed, passing** |
| `kotlin.compile` | `kotlinc` + a JVM | `unsupported`, blocker named |
| `kotlin.gradle.compile` | Gradle + a JVM | `unsupported`, blocker named |
| `kotlin.gradle.test` | Gradle + a JVM | `unsupported`, blocker named |

`unsupported` is a deliberate choice over `skipped`: the check applies to this
project and could not be performed. It names the missing tool, and it is never
rounded up to a pass.

**APEX does not install anything.** No `apt-get`, no SDK manager, no
`docker pull`, no Gradle distribution download. `apex doctor` reports what is
missing and the exact command the operator would run; the operator runs it.

### Container identity

`apex doctor` probes the configured image and compares it against
`verification.dockerImageDigest` when one is set. Two facts, both verified
here, decide how that is done:

- `docker image inspect swift:6.1 --format '{{.Id}}'` returns
  `sha256:5dae70886ecaff388f6f97d5a9448a1104171784626009d0a7b80a923cd1a91f`.
- `RepoDigests` on this host returns
  `swift@sha256:5dae70886ecaff…`, **byte-identical to the local image id**. A
  registry manifest digest is never equal to an image config id, so this value
  is the id in the digest's place: this host's image store cannot supply a
  registry digest for the image actually in use.
- `docker manifest inspect swift:6.1` reports the registry's current
  linux/amd64 manifest as
  `sha256:e38e277944fab5b019177455679ffc4fdb2b19dd7eecf37698e5b6c5e58a1710`,
  built 2026-12-02 from Swift 6.1.3 on Ubuntu 24.04. Its config digest is
  `sha256:4e3bd2570d55…`, which does not match the local image's id, so **the
  registry's `6.1` is a newer build than the one this round was verified
  against.**

Therefore `scripts/swift-docker.sh` still pins the tag `swift:6.1` and **no
digest is pinned in this repository's own configuration**. Pinning
`sha256:e38e2779…` would claim this round's verification ran on an image it did
not run on. The digest is recorded here instead, and
`verification.dockerImageDigest` exists for a project that can establish a
digest for the image it genuinely uses. That is the brief's rule applied
literally: do not invent a registry digest from a local image id.

### What was refused

- No privileged containers.
- No Docker socket mounted into the APEX runtime.
- No mount of the user's home directory. The JDK experiment mounted one
  directory, read-only.
- No production credentials in any container.
- No silent network access. The one network call made during this round was
  `docker manifest inspect` against a public registry, deliberately, to obtain
  the digest above; it sent no project data.

## Consequences

Good:

- The one Kotlin check that needs no toolchain genuinely runs and genuinely
  passes, so the adapter is not wholly untested against reality.
- Every unsupported check names its blocker, so a reader knows what to install
  rather than that "Kotlin did not work".
- The four roles being separate means a Kotlin developer is never told to
  install Swift, and an APEX developer is never told to install Gradle.

Costs, stated plainly:

- **Real Kotlin compilation and real Gradle test execution have not been
  performed by APEX on this machine.** The adapters are implemented and
  deterministically tested against recorded Gradle output and real JUnit XML,
  which is not the same claim. Round 02 is therefore a CONDITIONAL PASS.
- The JUnit reading path is exercised by real report files, including hostile
  ones, but not yet by a report a Gradle run produced here.
- Android and Kotlin/Native verification are discovery and capability reporting
  only. No placeholder check returns success.

### The smallest bootstrap that would close this

For whoever has a machine where installing is allowed, in order of cost:

1. `kotlin.compile` only, no Gradle: a JDK and the Kotlin compiler.
   ```sh
   # Arch
   sudo pacman -S --needed jdk-openjdk kotlin
   apex doctor --require kotlinc,java
   apex verify Fixtures/KotlinSources --checks kotlin.compile
   ```
   Expect: `Valid.kt` passes, `SyntaxInvalid.kt` and `TypeInvalid.kt` fail with
   real `kotlinc` diagnostics, `MissingDependency.kt` is skipped with its
   unresolved import named.

2. Gradle compile and test: add Gradle, and let it fetch the Kotlin plugin once
   with network, after which `--offline` works.
   ```sh
   sudo pacman -S --needed gradle
   cd Fixtures/KotlinOnlyProject && gradle test        # populates the cache
   apex verify . --checks kotlin.gradle.compile,kotlin.gradle.test \
     --allow-build --allow-test
   ```
   with `verification.kotlin.gradleCompileTasks = ["compileKotlin"]` and
   `gradleTestTasks = ["test"]` in `.apex/config.json`.

3. A container image carrying both, for CI, pinned by digest, and only where
   pulling an image is authorized.

Revisit when: a Kotlin toolchain is available to this project. The claim to
change then is a factual one, not a design one.
