# 0011 — A Kotlin developer must not need a Swift compiler

- Status: Accepted
- Date: 2026-12-05

## Context

APEX is written in Swift and will stay written in Swift. Once it verifies
Kotlin, Android and Kotlin Multiplatform projects, most of its users will be
Kotlin developers who have no reason to own a Swift toolchain.

Four toolchain roles were separated in
[ADR 0010](0010-kotlin-toolchain-strategy.md). This ADR is about the second
one: what a user needs installed to **run** APEX.

Today `apex` is built by SwiftPM and dynamically links the Swift runtime. On
Linux that means `libswiftCore.so` and friends must be present, which in
practice means a Swift toolchain or a container. The repository already
documents the failure a host without one produces:

```
error while loading shared libraries: libswiftSwiftOnoneSupport.so:
cannot open shared object file
```

## Decision

The target is **a single statically linked binary per platform**, so that
installing APEX is copying one file.

The mechanism is Swift's official **Static Linux SDK**, which produces a fully
statically linked executable built against musl rather than glibc, with no
external dependencies, not even a C library. It is installed into a toolchain
with `swift sdk install <url> --checksum <sha256>` and used with:

```sh
swift build -c release --swift-sdk x86_64-swift-linux-musl
swift build -c release --swift-sdk aarch64-swift-linux-musl
```

APEX is unusually well suited to it. The SDK's main constraints are that
dynamic linking is unavailable — `dlopen` does not work — and that every
dependency must be a static archive built against musl. APEX has **no
third-party dependencies** ([ADR 0002](0002-no-third-party-dependencies.md))
and **no plugin loading** ([ADR 0004](0004-no-plugin-system.md)), so neither
constraint costs anything. The decision not to have a plugin system turns out
to be what makes static distribution straightforward.

### What was measured in Round 02.1: a glibc host needs no Swift

Before the musl SDK, there is a cheaper option that needs no download at all:
`--static-swift-stdlib` links the Swift runtime and Foundation into the
executable, leaving only the C and C++ runtimes dynamic. It was built and run,
and the result is the headline of this round:

```sh
./scripts/swift-docker.sh swift build -c release --static-swift-stdlib
./.build/release/apex --version          # run on the Arch host, no Swift installed
```

Measured on 2026-12-05. The binary was built in the `swift:6.1` container
(Ubuntu 24.04) and executed on the Arch Linux development host, which has no
Swift toolchain of any kind:

| Fact | Value |
| --- | --- |
| Size | 71 MiB as built, 55 MiB stripped |
| `NEEDED` libraries | `libm.so.6`, `libstdc++.so.6`, `libgcc_s.so.1`, `libc.so.6`, `ld-linux-x86-64.so.2` |
| Swift runtime libraries needed | **none**; `readelf -d` names no `libswift*` |
| Highest glibc symbol version required | `GLIBC_2.38` |
| Highest libstdc++ version required | `GLIBCXX_3.4.30` |

`apex --version`, `apex doctor`, `apex inspect`, `apex init` and `apex verify`
were all run from it on the host, including real subprocess execution:
`doctor` probed `docker`, `git`, `java` and `javac` by executing them, and
reported `swift`, `swiftc` and `swiftpm` as missing, which on that host is the
truth.

So the table's bottom row is now answered for a glibc Linux: **a Kotlin
developer on such a host needs no Swift toolchain and no container.** That was
the adoption barrier this ADR existed to remove.

The limits, stated rather than glossed:

- `GLIBC_2.38` is a floor. The binary runs on Arch, Ubuntu 24.04 and Fedora 39
  or newer. It does **not** run on Ubuntu 22.04 (glibc 2.35) or Debian 12
  (glibc 2.36). glibc is backward compatible, not forward compatible, so a
  binary built on a newer distribution cannot be shipped to an older one. A
  release would have to be built on the oldest distribution it supports.
- It is not static. `ldd` resolves five libraries. Any claim of "static
  linkage" from the flag's name alone would be wrong, which is why the
  `readelf` output above is recorded instead.
- musl and Alpine are still unaddressed: there is no libc-free build.

### Still deferred: the fully static musl build

Installing the Static Linux SDK requires downloading a versioned artifact
bundle from swift.org, which remains unauthorized. The SDK version is tightly
coupled to the toolchain version, so the bundle matching Swift 6.1.3 would have
to be fetched and verified by checksum first.

What is therefore still **unknown** and must be measured before any claim:

- whether APEX builds unmodified under the musl SDK. It uses `Foundation`,
  `Dispatch` and `posix_spawn`-adjacent process APIs; the process layer is the
  part most likely to need work.
- the binary's size. Forum reports describe static musl binaries as
  considerably larger than their glibc equivalents, and APEX has no size
  budget yet.
- whether the container-based test suite passes against a musl build.

No binary is released in this round in any case: no public release, no
Homebrew formula, no package-registry publication. That is a constraint of the
round, not a consequence of this decision.

### What a user needs today

| To do this | You need |
| --- | --- |
| Verify a Swift project | APEX, and the Swift toolchain the project itself needs |
| Verify a Kotlin project | APEX, and a JDK plus Kotlin or Gradle for the project |
| Build APEX from source | Swift 6.1, or the pinned container |
| Run a prebuilt APEX | glibc 2.38 or newer, and nothing else. Intended: nothing at all, via musl |

The middle row is the one that matters: nothing in the Kotlin adapter calls a
Swift compiler for the target project, so the only reason a Kotlin developer
needs Swift today is that APEX is not yet statically linked. That is a
packaging gap, not a design one.

## Consequences

Good:

- The zero-dependency and no-plugin decisions are now load-bearing for
  distribution, which strengthens both.
- The user-facing requirement is stated honestly in the table above rather than
  implied.

- The adoption barrier is gone for a modern glibc Linux, at no download cost,
  and was removed by measuring rather than by deciding.

Costs:

- The glibc floor of 2.38 is inherited from the build host, so releases need a
  build environment chosen for its age, not its convenience.
- `--static-swift-stdlib` is not static linkage, and saying so takes a
  paragraph every time. The musl SDK is what makes the short sentence true.
- Two more build configurations to maintain once it does exist, and a musl
  build is a different platform to test on, not merely a different flag.

Revisit when: downloading the SDK is authorized. The first step is a build, not
a decision.

## Sources

- [Getting Started with the Static Linux SDK](https://www.swift.org/documentation/articles/static-linux-getting-started.html)
- [SE-0342: Statically link Swift runtime libraries by default on supported platforms](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0342-static-link-runtime-libraries-by-default-on-supported-platforms.md)
- [Using the Static Linux SDK produces very large binaries](https://forums.swift.org/t/using-the-static-linux-sdk-produces-very-large-binaries/75583)
