# What an APEX certification establishes, and what it does not

Read this before quoting a certification verdict anywhere.

## The one sentence

**An APEX certification pass means the evidence in a release candidate document
satisfies the requirements the project itself declared for one release stage.
It is not approval by Apple or Google, and it is not a statement that the
application works.**

## Not store approval

No store API is called. No application is submitted. No review guideline is
evaluated. No account is contacted. Nothing is uploaded. A `production` pass
says a project's own release policy was satisfied; App Store Review and Play
Console review are separate processes run by other people against criteria APEX
does not implement and does not model.

The phrase "fully certified" is not used about any APEX result, and should not
be used about one.

## Not a signature verification, unless it says so

Four signature states exist and only one of them claims validity:

| State | Means |
| --- | --- |
| `unsigned` | no signing structure was found in the artifact |
| `present` | a signing structure is present: a `_CodeSignature` directory, a `META-INF/*.RSA` pair, an APK signing block |
| `cryptographically_verified` | `codesign` or `apksigner` verified it |
| `verification_unavailable` | a structure is present and this host has no tool to verify it |

Presence means a signing tool ran at some point. It does not establish that the
signature is valid, that it covers the bytes now present, or that it belongs to
any particular team. On a host without `codesign` or `apksigner` the state is
`verification_unavailable`, the `signature_verified` requirement reports
`unsupported`, and that **fails** a mandatory gate.

APEX reads no private key, creates no certificate, changes no signing setting,
requests no store credential and uploads nothing.

## Not a provenance claim

A matching digest establishes **content identity against an expected digest**.
It does not establish who produced the bytes. There is no signer, no issuer and
no certificate anywhere in the digest model, because APEX verifies no signature
over a digest.

Recording a revision, a toolchain, a configuration and a digest together does
not make a build reproducible either. Reproducibility means two independent
builds of the same source produce byte-identical artifacts, which needs a
deterministic toolchain, pinned dependencies, a fixed timestamp and a fixed
build path. APEX records fields; it does not establish that property.

There is no in-toto statement, no SLSA predicate and no Sigstore bundle.

## Nothing is extracted and nothing is executed

The archive reader parses the central directory and reads **stored** entries at
bounded offsets. It writes no file, creates no temporary directory, follows no
symbolic link and runs nothing. A traversing entry name has nowhere to traverse
to, because no path from an archive is ever used to write.

An archive carrying a traversing name, an absolute name, a Windows absolute
name, a duplicate entry, a symbolic link, a declared expansion over the bound,
a compression ratio over the bound, a name with control characters, or
malformed metadata is reported in full and its **contents are not read**: an
archive whose entry names cannot be trusted is one whose bytes cannot be
attributed to a name.

## Three formats are deliberately not decoded

| Not decoded | Consequence | Owner action |
| --- | --- | --- |
| DEFLATE | a compressed entry's contents are reported as not read, naming the method | none; most interesting entries in an IPA and an APK are stored |
| binary property list | no identity is read from the artifact, and `application_identifier` cannot pass | `plutil -convert xml1 Info.plist` |
| binary and protobuf `AndroidManifest.xml` | the application id, version code, version name and **`android:debuggable`** are not read | `aapt2 dump badging <apk>` or `apkanalyzer manifest print <apk>` |

Each is a hand-rolled binary parser over attacker-adjacent input, which is the
same reasoning as [ADR 0020](../decisions/0020-intelligence-evidence-boundary.md).
A wrong `android:debuggable` is exactly the kind of answer somebody ships on.

A packaged manifest is also the *merged* manifest, which is not the
`AndroidManifest.xml` in the repository: Gradle merges library manifests,
applies build-type overlays and substitutes placeholders. The two routinely
differ.

## A Mach-O header is a header

The reader reads the fat header and each slice's Mach header and load commands.
It reports the architecture, the file type, the declared platform from
`LC_BUILD_VERSION` or `LC_VERSION_MIN_*`, and the declared minimum OS version.

It does not read symbols, does not read the code signature blob, does not read
entitlements, and does not establish that the binary runs anywhere. **An
architecture is not a platform**: an `arm64` slice may target iOS, a device, a
simulator or macOS, and only the load command says which.

`arm64` and `arm64e` are reported separately because they are not
interchangeable.

## An app bundle is not an APK

An AAB is an upload format. Play generates and re-signs the APKs a device
installs, so an inventory or a signature taken from an AAB does not describe
what any device receives. Validate the bundle with `bundletool validate` and
verify the generated APKs separately.

## Imported evidence stays imported

A build record, a test count or a signature description that reached APEX as a
document carries no signature and no attestation. It establishes what the
document claims, not that any run produced it. Every report rested on one says
so, on the record and in the limitations.

A policy that will not accept that sets `requireLocalExecution: true`, and then
an imported record does not satisfy the requirement at all.

A JUnit document carries no run identifier, so nothing ties its counts to a
particular build beyond the file's own modification time. Policies that care
set `maximumEvidenceAgeHours`.

## Five outcomes are not a pass

| Outcome | Means | What to do |
| --- | --- | --- |
| `failed` | the evidence contradicts the requirement | fix the thing |
| `incomplete` | the evidence does not exist | produce it |
| `unsupported` | this host cannot produce it | run it on a host that can; `apex certify plan` says which |
| `not_executed` | the thing that would produce it never ran | run it |
| `inconclusive` | the evidence exists and does not settle the question | read the summary; usually a count is unknown rather than zero |

A stage with no requirements **cannot pass**: an empty policy establishes
nothing, so `apex certify gate` fails on one.

## A waiver is not a pass

A waiver records that a requirement did not pass, what its outcome was, who
accepted that, for which stages, and until when. It is applied after the
requirement is judged and only to a result that did not pass, so a waiver can
never change what was established. An expired waiver is reported as not in
force.

## A portable pass is not a native pass

A gate satisfied entirely by portable evidence — a SwiftPM build on the host,
host-process tests, a digest — establishes nothing about compiling the same
sources with Xcode for a device, running them on one, or signing them. Native
compilation, native test execution, device testing and signature verification
are separate requirements, and a policy that does not declare them has not
checked them.

## A simulator is not a device

A simulator has the host's CPU, the host's memory and no thermal or battery
behaviour. The `physical_device_testing` requirement does not accept a
simulator or emulator destination, and nothing in APEX reports a simulator
result as a device result.

## Terminal output

Values read out of an artifact — entry names, bundle identifiers, ABI
directories — are sanitized before they reach a terminal, and APEX's own
styling is the only source of an escape sequence in its output. Use `--json`
for anything that will be processed further; it carries the bytes faithfully,
escaped as JSON, which is what a data format should do.
