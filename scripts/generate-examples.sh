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

APEX="${APEX_BINARY:-/workspace/.build/debug/apex}"
REPO="${APEX_REPO:-/workspace}"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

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
# git revision each run recorded.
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
        -e 's/"durationSeconds" : [0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?/"durationSeconds" : 0/g' \
        -e 's/"(standardOutputBytes|standardErrorBytes|byteCount)" : [0-9]+/"\1" : 0/g' \
        -e 's/\(([0-9]+) bytes\)/(0 bytes)/g' \
        -e 's/[0-9]+\.[0-9]{2}s/<duration>/g' \
        -e 's/in [0-9]+\.[0-9]+ \([0-9.]+\) seconds/in <duration>/g' \
        -e 's/after [0-9]+\.[0-9]+ seconds/after <duration>/g' \
        -e 's/\(([0-9]+\.[0-9]+)s\)/(<duration>)/g' \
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

GENERATED=(
    audit-baseline.txt audit-boundary.txt audit-sarif.json rules.txt
    doctor-linux.txt inspect-apex.txt inspect-mixed-repository.txt
    verify-apex.txt verify-kotlin-project.txt zero-test-detection.txt
    report-sample.md report-sample.json diff-coverage-loss.txt help.txt
    benchmarks.txt benchmark-metrics.txt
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
