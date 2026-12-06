# The Apple lane

What verifying an Apple release actually takes, what APEX does, and what it
refuses to do.

**Nothing in this document has been executed on this host.** There is no macOS,
no Xcode, no iOS SDK, no simulator runtime, no `codesign` and no device. Every
command here was written from vendor documentation and has **not** been
validated against an installed toolchain. `apex certify plan` says the same
thing in its own output, and both statements are there because a command that
looks verified and is not is worse than one labelled unverified.

Run `apex certify plan .` on a Mac to see which steps that machine can do.

## What APEX will and will not run

| | |
| --- | --- |
| Will read | an `.ipa`, an `.xcarchive`, an `.app` bundle, an XML `Info.plist`, a Mach-O header, the presence of `_CodeSignature`, `embedded.mobileprovision` and `PrivacyInfo.xcprivacy` |
| Will run, with explicit authorization | nothing in this round. `apex certify` spawns no build and no test |
| Will never run | a store submission, an upload, a signing operation, a keychain read, a certificate creation, a provisioning change |

An Xcode build phase, a run script and a CocoaPods post-install hook are
executable code the project controls. APEX does not run them, and a future
round that does will require explicit authorization the way `apex verify
--allow-build` already does.

## The steps, in order

### 1. A macOS host

Xcode runs only on macOS. A hosted macOS runner is billed per minute; an Apple
Developer Program membership is 99 USD a year and is needed for device
provisioning and distribution. `apex certify plan` labels both as
`paid_service` so nobody follows the plan into a bill.

```sh
sw_vers
```

### 2. Xcode, the SDK and a simulator runtime

```sh
xcode-select -p
xcodebuild -version
xcodebuild -showsdks
xcrun simctl list runtimes
```

Record `xcodebuild -version` with every piece of evidence. A build and a test
run from different Xcode versions are different toolchains.

### 3. The project's own scheme, destination and configuration

```sh
xcodebuild -list -json -project MyApp.xcodeproj
xcodebuild -list -json -workspace MyApp.xcworkspace
xcodebuild -showdestinations -scheme MyApp
```

APEX assumes no scheme name, no configuration name and no destination. No two
Xcode projects agree on them, and a tool that guessed would be wrong on most
projects and confidently wrong on the rest.

### 4. Dependencies, resolved by their own tool

```sh
pod --version
pod install --repo-update          # CocoaPods: then build the .xcworkspace
```

APEX does not install pods, does not resolve SwiftPM dependencies implicitly,
and does not migrate a CocoaPods project to SwiftPM. All three change the
project.

Commit `Podfile.lock` and `Package.resolved`. Their digests belong in the
candidate's `source.dependencyLockDigests`, which makes a dependency change
visible without resolving anything.

### 5. The build

```sh
xcodebuild build \
  -scheme MyApp \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -resultBundlePath build.xcresult
```

Record it as the candidate's `build` block: `buildSystem: "xcodebuild"`, the
configuration, the target, the toolchain, the outcome, and
`producedArtifactDigest`. That last field is what ties the build to the
artifact; without it `artifact_correspondence` cannot pass.

### 6. Tests, and a result bundle

```sh
xcodebuild test \
  -scheme MyApp \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -resultBundlePath test.xcresult

xcrun xcresulttool version
xcrun xcresulttool get test-report summary --path test.xcresult --format json
xcrun xcresulttool get test-report tests  --path test.xcresult --format json
```

### The XCResult boundary

APEX **does not parse XCResult in this round**, and will not claim support for
a format it has not run against a real bundle. The reason is specific rather
than cautious: `xcresulttool`'s JSON schema has changed between Xcode versions,
the legacy `--format json` path was deprecated in favour of the newer
`get test-report` subcommands, and a parser written from documentation against
a format nobody here can produce is a parser that reports confident counts from
a shape that may not exist.

So the supported route is to extract the counts with `xcresulttool` on the Mac
that produced the bundle, and hand them in:

```sh
xcodebuild test -scheme MyApp -resultBundlePath test.xcresult \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -enableCodeCoverage NO
# JUnit XML is the portable interchange APEX does read
apex certify import . --file build/reports/junit.xml --save
```

Record `xcresulttool version` alongside. When APEX does read result bundles, it
will be after running against real ones, and it will name the versions it was
tested on.

A simulator result is a simulator result. It does not satisfy
`physical_device_testing`, and nothing in APEX will describe it as a device
measurement.

### 7. Signature and entitlements

```sh
codesign --verify --deep --strict --verbose=2 MyApp.app
codesign -d --entitlements :- MyApp.app
codesign -dvv MyApp.app
security cms -D -i MyApp.app/embedded.mobileprovision
```

Eight distinctions matter here, and the evidence model keeps each one:

1. **A signature structure present** is not a verified signature.
   `_CodeSignature/CodeResources` means a signing tool ran.
2. **A verified signature** needs `codesign`, which needs macOS. Without it the
   state is `verification_unavailable` and `signature_verified` reports
   `unsupported`, which fails a mandatory gate.
3. **An entitlement in a source `.entitlements` file** is what somebody asked
   the build for. The `permissionSource` for it is `source_file`.
4. **A signed entitlement** lives in the executable's code-signature blob,
   which APEX does not read. `permissionSource: signed_artifact` is the only
   value authoritative for what ships, and APEX never sets it from a source
   file.
5. **A provisioning profile present** is not a profile inspected.
   `provisioningProfileInspected` is a separate field and is `false` here.
6. **A profile's entitlements** are a ceiling, not the app's entitlements.
7. **Distribution eligibility** is `unknown` unless something established it,
   and no local inspection can: no store API is called.
8. **A team identifier in a profile** is not a statement that the signature
   belongs to that team.

APEX reads no private key, creates no certificate, changes no signing setting
and requests no store credential.

### 8. A device

```sh
xcrun devicectl list devices
xcodebuild test -scheme MyApp -destination 'platform=iOS,id=<udid>'
```

A device farm is billed per device-minute. APEX dispatches nothing to one.

## What APEX reads out of the artifact

| Read | From |
| --- | --- |
| bundle identifier, name, marketing version, build version | the bundle's XML `Info.plist` |
| embedded frameworks | `Frameworks/` entries |
| extensions, watch apps | `PlugIns/*.appex`, `Watch/*.app` |
| architectures, file type, target platform, minimum OS | the main executable's Mach-O header |
| signature structure presence | `_CodeSignature/`, `embedded.mobileprovision` |
| privacy manifest presence | `PrivacyInfo.xcprivacy` |
| archive safety | the ZIP central directory |

**A binary `Info.plist` is not decoded.** Xcode writes binary plists into a
packaged build by default, so this is the common case rather than the rare one,
and the honest consequence is that no identity is read and
`application_identifier` cannot pass. The owner action is one command:

```sh
plutil -convert xml1 -o - Payload/MyApp.app/Info.plist
```

The reasoning is the same as every other refused binary parser in this
repository: see
[ADR 0021](../decisions/0021-certification-module-architecture.md).
