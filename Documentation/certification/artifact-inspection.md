# Artifact inspection

`apex certify inspect <artifact>` reads one built artifact. It needs no
project: an artifact is a file.

```sh
apex certify inspect build/MyApp.ipa
apex certify inspect build/app-release.apk --expect-composition react_native
apex certify inspect build/MyApp.xcarchive --json
```

## The safety model, which is structural

**Nothing is extracted. Nothing is executed. Nothing is written.**

There is no `unzip`, no write to a path taken from an entry name, no symbolic
link followed, and no temporary directory. The reader opens the file, parses
the central directory, and reads **stored** entries at bounded offsets.

That removes most of the classic archive attacks by construction rather than by
a check. A traversing entry name has nowhere to traverse to, because no path
from an archive is ever used to write. A symbolic link is a name and a mode in
a table nobody acts on. A zip bomb cannot expand, because nothing is inflated.

What remains possible is a consumer reading APEX's report and then extracting
the archive themselves, or APEX attributing bytes to the wrong name. Both are
what the findings below address.

## The thirteen archive defects

| Defect | Unsafe to extract | What it is |
| --- | --- | --- |
| `path_traversal` | yes | a `..` path component |
| `absolute_path` | yes | a name beginning `/` |
| `windows_absolute_path` | yes | `C:\…` or a UNC `\\server\share` name |
| `duplicate_entry` | yes | two entries with one name; which a consumer gets is undefined |
| `symlink` | yes | an entry whose Unix mode is `S_IFLNK` |
| `entry_count_exceeded` | yes | more entries than the bound; the directory is not read |
| `uncompressed_size_exceeded` | yes | a declared expansion over the bound |
| `compression_ratio_exceeded` | yes | a declared ratio over 2000:1 |
| `unsafe_entry_name` | yes | a control character, an escape sequence, a newline |
| `malformed_metadata` | yes | no EOCD, a truncated record, a ZIP64 locator pointing nowhere |
| `archive_too_large` | yes | the file or its central directory is over the bound |
| `inconsistent_metadata` | yes | the central directory and the file disagree |
| `nested_archive` | no | an entry that is itself an archive. APEX does not descend |

An artifact carrying any of the twelve is **inventoried in full and its
contents are not read**, and `apex certify inspect` exits 1. The reason is
attribution: an archive whose entry names cannot be trusted is one whose bytes
cannot be attributed to a name, so reading `Payload/App.app/Info.plist` out of
it would be reading bytes that may belong to something else.

`nested_archive` is an observation. A plugin bundle legitimately carries one.

## Four bounds

| Bound | Default | Why |
| --- | --- | --- |
| archive size | 2 GiB | beyond this, the metadata read alone is a cost |
| central directory | 16 MiB | the one allocation driven by the archive's own claim |
| entry count | 100,000 | an IPA has thousands; a million is an attack |
| entry read | 4 MiB | one entry's bytes, for a plist or a Mach-O header |

Every size, CRC and permission bit in the inventory is **what the archive's
writer declared**. A ratio-based refusal catches an archive that admits its
expansion, not one that understates it, because nothing was inflated to check.

## Reading an entry's bytes

Only stored (method 0) entries. For each, the reader re-reads the **local file
header** at the offset the central directory gave, and refuses if the name
there disagrees with the name in the directory. That mismatch is the one way an
archive could get APEX to attribute bytes to a name they do not belong to.

A deflated entry is reported as not read, naming the method. APEX implements no
DEFLATE decoder: see
[ADR 0021](../decisions/0021-certification-module-architecture.md).

## Apple artifacts

| Form | Bundle located at |
| --- | --- |
| `.ipa` | `Payload/<Name>.app/` |
| `.xcarchive` | `…/Products/Applications/<Name>.app/` |
| `.app` | the directory itself |

An `.app` directory is walked rather than unzipped. The walk skips symbolic
links and anything resolving outside the bundle root.

Read from it: the bundle identifier, name, marketing version and build version
from an **XML** `Info.plist`; `Frameworks/` entries; `PlugIns/*.appex` and
`Watch/*.app`; the main executable's Mach-O header; the presence of
`_CodeSignature/`, `embedded.mobileprovision` and `PrivacyInfo.xcprivacy`.

A **binary** `Info.plist` yields no identity. `plutil -convert xml1` is the
owner action, and it is in the report.

### The Mach-O reader

Reads the fat header and each slice's Mach header and load commands. Reports
the architecture, the file type, the platform from `LC_BUILD_VERSION` or
`LC_VERSION_MIN_*`, and the declared minimum OS version.

`arm64` and `arm64e` are reported separately. **An architecture is not a
platform**: an `arm64` slice may target iOS, a device, a simulator or macOS,
and only the load command says which. No symbol is read, no code signature
blob is read, no entitlement is read, and nothing establishes that the binary
runs anywhere.

A truncated or non-Mach-O file reads as nothing rather than as an empty image.

## Android artifacts

| Form | Manifest at | DEX at | Libraries at |
| --- | --- | --- | --- |
| `.apk` | `AndroidManifest.xml` | `classes*.dex` | `lib/<abi>/` |
| `.aab` | `base/manifest/AndroidManifest.xml` | `base/dex/` | `base/lib/` |

Read: the DEX inventory, the ABI inventory, the resource table's presence and
the `res/` entry count, the bundle's modules, and both signing structures.

**Not read:** the application id, version code, version name, requested
permissions and `android:debuggable`, because they live in a binary or protobuf
manifest APEX does not decode. See
[android-build-integration.md](android-build-integration.md).

## Runtime composition

`--expect-composition native_only|react_native|flutter|hybrid` compares what
the project declared against what the artifact's entries show.

| Verdict | Means |
| --- | --- |
| `consistent` | a signal agrees with the declaration |
| `inconsistent` | a signal contradicts it |
| `inconclusive` | the declaration is `native_only` and no signal contradicts it |
| `not_declared` | nothing was declared |

A declared `native_only` with no signal is **inconclusive, never consistent**:
a cross-platform runtime can be statically linked into the main binary, which
APEX does not decode, so absence of a signal is not proof of absence.

A hybrid composition is not a defect. `--approved-framework` names the embedded
frameworks a policy allows, and anything else is listed as unexpected — named,
not condemned.

## Terminal safety

Every value out of an artifact — an entry name, a bundle identifier, an ABI
directory — is sanitized before it reaches a terminal. An entry name carrying
`ESC [ 2 J` cannot clear the reader's screen, an OSC 8 sequence cannot make
report text a hyperlink, and a right-to-left override cannot reorder a line.

For anything that will be processed further, use `--json`: it carries the bytes
faithfully, escaped as JSON, which is what a data format should do.
