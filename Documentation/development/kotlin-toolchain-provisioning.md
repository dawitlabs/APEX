# Provisioning a Kotlin toolchain for APEX

**None of this has been run on the development host.** Round 02.1 asked for
authorization to download roughly 300 MB of toolchain artifacts and did not
receive it, so every command below is written, checksummed and reviewed but
unexecuted. The claims APEX makes about Kotlin are exactly the ones
[ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md) allows: the wrapper
check runs, and the three toolchain checks report `unsupported` with their
blocker named.

This document exists so that whoever does have authorization runs the right
versions in the right order, rather than reaching for the latest of everything.

## What the host already has

Measured on the development host on 2026-12-05, not assumed:

| Tool | State |
| --- | --- |
| `java`, `javac` | present, Temurin 21.0.13.1 at `~/.local/share/jdk/jdk-21.0.13.1+2` |
| `kotlinc` | absent |
| `gradle` | absent |
| `~/.gradle`, `~/.m2` | do not exist: no dependency cache of any kind |
| `swift`, `swiftc` | absent; APEX builds in the `swift:6.1` container |
| Android SDK | `~/Android/Sdk` holds `cmdline-tools` only |

The JVM half is therefore already satisfied. What is missing is the Kotlin
compiler, Gradle, and the Maven artifacts a Gradle build resolves.

## The version matrix, and why these versions

Picked from the vendors' own compatibility documents, not by recency:

| Component | Version | Why this one |
| --- | --- | --- |
| JDK | Temurin 21 | Already installed. Gradle runs its own daemon on Java 21 from Gradle 8.5 onward. |
| Kotlin compiler | 2.1.0 | The version `Fixtures/KotlinOnlyProject/build.gradle.kts` already declares, so the standalone compiler and the Gradle plugin are one release. |
| Kotlin Gradle plugin | 2.1.0 | Same release. Fully supported range is Gradle 7.6.3 through 8.6. |
| Gradle | 8.6 | The newest Gradle that KGP 2.1.0 lists as fully supported. |

Gradle 8.14 was what the fixture's wrapper pinned before this round, which is
**outside** KGP 2.1.0's supported range; it was corrected to 8.6 along with its
checksum.

## Checksums

Fetched from the vendors' published checksum files on 2026-12-05 and recorded
here so a download can be verified before it is unpacked:

| Artifact | SHA-256 |
| --- | --- |
| `gradle-8.6-bin.zip` | `9631d53cf3e74bfa726893aee1f8994fee4e060c401335946dba2156f440f24c` |
| `kotlin-compiler-2.1.0.zip` | `b6698d5728ad8f9edcdd01617d638073191d8a03139cc538a391b4e3759ad297` |

The fixture's wrapper carried
`61ad310d3c02e4e25b8c4b9e1ba5e2d0e5a3c8f4b1e9d7a6c5b4a3928170655f` as the
checksum for `gradle-8.14-bin.zip`. Gradle publishes
`61ad310d3c7d3e5da131b76bbf22b5a4c0786e9d892dae8c1658d4b484de3caa`. The two
share their first ten hex digits and then diverge, which is the signature of a
value invented from a real one's prefix. A wrapper carrying it would have
refused the distribution it names. Verifying a checksum against the vendor is
the only way to catch that, and it is why this table exists.

## Provisioning, step by step

Nothing here needs root, and nothing is installed system-wide. Everything lands
under one directory that `.gitignore` excludes.

```sh
cd /path/to/APEX
mkdir -p Toolchains && cd Toolchains

# 1. Gradle 8.6
curl -fSL -o gradle-8.6-bin.zip \
  https://services.gradle.org/distributions/gradle-8.6-bin.zip
echo "9631d53cf3e74bfa726893aee1f8994fee4e060c401335946dba2156f440f24c  gradle-8.6-bin.zip" \
  | sha256sum -c -
unzip -q gradle-8.6-bin.zip

# 2. Kotlin 2.1.0
curl -fSL -o kotlin-compiler-2.1.0.zip \
  https://github.com/JetBrains/kotlin/releases/download/v2.1.0/kotlin-compiler-2.1.0.zip
echo "b6698d5728ad8f9edcdd01617d638073191d8a03139cc538a391b4e3759ad297  kotlin-compiler-2.1.0.zip" \
  | sha256sum -c -
unzip -q kotlin-compiler-2.1.0.zip      # unpacks to ./kotlinc

# 3. The JDK already on this host, linked rather than copied
ln -sfn ~/.local/share/jdk/jdk-21.0.13.1+2 jdk
```

Expect roughly 300 MB downloaded and about 600 MB on disk once unpacked.

## Warming the dependency cache, once, with network

Gradle's `--offline` stops dependency resolution reaching a repository. **It is
not a network sandbox**: build logic can still open a socket. So the cache is
filled in one deliberate online step, into a Gradle home that belongs to this
repository and to nothing else, and every APEX run afterwards is offline.

```sh
cd /path/to/APEX
export GRADLE_USER_HOME="$PWD/Toolchains/gradle-home"
export PATH="$PWD/Toolchains/gradle-8.6/bin:$PWD/Toolchains/kotlinc/bin:$PATH"
export JAVA_HOME="$PWD/Toolchains/jdk"

# The one networked command. It resolves the Kotlin Gradle plugin, the Kotlin
# standard library and the JUnit platform into GRADLE_USER_HOME.
cp -r Fixtures/KotlinOnlyProject /tmp/kotlin-warm
gradle --project-dir /tmp/kotlin-warm --no-daemon --console=plain test
```

An isolated `GRADLE_USER_HOME` is not optional. `~/.gradle` can hold
credentials and an `init.gradle` that runs on every build; pointing Gradle at a
directory this repository owns keeps both out of the picture.

## Running it inside the container

APEX itself is built and tested in `swift:6.1`, which has no JVM. Mount the
toolchains read-only and put them on `PATH`:

```sh
docker run --rm \
  --user "$(id -u):$(id -g)" --env HOME=/tmp \
  --network=none \
  --volume "$PWD:/workspace" \
  --volume "$PWD/Toolchains:/toolchains:ro" \
  --env JAVA_HOME=/toolchains/jdk \
  --env GRADLE_USER_HOME=/workspace/Toolchains/gradle-home \
  --env PATH=/toolchains/gradle-8.6/bin:/toolchains/kotlinc/bin:/toolchains/jdk/bin:/usr/bin:/bin \
  --env APEX_REQUIRE_KOTLIN_INTEGRATION=1 \
  --workdir /workspace \
  swift:6.1 nice -n 19 swift test
```

`--network=none` is what makes "offline" mean offline rather than
"Gradle was asked to behave". `APEX_REQUIRE_KOTLIN_INTEGRATION=1` turns a
missing toolchain into a test failure, so a mount that silently did not work
cannot leave a green run behind. A read-only mount of one directory is the only
host path exposed: no home directory, no Docker socket, no credentials.

## Then the real verification

```sh
APEX=.build/release/apex

# Standalone compilation: Valid.kt must pass; SyntaxInvalid.kt and
# TypeInvalid.kt must fail with real kotlinc diagnostics.
$APEX verify Fixtures/KotlinOnlyProject --checks kotlin.compile --no-save

# Gradle compile and test, offline, with the tasks named explicitly.
# APEX guesses no task: set these in .apex/config.json first.
#   verification.kotlin.gradleCompileTasks = ["compileKotlin"]
#   verification.kotlin.gradleTestTasks    = ["test"]
$APEX verify <project> --checks kotlin.gradle.compile,kotlin.gradle.test \
  --allow-build --allow-test
```

The outcomes to insist on, because each is a way a green run can mean nothing:

| Situation | Required outcome |
| --- | --- |
| A task Gradle reports `UP-TO-DATE` or `FROM-CACHE` | `inconclusive`, never `passed` |
| A task Gradle reports `NO-SOURCE` or `SKIPPED` | `inconclusive` |
| `BUILD SUCCESSFUL` with no requested task named | `inconclusive` |
| A test task that executed with zero tests | `inconclusive` |
| JUnit XML older than the run's start | ignored, and the run reported as having no fresh report |
| Gradle exit 0 while the reports record failures | `failed` |

Those paths are covered today by deterministic tests against recorded Gradle
output and real JUnit XML files. What a real toolchain adds is proof that
Gradle's console output and report layout are what those tests assume. Until
then the adapter is *implemented and unit-tested*, not *executed*, and the
difference is the whole reason this file is not written in the past tense.

## What APEX never does

- It installs nothing: no `apt-get`, no SDK manager, no `docker pull`, no
  Gradle distribution download. `apex doctor` names what is missing and the
  command the operator would run.
- It does not run a project's `gradlew` unless
  `verification.kotlin.allowProjectWrapper` is set, because a wrapper script
  and its JAR are project-controlled code that fetches a distribution the
  project names.
- It opens no network connection of its own, in any check, ever.
