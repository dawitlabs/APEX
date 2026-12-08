#!/usr/bin/env bash
# Regenerates Examples/ from the built binary. Every file there is captured
# output; none of it is written by hand.
#
#   ./scripts/swift-docker.sh bash /workspace/scripts/generate-examples.sh
#   ./scripts/swift-docker.sh bash /workspace/scripts/generate-examples.sh --check
#
# Run it from inside the container, where swift and swiftc exist for APEX to
# invoke. It writes only to Examples/ and to a temporary directory.
#
# --check regenerates into a temporary directory and diffs the result against
# the committed Examples/ and README.md, writing nothing. It is the proof that
# every example came from running the binary: a hand-edited file, or one left
# behind by an older binary, makes it fail.
set -uo pipefail

# Derived from this script's own location, not hardcoded to the container's
# mount point. Both defaults were `/workspace`, which exists only inside
# scripts/swift-docker.sh's container: CI runs a `swift:6.1` container too but
# checks out to its own path, so the step would have failed on the first
# dispatch. Overridable, as before.
REPO="${APEX_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
APEX="${APEX_BINARY:-${REPO}/.build/debug/apex}"
WORK="$(mktemp -d)"
RC_CANDIDATE="${REPO}/Fixtures/ReleaseCandidateProject/.apex/release-candidate.json"
restore() {
    rm -rf "${WORK}"
    [[ -f "${WORK}.candidate" ]] && mv "${WORK}.candidate" "${RC_CANDIDATE}"
    return 0
}
trap restore EXIT

CHECK=0
[[ "${1:-}" == "--check" ]] && CHECK=1

if (( CHECK )); then
    OUT="${WORK}/Examples"
    mkdir -p "${OUT}"
else
    OUT="${REPO}/Examples"
fi

[[ -x "${APEX}" ]] || { echo "build apex first: swift build" >&2; exit 1; }

# Each capture records the command, its real output and its real exit status.
capture() {
    local file="$1"; shift
    {
        printf '$ %s\n' "$*"
        "$@" 2>&1
        printf '\n$ echo $?\n%s\n' "$?"
    } >> "${OUT}/${file}"
}

heading() {
    printf '# %s\n#\n# Normalized for documentation: timestamps, run ids, temporary paths, durations\n# and SwiftPM build progress are placeholders. Outcomes, counts, exit codes,\n# diagnostics, toolchain versions and verification scope are exactly as\n# captured. Prove it: generate-examples.sh --check\n\n' "$2" > "${OUT}/$1"
}

# Documentation normalization, applied only to the files written under
# Examples/. The evidence APEX stores under .apex/evidence is never touched:
# this is a presentation step for documents that have to be byte-identical
# between two runs of the same binary on the same tree.
#
# Replaced: wall-clock timestamps, run identifiers, the temporary directory's
# name, measured durations, SwiftPM's build progress (whose step numbering and
# line order vary run to run), the byte sizes of captured log streams, which
# vary because the logs themselves contain durations of varying length, and the
# git revision each run recorded. An interaction trace's own byte count is
# exempt: it is a committed file, so the figure is deterministic, and blanking
# it made a true number read as a defect.
#
# The age of a fixture's evidence is replaced for the same reason the revision
# is: the fixture's recordedAt is a fixed instant, so "recorded N hours ago"
# grows with real time and the gate goes red roughly every half hour, including
# on the commit that regenerated it. The bound it is compared against, and the
# FAIL it produces, are kept exactly as captured.
#
# The revision is real evidence, and it is replaced anyway because keeping it
# makes --check unsatisfiable rather than strict: a capture that names the
# commit it is committed in cannot exist. Every commit would leave the examples
# stale, including the commit that regenerated them.
#
# Left exactly as captured: every outcome and status word, test, failure and
# skip counts, file tallies, exit codes, diagnostics and their locations,
# toolchain and testing-library versions, target triples, and the scope each
# run covered.
normalize() {
    local file="${OUT}/$1"
    awk '
        /^Building for (debugging|production)\.\.\.$/ { next }
        /^\[[0-9]+\/[0-9]+\]/ { progress = 1; next }
        /^Build complete!/ {
            if (progress) print "<swiftpm build progress normalized away; the build succeeded>"
            progress = 0
            next
        }
        {
            if (progress) { print "<swiftpm build progress normalized away>"; progress = 0 }
            print
        }
    ' "${file}" > "${file}.normalized"
    sed -E -i \
        -e "s|${WORK}|/tmp/<temporary>|g" \
        -e 's|/tmp/tmp\.[A-Za-z0-9]{10}|/tmp/<temporary>|g' \
        -e 's/run-[0-9]{8}T[0-9]{6}Z-[0-9A-Fa-f]{8}/run-<timestamp>-<id>/g' \
        -e 's/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/<run-id>/g' \
        -e 's|logs/[0-9A-Fa-f]{8}([^0-9A-Fa-f]\|$)|logs/<run-id>\1|g' \
        -e 's/-[0-9A-F]{8}\b/-<run-id>/g' \
        -e 's/\b[0-9a-f]{40}\b/<revision>/g' \
        -e 's|^(  git:   ).* @ .*$|\1<branch> @ <revision>|' \
        -e 's/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z/<timestamp>/g' \
        -e 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]+/<timestamp>/g' \
        -e 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} [-+][0-9]{4}/<timestamp>/g' \
        -e 's/"durationSeconds" : [0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?/"durationSeconds" : 0/g' \
        -e 's/"(standardOutputBytes|standardErrorBytes|byteCount)" : [0-9]+/"\1" : 0/g' \
        -e '/^Document:/! s/\(([0-9]+) bytes\)/(0 bytes)/g' \
        -e 's/[0-9]+\.[0-9]{2}s/<duration>/g' \
        -e 's/in [0-9]+\.[0-9]+ \([0-9.]+\) seconds/in <duration>/g' \
        -e 's/after [0-9]+\.[0-9]+ seconds/after <duration>/g' \
        -e 's/\(([0-9]+\.[0-9]+)s\)/(<duration>)/g' \
        -e 's/recorded [0-9]+\.[0-9]+ hours ago/recorded <evidence-age> hours ago/g' \
        "${file}.normalized"
    mv "${file}.normalized" "${file}"
}

heading doctor-linux.txt "What this machine can actually verify. Nothing here is installed by APEX."
capture doctor-linux.txt "${APEX}" doctor "${REPO}"

heading inspect-apex.txt "A read-only inventory of this repository. No manifest, build script or wrapper is executed."
capture inspect-apex.txt "${APEX}" inspect "${REPO}" --limit 4

heading inspect-mixed-repository.txt "One repository holding a Swift package and an Android application. Each source file belongs to exactly one component."
capture inspect-mixed-repository.txt "${APEX}" inspect "${REPO}/Fixtures/MixedRepository"

heading verify-apex.txt "APEX verifying itself. Builds and tests were not authorized, so they are recorded as not run rather than skipped over."
capture verify-apex.txt "${APEX}" verify "${REPO}" --checks all --allow-manifest --no-save

heading verify-kotlin-project.txt "A Kotlin/Gradle project on a host with no JVM, no kotlinc and no Gradle. One check reads files and passes; the rest name their blocker."
capture verify-kotlin-project.txt "${APEX}" verify "${REPO}/Fixtures/KotlinOnlyProject" --checks all --no-save

# The zero-test case runs a real package, in a copy, so nothing is written into
# the repository.
cp -r "${REPO}/Fixtures/ZeroTestsPackage" "${WORK}/ZeroTestsPackage"
heading zero-test-detection.txt "The failure APEX exists for. swift test exits 0 having executed no tests; apex verify exits 1."
(cd "${WORK}/ZeroTestsPackage" && capture zero-test-detection.txt swift test)
capture zero-test-detection.txt "${APEX}" verify "${WORK}/ZeroTestsPackage" --checks swiftpm.test --allow-test --no-save

# Stored evidence, then the two renderings of it, then a comparison of two runs
# with different coverage.
# The package is copied out of the repository first, so the evidence APEX
# saves lands in the copy and never in the working tree.
cp -r "${REPO}/Fixtures/SamplePackage" "${WORK}/SamplePackage"
cd "${WORK}/SamplePackage"
EVIDENCE="${WORK}/SamplePackage/.apex/evidence"
"${APEX}" init . --name SamplePackage --force > /dev/null
"${APEX}" verify . --checks all --allow-manifest --allow-build --allow-test > /dev/null 2>&1
BASELINE="$(ls "${EVIDENCE}"/run-*.json | head -1)"
heading report-sample.md "The Markdown report, rendered from stored evidence. apex report never re-runs verification."
"${APEX}" report . --format markdown >> "${OUT}/report-sample.md" 2>&1
heading report-sample.json "The machine-readable run record. Written by apex verify, read by apex report and apex diff."
: > "${OUT}/report-sample.json"
"${APEX}" report . --format json > "${OUT}/report-sample.json" 2>&1

# A second run covering less, which is a regression even though nothing failed.
"${APEX}" verify . --checks swift.syntax > /dev/null 2>&1
CURRENT="$(ls "${EVIDENCE}"/run-*.json | tail -1)"
heading diff-coverage-loss.txt "Two runs of one project. The second ran fewer checks, so checks that used to pass stopped running. Fewer failures is not an improvement."
capture diff-coverage-loss.txt "${APEX}" diff . --baseline "${BASELINE}" --current "${CURRENT}"

# Sentinel, over a synthetic project built here rather than in the repository,
# so the captures do not depend on the working tree and nothing is written into
# it. The boundary is declared in config, because a directory name is not a
# boundary and the rule refuses to guess one.
mkdir -p "${WORK}/Boundary/Sources/UI" "${WORK}/Boundary/Sources/Database"
cat > "${WORK}/Boundary/Package.swift" <<'SWIFTPM'
// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "Boundary",
    targets: [.target(name: "UI", dependencies: ["Database"]), .target(name: "Database")]
)
SWIFTPM
cat > "${WORK}/Boundary/Sources/UI/Screen.swift" <<'SOURCE'
import Foundation
import Database

struct Screen {
    let rows: [Row]
}
SOURCE
cat > "${WORK}/Boundary/Sources/Database/Row.swift" <<'SOURCE'
import Foundation

public struct Row {
    public let id: Int
}
SOURCE
cat > "${WORK}/Boundary/build.gradle.kts" <<'GRADLE'
repositories {
    maven { url = uri("http://repo.example.internal/releases") }
}
GRADLE
cat > "${WORK}/Boundary/settings.gradle.kts" <<'GRADLE'
rootProject.name = "boundary"
GRADLE
mkdir -p "${WORK}/Boundary/gradle/wrapper"
cat > "${WORK}/Boundary/gradle/wrapper/gradle-wrapper.properties" <<'PROPERTIES'
distributionUrl=https\://services.gradle.org/distributions/gradle-8.6-bin.zip
PROPERTIES
: > "${WORK}/Boundary/gradlew"

# The config is written in full rather than patched, because the toolchain
# container has no Python and a silently failed patch would have produced a
# capture of the rule skipping.
mkdir -p "${WORK}/Boundary/.apex"
cat > "${WORK}/Boundary/.apex/config.json" <<'CONFIG'
{
  "discovery": {
    "excludedDirectories": [".apex", ".build", ".git"],
    "followSymlinks": false,
    "maximumFileCount": 50000,
    "sourceRoots": []
  },
  "project": { "name": "Boundary" },
  "reporting": { "evidenceDirectory": ".apex/evidence", "portablePaths": true },
  "schemaVersion": 3,
  "sentinel": {
    "architecture": {
      "detectCycles": true,
      "forbidden": [
        {
          "from": "ui",
          "reason": "the UI reads through a service, so that storage can be replaced",
          "to": "database"
        }
      ],
      "layers": [
        { "modules": ["UI"], "name": "ui", "paths": ["Sources/UI"] },
        { "modules": ["Database"], "name": "database", "paths": ["Sources/Database"] }
      ]
    },
    "mandatoryRules": ["arch.forbidden-import"]
  },
  "verification": {
    "allowBuildExecution": false,
    "allowManifestExecution": false,
    "allowTestExecution": false,
    "checks": ["swift.syntax"],
    "dockerImage": "swift:6.1",
    "maximumParallelProcesses": 2,
    "timeoutSeconds": 600
  }
}
CONFIG

heading audit-boundary.txt "A declared architecture boundary, crossed. The rule reports the import, the line and what the finding does not establish; the audit exits 1."
capture audit-boundary.txt "${APEX}" audit "${WORK}/Boundary" --verbose

heading audit-baseline.txt "Adoption. The finding is accepted into a baseline, the next audit passes with it still printed, and a second crossing fails again. A baseline changes the gate, never the report."
(cd "${WORK}/Boundary" && capture audit-baseline.txt "${APEX}" baseline create . --note "accepted when the policy was adopted")
(cd "${WORK}/Boundary" && capture audit-baseline.txt "${APEX}" audit .)
cat > "${WORK}/Boundary/Sources/UI/Second.swift" <<'SOURCE'
import Database

struct Second {
    let row: Row
}
SOURCE
(cd "${WORK}/Boundary" && capture audit-baseline.txt "${APEX}" audit .)
rm "${WORK}/Boundary/Sources/UI/Second.swift"

heading audit-sarif.json "The same audit as SARIF 2.1.0. Written to the specification and not validated against its published schema, because APEX makes no network calls."
: > "${OUT}/audit-sarif.json"
"${APEX}" audit "${WORK}/Boundary" --format sarif --no-baseline > "${OUT}/audit-sarif.json" 2>&1

heading rules.txt "Every rule this binary ships, and one of them explained in full. Generated from the registry, so the catalogue cannot drift from what audit will run."
capture rules.txt "${APEX}" rules list
capture rules.txt "${APEX}" rules explain arch.forbidden-import
capture rules.txt "${APEX}" rules explain supply.credential-in-url

heading help.txt "The generated help. The check list comes from the adapters the binary ships, so it cannot drift from what verify will run."
capture help.txt "${APEX}" --help
capture help.txt "${APEX}" --help verify
capture help.txt "${APEX}" --help diff
capture help.txt "${APEX}" --help audit
capture help.txt "${APEX}" --help baseline
capture help.txt "${APEX}" --help benchmark
capture help.txt "${APEX}" --help experience

# Benchmarks: the declaration and the metric catalogue, both of which execute
# nothing and depend only on this binary and .apex/benchmarks.json.
#
# A measured run is deliberately NOT captured here. Every number in one is
# volatile by construction, and normalizing timings, memory figures, run ids and
# the load average away would leave a file that looks like evidence and is not.
# Real measurements live in Documentation/performance/measurements.md, with the
# conditions they were taken under.
heading benchmarks.txt "Every benchmark this repository declares, from .apex/benchmarks.json. Executes nothing: it prints what would run, its workload digest and what you must set up first."
capture benchmarks.txt "${APEX}" benchmark list .

heading benchmark-metrics.txt "The metric catalogue, generated from the binary. Each metric states its unit, its measurement method, the scope it applies to, where it is supported and what it does not establish."
capture benchmark-metrics.txt "${APEX}" benchmark list . --metrics

# Interaction evidence. Every capture here is deterministic by construction:
# a trace is a list of integers somebody else wrote, and verifying one involves
# no clock, no process and no timing. The traces live in
# Fixtures/InteractionProject and are hand-written, so these captures depend on
# nothing but this binary and those files.
#
# APEX's own repository declares no .apex/experience.json, because it has no
# interactions. That is why the fixture project is the subject: a capture of
# APEX verifying itself here would show two rules reporting not_applicable,
# which is correct and shows nothing.
FIXTURE="${REPO}/Fixtures/InteractionProject"

heading experience-contracts.txt "Everything that can be declared, and what each invariant needs before it can decide anything. Generated from the catalogue, so it cannot drift from what validate will evaluate."
capture experience-contracts.txt "${APEX}" experience contracts --invariants

heading experience-validate.txt "One trace, with its derived metrics. The lifecycle violation is real; so are the metrics reported unavailable with the missing event named, rather than as zero. Without --file the command says which command evaluates every declared trace. Exits 1."
capture experience-validate.txt "${APEX}" experience validate "${FIXTURE}"
capture experience-validate.txt "${APEX}" experience validate "${FIXTURE}" --file "${FIXTURE}/traces/playback-stale-readiness.json" --metrics

heading experience-audit.txt "Every trace the fixture project declares, evaluated as policy. The outcomes that are not a pass are the point: inconclusive where an event is missing, not_applicable where no contract claims the scenario. experience.evidence-incomplete is what stops a gate passing because the evidence never arrived."
capture experience-audit.txt "${APEX}" audit "${FIXTURE}" --no-baseline --verbose

heading experience-redaction.txt "The same trace with --redact. Every owner identifier is stripped before verification, so every ownership invariant reports inconclusive instead of a verdict, and the limitation is in every output format rather than only on the terminal."
capture experience-redaction.txt "${APEX}" experience validate "${FIXTURE}" --file "${FIXTURE}/traces/account-owner-change.json"
capture experience-redaction.txt "${APEX}" experience validate "${FIXTURE}" --file "${FIXTURE}/traces/account-owner-change.json" --redact

heading experience-accessibility.txt "Contrast computed from declared colours with WCAG 2.2 arithmetic, touch targets held to four standards in four units with no conversion between them, and the native workflows reported as unexecuted rather than passed."
capture experience-accessibility.txt "${APEX}" experience accessibility "${FIXTURE}"

heading experience-help.txt "The experience help, generated from the binary."
capture experience-help.txt "${APEX}" --help experience

# Design. Deterministic for the same reason the traces are: a token document is
# a file somebody wrote, and resolving it involves no clock, no process and no
# timing. Two fixture projects are the subjects, because APEX's own repository
# declares no design system — a capture of it here would show two
# not_applicable rules and teach nothing.
DESIGN="${REPO}/Fixtures/DesignSystemProject"
BROKEN="${REPO}/Fixtures/BrokenDesignSystem"

heading design-inspect.txt "What a project declares, and what APEX could resolve from it. The counts come from the documents; nothing here is rendered, and nothing is judged."
capture design-inspect.txt "${APEX}" design inspect "${DESIGN}"

heading design-audit.txt "Twelve checks over a clean design system. Two observations rather than defects: an off-grid spacing token and a Dynamic Type claim a point value cannot establish. Exits 0, and still prints what the audit does not establish."
capture design-audit.txt "${APEX}" design audit "${DESIGN}"

heading design-audit-broken.txt "The same twelve checks over a fixture written to fail them. Every defect names its subject and the arithmetic behind it, and one check establishes nothing at all rather than passing. Exits 1."
capture design-audit-broken.txt "${APEX}" design audit "${BROKEN}"

heading design-contrast.txt "One pair, three standards, with no project involved. The WCAG 2.2 relative-luminance arithmetic and which thresholds the ratio clears."
capture design-contrast.txt "${APEX}" design contrast --foreground "#767C87" --background "#FFFFFF"

heading design-export.txt "Native constants from the same tokens, previewed rather than written. The Kotlin target excludes every pt token with its reason instead of converting it, and says in its own header that it has never been compiled."
capture design-export.txt "${APEX}" design export "${DESIGN}" --target swift --preview
capture design-export.txt "${APEX}" design export "${DESIGN}" --target kotlin --preview

heading design-compare.txt "Screenshot records compared by metadata and byte digest. A difference is reported and does not fail the command; an incompatible pair does, because the comparison asked for was not possible."
capture design-compare.txt "${APEX}" design compare "${DESIGN}" --baseline evidence/baseline.json --candidate evidence/candidate.json

heading design-help.txt "The design help, generated from the binary."
capture design-help.txt "${APEX}" --help design

# -----------------------------------------------------------------------------
# Ecosystem and intelligence. APEX's own repository declares no capability
# policy, so the subjects are three fixtures: two that pass and one written to
# fail every way a policy can be failed.
ECO_APPLE="${REPO}/Fixtures/EcosystemAppleProject"
ECO_ANDROID="${REPO}/Fixtures/EcosystemAndroidProject"
ECO_BROKEN="${REPO}/Fixtures/BrokenEcosystemProject"

heading ecosystem-list.txt "Three of the forty-one capabilities this build can detect, with what detects each one and the one evidence level a file read can reach. No minimum OS version appears anywhere, on purpose."
capture ecosystem-list.txt "${APEX}" ecosystem list --capability apple.healthkit,android.workmanager --verbose

heading ecosystem-inspect.txt "What an Apple project declares: five capabilities, each with the file and line behind it. Inspection judges nothing and exits 0."
capture ecosystem-inspect.txt "${APEX}" ecosystem inspect "${ECO_APPLE}"

heading ecosystem-validate.txt "The same project against its own policy. Five required capabilities satisfied, two prohibited ones absent, one optional one present. A satisfied requirement means a signal was found in a file somebody committed, and the limitations say what that is not."
capture ecosystem-validate.txt "${APEX}" ecosystem validate "${ECO_APPLE}"

heading ecosystem-validate-android.txt "An Android project, where WorkManager, Health Connect and App Links have no Apple equivalent and are not described as though they did."
capture ecosystem-validate-android.txt "${APEX}" ecosystem validate "${ECO_ANDROID}"

heading ecosystem-validate-broken.txt "Every way a capability policy can fail, in one fixture: a required capability nothing declares, one with an import and no configuration key, two prohibited ones that are present, and a capability id this build does not know, which stays unknown rather than reading as absent. Exits 1."
capture ecosystem-validate-broken.txt "${APEX}" ecosystem validate "${ECO_BROKEN}"

heading intelligence-metrics.txt "The eight imported metrics a model workload may require. Every one is external_tool / mobile_application, and there is deliberately no accuracy, precision or recall metric."
capture intelligence-metrics.txt "${APEX}" intelligence inspect --metrics

heading intelligence-validate.txt "One declared model whose artifact is on disk at the declared size. The byte count is the only thing about the artifact APEX checks; the schema, the shapes and the quantization are the owner's claims."
capture intelligence-validate.txt "${APEX}" intelligence validate "${ECO_APPLE}"

heading intelligence-validate-broken.txt "A model document that is wrong in eight ways, with the three details APEX could not check kept separate from them. Exits 1."
capture intelligence-validate-broken.txt "${APEX}" intelligence validate "${ECO_BROKEN}"

heading ecosystem-audit.txt "The same two engines as audit rules. Three findings against the broken fixture, and the two capability rules skip entirely on a project that declares no policy rather than passing it."
capture ecosystem-audit.txt "${APEX}" audit "${ECO_BROKEN}" --no-baseline

heading ecosystem-help.txt "The ecosystem and intelligence help, generated from the binary."
capture ecosystem-help.txt "${APEX}" --help ecosystem
capture ecosystem-help.txt "${APEX}" --help intelligence

# -----------------------------------------------------------------------------
# Release certification
# -----------------------------------------------------------------------------

RC="${REPO}/Fixtures/ReleaseCandidateProject"
RC_BROKEN="${REPO}/Fixtures/BrokenReleaseCandidate"

# The clean candidate's evidence is stamped an hour old for the capture, and the
# committed file is put back immediately afterwards.
#
# Three of its requirements declare maximumEvidenceAgeHours, which is measured
# from the candidate's own recordedAt. A committed timestamp therefore ages:
# certify-gate-production.txt was captured as a PASS and flipped to FAIL the day
# the 24-hour bound elapsed, with nothing in the repository having changed. A
# capture whose outcome depends on the date it is read is not reproducible, and
# normalizing the printed figure hides the flip rather than preventing it.
#
# BrokenReleaseCandidate is deliberately left alone: its evidence is meant to be
# stale, every bound it declares is already exceeded, and its FAIL is therefore
# stable. Its printed elapsed figure is normalized.
[[ -L "${RC_CANDIDATE}" ]] && { echo "${RC_CANDIDATE} is a symlink; sed -i would replace it" >&2; exit 1; }
cp "${RC_CANDIDATE}" "${WORK}.candidate"
RC_STAMP="$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ)"
sed -i -E "s/\"(generatedAt|startedAt|finishedAt|recordedAt)\": \"[^\"]*\"/\"\\1\": \"${RC_STAMP}\"/" "${RC_CANDIDATE}"
grep -q "${RC_STAMP}" "${RC_CANDIDATE}" || { echo "no timestamp was stamped in ${RC_CANDIDATE}; its evidence would age" >&2; exit 1; }

heading certify-plan.txt "What genuine native verification would take, and what this host can actually do. Seventeen steps, each with its blocker, its owner, its commands and whether it costs money. Nothing is installed and nothing is dispatched; the command always exits 0."
capture certify-plan.txt "${APEX}" certify plan "${RC}"

heading certify-gate.txt "The demonstration candidate against its own internal_testing policy, on portable evidence: a SwiftPM build, host-process tests and a recomputed artifact digest. The assurance statement at the end is what a pass means, and it is not store approval."
capture certify-gate.txt "${APEX}" certify gate "${RC}" --stage internal_testing

heading certify-gate-production.txt "The same candidate at production, which fails — and must. physical_device_testing reports failed because every destination the evidence records is a simulator or the host, and signature_verified reports incomplete because the candidate carries no signature evidence. A mandatory requirement that does not pass fails the gate rather than passing with a caveat."
capture certify-gate-production.txt "${APEX}" certify gate "${RC}" --stage production

heading certify-gate-broken.txt "Every way a release candidate can fail, in one fixture: a build that never ran, a test record with zero executed tests, a digest that does not match the bytes on disk, a dirty working tree, an expired waiver and a report nobody passed in. Each failure names its own reason. Exits 1."
capture certify-gate-broken.txt "${APEX}" certify gate "${RC_BROKEN}" --stage internal_testing

heading certify-inspect-refused.txt "An artifact APEX refuses to read, and why. The refusal is the answer: nothing was extracted, nothing was guessed, and the exit code is 1."
capture certify-inspect-refused.txt "${APEX}" certify inspect "${RC}/artifacts/ledger-1.4.0.bin"

heading certify-help.txt "The certify help, generated from the binary."
capture certify-help.txt "${APEX}" --help certify

mv "${WORK}.candidate" "${RC_CANDIDATE}"

heading experience-authorization.txt "The authorization contract: a grant used and then withdrawn is verified; a route with no grant, a withdrawn consent spent afterwards and one account's grant used for another are three critical violations, with both account identifiers hashed."
capture experience-authorization.txt "${APEX}" experience validate "${FIXTURE}" --file "${FIXTURE}/traces/authorization-verified.json"
capture experience-authorization.txt "${APEX}" experience validate "${FIXTURE}" --file "${FIXTURE}/traces/authorization-violations.json"

# -----------------------------------------------------------------------------
# The agent layer. Three constraints shape what can be captured here.
#
# `apex mcp serve` is not captured: it is an interactive stdio server, and a
# transcript of one would be a fixture rather than a capture. The protocol
# behaviour is established by scripts/mcp-conformance.py, which drives the real
# binary, and by Claude Code connecting to it.
#
# `apex context` is captured against Fixtures/InteractionProject rather than
# this repository, because a context document carries the revision, the branch
# and its own measured byte count. Committing a capture of APEX's own context
# would change the revision it recorded, which is the trap ADR-less
# reproducibility gates fall into: the commit that satisfies the check
# invalidates it.
#
# The installer is captured as a dry run into a temporary project. A real
# install writes into a developer's configuration, and nothing in this script
# may touch the owner's.
# Copied, because `apex checkpoint create` writes into the project it is given
# and nothing in this script may write into the working tree.
cp -r "${REPO}/Fixtures/InteractionProject" "${WORK}/AgentFixture"
AGENT_FIXTURE="${WORK}/AgentFixture"
mkdir -p "${WORK}/AgentDemo"

heading mcp-tools.txt "Every tool the MCP server exposes, each with the limitations that are appended to the description a client reads, plus the protocol revisions this build speaks. Generated from the catalogue, so it cannot drift from what a client will discover."
capture mcp-tools.txt "${APEX}" mcp tools "${REPO}" --verbose

heading agent-context.txt "The engineering context document for a repository holding a Swift package and an Android application, with no stored verification run. The freshness field reports absent rather than implying a pass, the byte count is measured, and there is no token count because APEX ships no tokenizer."
capture agent-context.txt "${APEX}" context "${REPO}/Fixtures/MixedRepository" --max-bytes 20000

heading agent-context-focus.txt "The same repository with --focus findings. Every section the focus excluded is recorded as an omission naming how many entries went and the command that retrieves them; a section that was already empty records none, because an omission of nothing reads as something hidden."
capture agent-context-focus.txt "${APEX}" context "${REPO}/Fixtures/MixedRepository" --focus findings --max-bytes 4000

heading agent-install.txt "What the installer would write for both clients, into an empty project, writing nothing. Ten skills per client, the MCP registration, and the two notes that a skill is a capability rather than a permission."
capture agent-install.txt "${APEX}" agent install "${WORK}/AgentDemo" --claude --codex --dry-run --home "${WORK}/AgentHome" --skills "${REPO}/Skills"

heading agent-doctor.txt "What the integration needs and what this machine has. The client binaries are resolved against PATH, which is a lookup rather than an execution: APEX never runs either client."
capture agent-doctor.txt "${APEX}" agent doctor "${WORK}/AgentDemo" --home "${WORK}/AgentHome" --skills "${REPO}/Skills"

heading agent-checkpoint.txt "A checkpoint written and read back. It carries the revision it was derived at, the failures outstanding at that moment, and the limitation that a handoff is not an authorization to continue implementing."
capture agent-checkpoint.txt "${APEX}" checkpoint create "${AGENT_FIXTURE}" --objective "demonstrate the handoff" --completed "wrote the trace,validated it" --decision "the dropped-frame threshold stays out of APEX" --next "ask the owner before measuring on a device" --uncommitted 3
capture agent-checkpoint.txt "${APEX}" checkpoint inspect "${AGENT_FIXTURE}"

heading agent-help.txt "The agent-layer help, generated from the binary."
capture agent-help.txt "${APEX}" --help context
capture agent-help.txt "${APEX}" --help checkpoint
capture agent-help.txt "${APEX}" --help mcp
capture agent-help.txt "${APEX}" --help agent

GENERATED=(
    audit-baseline.txt audit-boundary.txt audit-sarif.json rules.txt
    doctor-linux.txt inspect-apex.txt inspect-mixed-repository.txt
    verify-apex.txt verify-kotlin-project.txt zero-test-detection.txt
    report-sample.md report-sample.json diff-coverage-loss.txt help.txt
    benchmarks.txt benchmark-metrics.txt
    experience-contracts.txt experience-validate.txt experience-audit.txt
    experience-redaction.txt experience-accessibility.txt experience-help.txt
    design-inspect.txt design-audit.txt design-audit-broken.txt
    design-contrast.txt design-export.txt design-compare.txt design-help.txt
    ecosystem-list.txt ecosystem-inspect.txt ecosystem-validate.txt
    ecosystem-validate-android.txt ecosystem-validate-broken.txt
    ecosystem-audit.txt ecosystem-help.txt
    intelligence-metrics.txt intelligence-validate.txt
    intelligence-validate-broken.txt experience-authorization.txt
    certify-plan.txt certify-gate.txt certify-gate-production.txt
    certify-gate-broken.txt certify-inspect-refused.txt certify-help.txt
    mcp-tools.txt agent-context.txt agent-context-focus.txt
    agent-install.txt agent-doctor.txt agent-checkpoint.txt agent-help.txt
)
for file in "${GENERATED[@]}"; do normalize "${file}"; done

# README embeds some of these captures. Each block is fenced by a marker pair,
# and the text between is replaced from the file, so no example in the README is
# hand-written either. awk, not python: the Swift container has no python3.
cd "${REPO}"
awk -v dir="${OUT}" '
    /^<!-- apex:example / {
        print
        file = dir "/" $3
        print "```text"
        started = 0
        while ((getline line < file) > 0) {
            if (!started && (line ~ /^#/ || line ~ /^[ \t]*$/)) continue
            started = 1
            buffer[++n] = line
        }
        close(file)
        while (n > 0 && buffer[n] ~ /^[ \t]*$/) n--
        for (i = 1; i <= n; i++) print buffer[i]
        n = 0
        print "```"
        spliced = spliced " " $3
        skipping = 1
        next
    }
    /^<!-- \/apex:example -->/ { skipping = 0 }
    !skipping { print }
' README.md > "${WORK}/README.spliced" || exit 1

if (( CHECK )); then
    status=0
    for file in "${GENERATED[@]}"; do
        diff -u "${REPO}/Examples/${file}" "${OUT}/${file}" || status=1
    done
    diff -u README.md "${WORK}/README.spliced" || status=1
    if (( status )); then
        echo "FAIL: Examples/ and README.md are not what this binary produces. Regenerate them." >&2
    else
        echo "OK: ${#GENERATED[@]} captures and README.md are byte-identical to a fresh run of this binary."
    fi
    exit "${status}"
fi

mv "${WORK}/README.spliced" README.md
grep -c '^<!-- apex:example ' README.md | xargs -I{} echo "spliced {} captures into README.md"

echo "regenerated ${#GENERATED[@]} files in Examples/"
