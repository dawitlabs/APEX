# Examples

Every file here is captured from the built `apex` binary on a Linux host with
Swift 6.1.3, inside the pinned `swift:6.1` container. None of it is written by
hand. Where the output shows something absent or unsupported, that is the real
state of the machine it ran on, not an illustration.

| File | What it shows |
| --- | --- |
| [`zero-test-detection.txt`](zero-test-detection.txt) | The failure APEX exists for: `swift test` exits 0 having run no tests, and APEX refuses to call it a pass |
| [`doctor-linux.txt`](doctor-linux.txt) | Capability detection on Linux: Swift available, Apple SDK unsupported, JVM and Kotlin missing |
| [`inspect-apex.txt`](inspect-apex.txt) | Read-only inventory of this repository |
| [`inspect-mixed-repository.txt`](inspect-mixed-repository.txt) | A Swift package and an Android application in one repository, as three components, each source file counted once |
| [`verify-apex.txt`](verify-apex.txt) | APEX verifying itself, with unauthorized checks recorded as not run and the Kotlin checks skipped as out of scope |
| [`verify-kotlin-project.txt`](verify-kotlin-project.txt) | A Kotlin/Gradle project on a host with no JVM, no `kotlinc` and no Gradle |
| [`diff-coverage-loss.txt`](diff-coverage-loss.txt) | Two runs of one project where the second covered less. Nothing failed; the verdict is still REGRESSED |
| [`report-sample.md`](report-sample.md) | The Markdown report, rendered from stored evidence |
| [`report-sample.json`](report-sample.json) | The machine-readable run record, schema version 2 |
| [`help.txt`](help.txt) | The generated help, including the check list read from the adapters the binary ships |

## Regenerating them

```sh
./scripts/swift-docker.sh swift build
./scripts/swift-docker.sh bash /workspace/scripts/generate-examples.sh
```

The script captures each command, its real output and its real exit status. It
writes only to `Examples/` and to a temporary directory: the packages it runs
`swift test` and `swift build` against are copied out of the repository first,
so nothing is left in the working tree.

Do not hand-edit these files. If the output looks wrong, the binary is wrong.

## Notes on what you will see

`doctor-linux.txt` reports `docker` as **missing**. That is correct: these
captures were taken inside the Swift container, which deliberately mounts no
Docker socket. A tool APEX cannot reach is reported as missing rather than
assumed present, which is the point of probing instead of guessing.

It also reports `java`, `javac`, `jdk`, `kotlinc`, `gradle`, `kotlin.native`
and every Android SDK component as **missing**, and
`verify-kotlin-project.txt` shows what APEX does about it: the one Kotlin check
that only reads files passes, and the three that need a toolchain report
`unsupported` or `not_executed` with the blocker named. None of them is
rounded up to a pass. The blocker is documented in
[ADR 0010](../Documentation/decisions/0010-kotlin-toolchain-strategy.md).

`verify-apex.txt` exits **0** while two checks read `NOT RUN`, and the status
line says so: `PASSED (3 passed, 4 skipped, 1 unsupported, 2 not_executed; 7
established nothing)`. Nothing failed, and nothing was claimed about building
or testing either, because neither was authorized.

`swift.typecheck` in that capture reports `11 of 57 discovered Swift files were
type-checked; 46 were skipped with a reason recorded`. That is thin coverage
and it is stated rather than hidden: most of APEX's own files import sibling
modules, which cannot be resolved without the package's build graph.

`diff-coverage-loss.txt` exits **1** with no failing check anywhere in either
run. Four checks that passed in the baseline are absent from the current run,
which is lost assurance. A tool that reported "no failures, all good" here
would be wrong.

`zero-test-detection.txt` is the one to read first. `swift test` exits 0;
`apex verify` exits 1.
