#!/usr/bin/env bash
# Regenerates Examples/ from the built binary. Every file there is captured
# output; none of it is written by hand.
#
#   ./scripts/swift-docker.sh bash /workspace/scripts/generate-examples.sh
#
# Run it from inside the container, where swift and swiftc exist for APEX to
# invoke. It writes only to Examples/ and to a temporary directory.
set -uo pipefail

APEX="${APEX_BINARY:-/workspace/.build/debug/apex}"
REPO="${APEX_REPO:-/workspace}"
OUT="${REPO}/Examples"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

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

heading() { printf '# %s\n\n' "$2" > "${OUT}/$1"; }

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

heading help.txt "The generated help. The check list comes from the adapters the binary ships, so it cannot drift from what verify will run."
capture help.txt "${APEX}" --help
capture help.txt "${APEX}" --help verify
capture help.txt "${APEX}" --help diff

# README embeds some of these captures. Each block is fenced by a marker pair,
# and the text between is replaced from the file, so no example in the README is
# hand-written either. awk, not python: the Swift container has no python3.
cd "${REPO}"
awk '
    /^<!-- apex:example / {
        print
        file = "Examples/" $3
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
' README.md > "${WORK}/README.md" && mv "${WORK}/README.md" README.md
grep -c '^<!-- apex:example ' README.md | xargs -I{} echo "spliced {} captures into README.md"

echo "regenerated $(ls "${OUT}" | wc -l) files in Examples/"
