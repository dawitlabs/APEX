# Instrumentation examples

Three minimal producers. **Only the first has ever been compiled or run.**

| File | Language | State on the host this was built on |
| --- | --- | --- |
| [`Tests/ApexTests/PortableProducerExample.swift`](../../Tests/ApexTests/PortableProducerExample.swift) | Swift, no platform SDK | **Compiled and executed.** It lives in the test target so that this claim can be true: `PortableProducerTests` drives it through a committed checkout, a cancelled one, a suppressed haptic and a declared gap, and verifies each trace it writes |
| [AppleUIKitInstrumentation.swift](AppleUIKitInstrumentation.swift) | Swift + UIKit, AVFoundation, CoreHaptics | **Uncompiled, unexecuted.** No Xcode, no iOS SDK, no simulator |
| [AndroidComposeInstrumentation.kt](AndroidComposeInstrumentation.kt) | Kotlin + Compose, ExoPlayer | **Uncompiled, unexecuted.** No `kotlinc`, no Gradle, no JVM |

The second and third are reference sketches showing where each trace event
belongs in a platform's own callbacks. They have never been built, so they may
not compile as written: treat them as documentation with syntax highlighting.
[ADR 0010](../../Documentation/decisions/0010-kotlin-toolchain-strategy.md)
records why this host cannot do better, and
[AGENTS.md](../../AGENTS.md) records that "implemented" and "works" are
different words.

None of them is a library. Your application links nothing of APEX's: each file
is a few dozen lines to copy and adapt, with no dependency, no network and no
telemetry.
