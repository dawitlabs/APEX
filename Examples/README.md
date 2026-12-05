# Examples

Every file here is captured from the built `apex` binary on a Linux host with
Swift 6.1.3. None of it is written by hand, and it is regenerated before a
release. Where the output shows something absent or unsupported, that is the
real state of the machine it ran on, not an illustration.

| File | What it shows |
| --- | --- |
| [`zero-test-detection.txt`](zero-test-detection.txt) | The failure APEX exists for: `swift test` exits 0 having run no tests, and APEX refuses to call it a pass |
| [`doctor-linux.txt`](doctor-linux.txt) | Capability detection on Linux, including Apple SDK reported as unsupported |
| [`inspect-apex.txt`](inspect-apex.txt) | Read-only inventory of this repository |
| [`verify-apex.txt`](verify-apex.txt) | APEX verifying itself, with unauthorized checks recorded as not run |
| [`report-apex.md`](report-apex.md) | The Markdown report, generated from stored evidence |
| [`report-apex.json`](report-apex.json) | The machine-readable run record, schema version 1 |

## Reproducing them

```sh
./scripts/swift-docker.sh swift build
./scripts/swift-docker.sh .build/debug/apex verify /workspace --checks all --allow-manifest
./scripts/swift-docker.sh .build/debug/apex report /workspace --format markdown
```

## Notes on what you will see

`doctor-linux.txt` reports `docker` as **missing**. That is correct: these
captures were taken inside the Swift container, which deliberately mounts no
Docker socket. A tool APEX cannot reach is reported as missing rather than
assumed present, which is the whole point of probing instead of guessing.

`verify-apex.txt` exits **0** while two checks read `NOT RUN`. Nothing failed,
and nothing was claimed about building or testing either, because neither was
authorized. The recommendations name the exact flags that would authorize them.

`zero-test-detection.txt` is the one to read first. `swift test` exits 0;
`apex verify` exits 1.
