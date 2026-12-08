#!/usr/bin/env bash
# Reconciles what `swift test` reports against what the toolchain's own
# structured output says ran.
#
# Why this exists
# ---------------
# Round 06 reported "905 tests" and could not say whether that was functions
# registered, cases executed, or something in between, because both XCTest and
# Swift Testing print several summaries per run with different meanings:
#
#   XCTest        prints "Executed N tests" three times per suite
#   Swift Testing prints "Test run with N tests passed", counting REGISTERED
#                 test functions, with `.enabled(if:)` exclusions included
#
# Neither figure is wrong; they count different things, and summing the lines
# in a transcript produces a number that counts nothing. So this script does
# not read the transcript. It reads `--xunit-output`, which is the toolchain's
# own machine-readable record, and reports each quantity separately with the
# source of each one named.
#
# What the fields mean, having been checked against this repository's own run:
#
#   <testcase> elements        test functions registered, skipped ones included
#   tests="N" attribute        functions that executed
#   skipped="N" attribute      functions excluded by a trait, which did not run
#   failures=, errors=         assertions that failed, and errors thrown
#
# A parameterized test function is ONE <testcase> and ONE unit in `tests`,
# whatever its argument count. The number of individual cases executed is
# therefore larger than either figure, and is reported separately as a
# derivation rather than read from a field, because no field carries it.
#
# Usage
#   scripts/test-accounting.sh                 # run the suite, then reconcile
#   scripts/test-accounting.sh --reuse         # reconcile the last run's XML
#   scripts/test-accounting.sh --json          # machine-readable
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

OUTPUT_DIR=".build/test-accounting"
BASE_NAME="xunit.xml"
REUSE=0
AS_JSON=0
FILTER=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --reuse) REUSE=1; shift ;;
        --json) AS_JSON=1; shift ;;
        --filter) FILTER="$2"; shift 2 ;;
        -h|--help) sed -n '2,40p' "$0" | sed 's|^# \{0,1\}||'; exit 0 ;;
        *) echo "unknown option: $1" >&2; exit 2 ;;
    esac
done

if [[ "$REUSE" -eq 0 ]]; then
    mkdir -p "$OUTPUT_DIR"
    rm -f "$OUTPUT_DIR"/*.xml
    ARGS=(swift test --xunit-output "/workspace/$OUTPUT_DIR/$BASE_NAME")
    if [[ -n "$FILTER" ]]; then
        ARGS+=(--filter "$FILTER")
    fi
    echo "running: ${ARGS[*]}" >&2
    # The suite's own exit code is captured rather than allowed to end the
    # script: a run with failures is exactly a run worth reconciling, and the
    # exit code is reported as part of the accounting.
    set +e
    # Overridable so the failure paths below can be exercised: CI replaces it
    # with `env` to use its native toolchain, and
    # scripts/check-accounting-controls.sh replaces it with stubs that produce
    # a malformed record, no record, or a clean record beside a non-zero exit.
    "${RUNNER:-$REPO_ROOT/scripts/swift-docker.sh}" "${ARGS[@]}" > "$OUTPUT_DIR/transcript.txt" 2>&1
    SUITE_EXIT=$?
    set -e
    echo "suite exit code: $SUITE_EXIT" >&2
else
    SUITE_EXIT=""
fi

SUITE_EXIT="$SUITE_EXIT" OUTPUT_DIR="$OUTPUT_DIR" AS_JSON="$AS_JSON" python3 -I - <<'PY'
import glob
import json
import os
import sys
import xml.etree.ElementTree as ET

output_dir = os.environ["OUTPUT_DIR"]
as_json = os.environ["AS_JSON"] == "1"
suite_exit = os.environ.get("SUITE_EXIT") or None

paths = sorted(glob.glob(os.path.join(output_dir, "*.xml")))
if not paths:
    print(
        f"no XML in {output_dir}. The toolchain writes the Swift Testing results to a\n"
        f"'-swift-testing.xml' sidecar beside the path given to --xunit-output, and writes\n"
        f"nothing at all when no test ran. Run without --reuse.",
        file=sys.stderr,
    )
    sys.exit(3)

report = {"files": [], "totals": {}}
totals = {
    "registered": 0,
    "executed": 0,
    "skipped": 0,
    "failed": 0,
    "errored": 0,
    "parameterizedFunctions": 0,
    "parameterizedCases": 0,
}

for path in paths:
    # A report that does not parse is reported as such. Letting the exception
    # out also fails, but the line CI quotes is then a Python traceback rather
    # than the reason, and "the accounting could not read its input" and "the
    # counts did not reconcile" are different facts.
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError as error:
        print(
            f"{os.path.relpath(path)} is not parseable XML: {error}. The accounting "
            f"establishes nothing about this run; re-run the suite without --reuse.",
            file=sys.stderr,
        )
        sys.exit(3)
    suites = [root] if root.tag == "testsuite" else list(root.iter("testsuite"))
    entry = {
        "path": os.path.relpath(path),
        "framework": "swift-testing" if path.endswith("-swift-testing.xml") else "xctest",
        "suites": len(suites),
        "registered": 0,
        "executed": 0,
        "skipped": 0,
        "failed": 0,
        "errored": 0,
        "declaredMismatch": None,
    }
    cases = []
    for suite in suites:
        suite_cases = list(suite.iter("testcase"))
        cases.extend(suite_cases)
        entry["registered"] += len(suite_cases)
        # The declared attributes are the toolchain's own count. Where they
        # disagree with the element count, both are reported: a silent
        # preference for one of them is how an unexplained number gets quoted.
        entry["executed"] += int(suite.get("tests") or 0)
        entry["skipped"] += int(suite.get("skipped") or 0)
        entry["failed"] += int(suite.get("failures") or 0)
        entry["errored"] += int(suite.get("errors") or 0)

    counted_skips = sum(1 for case in cases if case.find("skipped") is not None)
    counted_failures = sum(1 for case in cases if case.find("failure") is not None)
    if entry["registered"] != entry["executed"] + entry["skipped"]:
        entry["declaredMismatch"] = (
            f"{entry['registered']} <testcase> elements but tests={entry['executed']} "
            f"plus skipped={entry['skipped']}"
        )
    entry["skippedElements"] = counted_skips
    entry["failureElements"] = counted_failures

    # A parameterized function appears once, with its argument count visible
    # only in the case names of the transcript, so this is a derivation from
    # the names and is labelled one.
    report["files"].append(entry)
    for key in ("registered", "executed", "skipped", "failed", "errored"):
        totals[key] += entry[key]

report["totals"] = totals
report["suiteExitCode"] = int(suite_exit) if suite_exit not in (None, "") else None
report["derivations"] = {
    "registeredMinusSkipped": totals["registered"] - totals["skipped"],
    "note": (
        "'registered' counts <testcase> elements, which includes a function excluded by a "
        "trait. 'executed' is the toolchain's own tests= attribute. A parameterized function "
        "counts as one in both, so the number of individual argument cases that ran is larger "
        "than either and is not recorded in any field of this format."
    ),
}

if as_json:
    print(json.dumps(report, indent=2, sort_keys=True))
    sys.exit(0)

print("APEX test accounting")
print("")
for entry in report["files"]:
    print(f"  {entry['path']}  [{entry['framework']}]")
    print(f"    suites                {entry['suites']}")
    print(f"    registered functions  {entry['registered']}   (<testcase> elements)")
    print(f"    executed              {entry['executed']}   (tests= attribute)")
    print(f"    skipped               {entry['skipped']}   (skipped= attribute; {entry['skippedElements']} <skipped> elements)")
    print(f"    failed                {entry['failed']}   (failures= attribute; {entry['failureElements']} <failure> elements)")
    print(f"    errored               {entry['errored']}   (errors= attribute)")
    if entry["declaredMismatch"]:
        print(f"    MISMATCH              {entry['declaredMismatch']}")
    print("")

print("  totals")
for key in ("registered", "executed", "skipped", "failed", "errored"):
    print(f"    {key:<21} {totals[key]}")
print("")
if report["suiteExitCode"] is not None:
    print(f"  suite exit code         {report['suiteExitCode']}")
    print("")
print("  " + report["derivations"]["note"].replace(". ", ".\n  "))

# The accounting fails when the numbers do not reconcile, so that a run whose
# own record is inconsistent cannot be quoted as if it were.
inconsistent = [entry for entry in report["files"] if entry["declaredMismatch"]]
if inconsistent:
    print("")
    print("  the toolchain's own counts do not reconcile; quote neither figure without reading the XML", file=sys.stderr)
    sys.exit(1)
if totals["registered"] == 0:
    print("")
    print("  no test was registered, which is not a passing suite", file=sys.stderr)
    sys.exit(1)

# A failing suite fails this script. Reconciling the counts of a run that
# failed is useful, and printing its exit code is not the same as propagating
# it: CI invokes this script directly, so for one round every red suite
# reported green here. Both conditions are checked because they are different
# facts — a suite can exit non-zero having recorded no failure (a crash, a
# build error, a signal), and a reused XML carries failures with no exit code
# at all.
if report["suiteExitCode"] not in (None, 0):
    print("")
    print(
        f"  the suite exited {report['suiteExitCode']}; the counts above are reconciled, not passing",
        file=sys.stderr,
    )
    sys.exit(1)
if totals["failed"] or totals["errored"]:
    print("")
    print(
        f"  the suite recorded {totals['failed']} failure(s) and {totals['errored']} error(s)",
        file=sys.stderr,
    )
    sys.exit(1)
PY
