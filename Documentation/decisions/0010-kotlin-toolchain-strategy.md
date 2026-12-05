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

> **Corrected 2026-12-05 (Round 02.1).** The paragraph this replaces claimed
> that the local image id standing in for the registry digest proved this
> host's image store could not supply a real digest, and that the registry's
> `6.1` was therefore a newer build. Both claims were wrong, and the reasoning
> behind them was wrong in a way worth recording: two digests being equal was
> read as proof of bad metadata, and two digests being different was read as
> proof of a different image. What the original wording got right is the rule
> it was protecting, which still stands: never invent a registry digest.

`apex doctor` probes the configured image and compares it against
`verification.dockerImageDigest` when one is set. Five identities have to be
kept apart, and the decisive fact is a media type, not an equality:

| Identity | Value here |
| --- | --- |
| Mutable tag | `swift:6.1` |
| Multi-platform index digest | `sha256:5dae70886ecaff388f6f97d5a9448a1104171784626009d0a7b80a923cd1a91f` |
| Platform manifest digest (linux/amd64) | `sha256:e38e277944fab5b019177455679ffc4fdb2b19dd7eecf37698e5b6c5e58a1710` |
| Platform manifest digest (linux/arm64/v8) | `sha256:f57f1931cda0e3d1b38196857af019a2c58bad2f5edf6a936266838f54a6e304` |
| Local image configuration id | not reported separately by this host's store |

Measured on the development host on 2026-12-05:

- `docker info` reports `Driver: overlayfs` with
  `driver-type io.containerd.snapshotter.v1`: this host uses the **containerd
  image store**. There, `.Id` is the digest of the manifest or index that was
  pulled, not an image config digest. `.RepoDigests` being byte-identical to
  `.Id` is therefore the expected result, not a defect.
- `docker image inspect swift:6.1 --format '{{json .Descriptor}}'` returns
  `{"mediaType":"application/vnd.oci.image.index.v1+json","digest":"sha256:5dae7088…","size":2625}`.
  The media type is what settles it: this id is an OCI image **index** digest.
- `docker manifest inspect swift@sha256:5dae7088…` **resolves against the
  registry** and returns that index, listing
  `sha256:e38e2779…` for linux/amd64 and `sha256:f57f1931…` for
  linux/arm64/v8. So `5dae7088…` is a genuine, pullable registry digest, and
  `e38e2779…` is its amd64 child — a different level of the same image, not a
  newer build. The original ADR compared an index digest against a
  platform manifest digest and read the difference as a rebuild.

Therefore `verification.dockerImageDigest` in this repository's own
`.apex/config.json` is now pinned to `sha256:5dae7088…`: the index digest of
the image this round's verification actually ran in, confirmed against the
registry. `scripts/swift-docker.sh` still names the tag, so the override
`APEX_SWIFT_IMAGE` keeps working; `apex doctor` is what reports a drift,
marking the image `incompatible` when the local one is not the pinned one.

`EnvironmentProbe.imageIdentityNotes` implements exactly this rule and is unit
tested against all five shapes, including the classic image store, where `.Id`
is a config digest, no descriptor explains the equality, and the probe says the
value **cannot be established** as pullable rather than calling it invalid.

What remains unreproducible: the registry tag `swift:6.1` is mutable, so a
machine that pulls it later may get a different index. The pin above turns that
into a reported mismatch instead of a silent substitution. It does not let that
machine obtain this exact image if Docker Hub stops serving the digest, and
APEX still pulls nothing by itself.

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
