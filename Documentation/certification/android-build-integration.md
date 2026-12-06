# The Kotlin and Android lane

**Nothing here has been executed on this host.** There is no `kotlinc`, no
Gradle, no Android SDK platform and no `build-tools`. The host does have a JDK
on `PATH`, which is the one asymmetry, and it buys nothing without a Kotlin
compiler; the `swift:6.1` container the suite runs in has no JVM at all. Four
Kotlin tests report as skipped for exactly this reason
([ADR 0010](../decisions/0010-kotlin-toolchain-strategy.md)).

Every command below was written from vendor documentation and has not been
validated against an installed toolchain. Run `apex certify plan .` on a
machine with the SDK to see which steps it can do.

## The blocker, precisely

`apkanalyzer` is on this host's `PATH` and **cannot run**:

```
java.lang.IllegalStateException: Cannot locate latest build tools
```

`~/Android/Sdk` holds `cmdline-tools` and nothing else: no `platforms`, no
`build-tools`. Command-line tools alone are not an Android SDK. This is the
single install that would let APEX read an APK's application id, version code,
version name and `android:debuggable` flag, and it is the owner's to run:

```sh
sdkmanager --list_installed
sdkmanager 'platform-tools' 'platforms;android-35' 'build-tools;35.0.0'
```

APEX downloads nothing and installs nothing.

## Gradle, and why the task names are yours

```sh
gradle --version
gradle -q tasks --all
```

APEX assumes no variant and no task name. Android projects have build types,
product flavours and the variants their product is multiplied into, and nothing
generalises:

```sh
gradle :app:compileReleaseKotlin
gradle :app:testReleaseUnitTest
gradle :app:assembleRelease
gradle :app:bundleRelease
gradle :app:connectedAndroidTest
```

**A cached, skipped, up-to-date or NO-SOURCE task is not an execution.** Gradle
reports all four as success, and APEX will not count one as evidence that
anything ran. `ApexKotlin`'s `GradleOutputParser` already distinguishes them,
and the same rule applies to anything recorded in a release candidate: an
executed count must come from a task that actually executed.

### The wrapper

`./gradlew` is a script and a jar the **project** controls. Running one
executes project code, so APEX will not run a wrapper without explicit
authorization. A wrapper with no `distributionSha256Sum` in
`gradle-wrapper.properties` downloads a Gradle distribution it does not verify;
Sentinel's supply-chain rules already report on that, and it is worth fixing
before wiring a wrapper into a release gate.

## Signature verification

```sh
apksigner verify --verbose --print-certs app-release.apk
```

Two signing structures exist and APEX reports the presence of each:

| Structure | Where | What its presence means |
| --- | --- | --- |
| v1 (JAR) | `META-INF/*.RSA`, `.DSA`, `.EC` | a JAR signature is present |
| v2/v3 (APK Signature Scheme) | an `APK Sig Block 42` magic before the central directory | a signing block is present |

Neither is a verified signature. Verifying either means computing digests over
the archive and validating a certificate chain, which is `apksigner`'s job.
Without it the state is `verification_unavailable` and `signature_verified`
reports `unsupported`, which fails a mandatory gate.

## An AAB is not an APK

```sh
bundletool validate --bundle app-release.aab
bundletool build-apks --bundle app-release.aab --output out.apks --mode universal
apksigner verify --verbose out/universal.apk
```

An Android App Bundle is an **upload format**. Play generates and re-signs the
APKs a device installs, so a signature or an inventory taken from an AAB does
not describe what any device receives. Verify the generated APKs, not the
bundle, and remember that nothing local establishes Play acceptance.

## The manifest is not decoded, and will not be

Inside an APK, `AndroidManifest.xml` is binary XML (AXML). Inside an AAB it is
protocol buffers. **APEX decodes neither** — not partially, not heuristically,
not by scanning for recognisable strings.

So an Android artifact yields **no** application id, **no** version code,
**no** version name, **no** requested permissions and **no** debuggable flag,
and the report says so rather than guessing. The permission source is
`not_read`, which means neither presence nor absence of any permission is
established.

The reason is a specific one: a guessed binary decoder produces a confident
`android:debuggable` that can be wrong, and a wrong one is exactly the kind of
answer somebody ships on. The owner action is one command, listed above.

A packaged manifest is also the **merged** manifest, which is not the
`AndroidManifest.xml` in the repository: Gradle merges library manifests,
applies build-type overlays and substitutes placeholders. `ApexKotlin`'s
`AndroidManifestReader` reads the source manifest and says the same thing in
its own limitations.

## What APEX does read, on any host

| Read | From |
| --- | --- |
| DEX inventory | `classes*.dex`, or `base/dex/` in a bundle |
| native ABIs | `lib/<abi>/`, or `base/lib/` |
| packaged resources | `resources.arsc` / `base/resources.pb`, and the `res/` entry count |
| bundle modules | the top-level directories of an AAB |
| signing structures | `META-INF/*.RSA`, and the APK signing block magic |
| archive safety | the ZIP central directory |

An absent `lib/` directory is **not** evidence of a pure-Java application:
native code can arrive in a split APK or a dynamic feature module.
