# Kotlin, Android and Kotlin Multiplatform support

What APEX does today, and what it does not. Read the second column of every
table as carefully as the first.

## Status in one table

| Capability | State |
| --- | --- |
| Kotlin/Gradle project discovery | implemented, executed |
| Android project discovery | implemented, executed |
| Kotlin Multiplatform discovery | implemented, executed |
| Mixed Swift + Kotlin repositories | implemented, executed |
| Gradle Wrapper inspection (`kotlin.gradle.wrapper`) | implemented, **executed, passing** |
| JVM, Kotlin, Gradle, Android SDK diagnostics | implemented, executed |
| JUnit XML test-evidence reading | implemented, executed against real report files |
| Standalone Kotlin compilation (`kotlin.compile`) | implemented, **not executed**: no `kotlinc` on this host |
| Gradle compilation (`kotlin.gradle.compile`) | implemented, **not executed**: no Gradle on this host |
| Gradle test execution (`kotlin.gradle.test`) | implemented, **not executed**: no Gradle on this host |
| Android compilation, variants, Lint, APK/AAB inspection | **not implemented** |
| Instrumentation tests, physical devices | **not implemented** |
| Kotlin/Native, KMP target verification | **not implemented** |

"Not executed" means the code exists, is covered by deterministic tests against
recorded tool output and real report files, and has never run against a real
Kotlin toolchain here. That is a weaker claim than "works", and APEX reports it
as `unsupported` with the blocker named rather than as a pass. The blocker and
the smallest bootstrap that clears it are in
[ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md).

Nothing in this list is a placeholder that returns success. Android and KMP
verification are absent, not stubbed.

## Discovery

One walk of the repository, shared with Swift discovery, produces components.
A **component** is one independently buildable part of the repository, and each
source file belongs to exactly one of them.

Observed, as files:

| Signal | What it establishes |
| --- | --- |
| `settings.gradle`, `settings.gradle.kts` | a Gradle build root |
| `build.gradle`, `build.gradle.kts` | a Gradle module. What it builds is a separate question |
| `gradle.properties`, `gradle/libs.versions.toml` | Gradle is in use. Neither declares a component |
| `gradlew`, `gradlew.bat`, `gradle/wrapper/gradle-wrapper.properties`, `gradle-wrapper.jar` | a wrapper, recorded with its distribution URL, declared checksum and JAR size |
| `AndroidManifest.xml` | an Android module. Attributed to the **nearest** Gradle component above it |
| `pom.xml` | Maven. Detected only: APEX has no Maven adapter and verifies nothing there |
| `.kt`, `.kts`, `.java` | source languages |

Inferred, and marked as inferred:

- `src/main`, `src/commonMain`, `src/jvmMain`, `src/androidMain`, `src/iosMain`
  and friends are production source sets; `src/test`, `src/androidTest`,
  `src/commonTest`, `src/jvmTest`, `src/iosTest` are test source sets.
- Two or more multiplatform source-set directories with no visible plugin
  declaration infer a multiplatform module, recorded with basis `inferred`.

Read as text, never evaluated:

- Build scripts are read up to 512 KiB and searched for plugin markers
  (`com.android.application`, `com.android.library`,
  `kotlin("multiplatform")`, the Kotlin JVM and Android plugin ids).
  **A plugin applied from a convention plugin, a version catalog alias
  resolved at evaluation time, or inside a condition is invisible.** An absent
  marker is never reported as proof of absence, and `apex inspect` says so in
  its notes.

Never done during inspection:

- No Gradle, no `gradlew`, no manifest evaluation, no task listing, no
  dependency resolution, no network.

## The four checks

### `kotlin.gradle.wrapper`

Reads the wrapper configuration. Executes nothing, so it runs anywhere.

- **failed** when a Gradle component has no wrapper at all, or a wrapper
  declares no `distributionUrl`, or declares a `http://` one.
- **passed** with warnings for a missing `distributionSha256Sum`, a missing
  `gradle-wrapper.jar` or a missing `gradlew`.

A declared checksum is not a verified checksum. Gradle verifies it when it
downloads; APEX downloaded nothing and says so in its limitations.

### `kotlin.compile`

Compiles Kotlin with `kotlinc` directly, with no Gradle.

Sources come from `verification.kotlin.standaloneSources` when configured.
Otherwise APEX selects Kotlin files whose every import resolves against
`kotlin.`, `kotlinx.coroutines`, `java.`, `javax.` or `jdk.`, and records a
reason for every file it skipped. `.kts` files are not compiled.

Classes go to a scratch directory under the system temporary directory, never
into the project. `kotlinc` exiting 0 while producing no `.class` file is
**inconclusive**, not a pass.

A file whose dependency APEX cannot resolve is **skipped with its unresolved
import named**. It is not a defect in the source and is not reported as one.

### `kotlin.gradle.compile` and `kotlin.gradle.test`

Both run Gradle tasks, and both require authorization.

**APEX runs no task you did not name.** There is no default, and
`compileKotlin` is not assumed to exist: a Kotlin Multiplatform build may only
have `compileKotlinJvm`, and an Android build has per-variant tasks such as
`compileDebugKotlin`. With nothing configured the check is `not_executed` and
names the setting.

```json
{
  "verification": {
    "allowBuildExecution": false,
    "allowTestExecution": false,
    "kotlin": {
      "gradleCompileTasks": [":app:compileDebugKotlin"],
      "gradleTestTasks": [":app:testDebugUnitTest"],
      "testResultDirectories": ["app/build/test-results/testDebugUnitTest"],
      "offline": true,
      "allowProjectWrapper": false
    }
  }
}
```

Gradle's own task states are read from its output and are not interchangeable:

| Gradle printed | Did work? |
| --- | --- |
| `> Task :x` | yes |
| `> Task :x UP-TO-DATE` | no |
| `> Task :x FROM-CACHE` | no |
| `> Task :x NO-SOURCE` | no |
| `> Task :x SKIPPED` | no |
| `> Task :x FAILED` | it tried and failed |

**`BUILD SUCCESSFUL` is not proof that anything was compiled or run.** A build
where every requested task was `UP-TO-DATE` is `inconclusive`.

Test counts come from JUnit XML, never from Gradle's console output:

- a report whose modification time precedes the run's start is **stale** and
  contributes nothing; the count stays unknown rather than becoming zero;
- the same suite in a per-suite file and in a `testsuites` roll-up is counted
  **once**;
- `skipped` cases are **excluded** from the executed count;
- an unknown total stays unknown; it is never converted to zero;
- a report recording failures makes the check **failed** even when Gradle
  exited 0;
- zero executed tests is **inconclusive**, never a pass.

Where provenance cannot be established, the result is `inconclusive`.

## The security boundary

Running Gradle executes the build script, every plugin it applies, and any code
those load. Treat it exactly as you would `curl | sh` on that repository.

| Control | What it is, and is not |
| --- | --- |
| `--allow-build` / `--allow-test` | consent. Not containment |
| `allowProjectWrapper` | a second, separate opt-in. The wrapper runs a distribution the project names and may download it |
| `--offline` by default | fewer network fetches. **Not an operating-system network sandbox**: the build can still open sockets |
| `--no-daemon` | no long-lived Gradle daemon. **Does not guarantee** that every descendant, such as a Kotlin compile daemon or a test JVM, has exited |
| `--console=plain` | parseable output |
| timeout, then SIGTERM then SIGKILL | bounds the direct child. Descendants may survive it |
| wrapper inspection | reads the distribution URL, the declared checksum and the JAR's size. It does **not** verify the JAR's contents |

APEX's subprocess runner is **not a sandbox** and is never described as one.
For an untrusted repository, run APEX inside a container with no network and no
credentials; `scripts/swift-docker.sh` is the pattern.

## What APEX will not install

Not Java, not Kotlin, not Gradle, not an Android SDK component, not a Gradle
distribution, not a container image. `apex doctor` reports what is missing and
the command you would run. You run it.
