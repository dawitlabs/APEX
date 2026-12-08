#!/usr/bin/env bash
# Negative controls for scripts/test-accounting.sh.
#
# That script exists because Round 06 quoted "905 tests" without being able to
# say what the number counted, and because for one round a red suite reported
# green through it. It now refuses a run whose own record it cannot trust. None
# of those refusals had ever been made to fire, which makes them intentions
# rather than gates — this file fires each one.
#
# Every control supplies a deliberately broken record and requires a specific
# non-zero exit and a specific reason. A control that passes quietly has
# established nothing.
#
# Usage: ./scripts/check-accounting-controls.sh
set -uo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
SCRATCH="$ROOT/.build/accounting-controls"
OUT="$ROOT/.build/test-accounting"
rm -rf "$SCRATCH"; mkdir -p "$SCRATCH"

PASSED=0
FAILED=0
ok()  { printf '  ok: %s\n' "$*"; PASSED=$((PASSED + 1)); }
bad() { printf '  FAILED: %s\n' "$*"; FAILED=$((FAILED + 1)); }
head2() { printf '\n=== %s ===\n%s\n' "$1" "$2"; }

# The real record is expensive to produce and must survive these controls, so
# it is moved aside and put back.
PRESERVED=""
if [ -d "$OUT" ]; then
    PRESERVED="$SCRATCH/preserved-accounting"
    cp -a "$OUT" "$PRESERVED"
fi
restore_real_record() {
    rm -rf "$OUT"
    [ -n "$PRESERVED" ] && cp -a "$PRESERVED" "$OUT"
    return 0
}
trap restore_real_record EXIT

# A stub standing in for the container. $4 onwards is the swift invocation;
# the --xunit-output path is what each stub writes, or refuses to.
stub() {
    local name="$1" body="$2"
    cat > "$SCRATCH/$name" <<STUB
#!/usr/bin/env bash
# Finds the --xunit-output path the script asked for.
target=""
previous=""
for argument in "\$@"; do
    [ "\$previous" = "--xunit-output" ] && target="\$argument"
    previous="\$argument"
done
# The toolchain writes Swift Testing results to a -swift-testing.xml sidecar.
sidecar="\${target%.xml}-swift-testing.xml"
host_target="\$(printf '%s' "\$target" | sed 's|^/workspace|$ROOT|')"
host_sidecar="\$(printf '%s' "\$sidecar" | sed 's|^/workspace|$ROOT|')"
$body
STUB
    chmod +x "$SCRATCH/$name"
}

run_with() {
    RUNNER="$SCRATCH/$1" ./scripts/test-accounting.sh > "$SCRATCH/$1.log" 2>&1
    printf '%s' $?
}

# --- 1. no record at all ----------------------------------------------------

head2 "missing-report" "The suite produced no xUnit record. Absence of a record is not a passing suite."
stub missing-report 'exit 0'
code="$(run_with missing-report)"
if [ "$code" = "3" ] && grep -q "no XML in" "$SCRATCH/missing-report.log"; then
    ok "exit 3 and the reason named: $(grep -m1 'no XML in' "$SCRATCH/missing-report.log")"
else
    bad "expected exit 3 with 'no XML in', got exit $code: $(tail -1 "$SCRATCH/missing-report.log")"
fi

# --- 2. a record that does not parse ---------------------------------------

head2 "malformed-report" "The record exists and is not XML. 'Could not read the input' and 'the counts did not reconcile' are different facts."
stub malformed-report 'printf "<testsuites><testsuite tests=\"1\"" > "$host_sidecar"; exit 0'
code="$(run_with malformed-report)"
if [ "$code" = "3" ] && grep -q "not parseable XML" "$SCRATCH/malformed-report.log"; then
    ok "exit 3 and the reason named, not a Python traceback"
    ok "it says what it established: $(grep -o 'establishes nothing about this run' "$SCRATCH/malformed-report.log" | head -1)"
else
    bad "expected exit 3 with 'not parseable XML', got exit $code: $(tail -1 "$SCRATCH/malformed-report.log")"
fi

# --- 3. a run that registered nothing --------------------------------------

head2 "zero-registered" "A record with no test in it. This is what an interrupted or filtered-to-nothing run leaves behind."
stub zero-registered 'printf "<testsuites><testsuite name=\"none\" tests=\"0\" failures=\"0\" errors=\"0\" skipped=\"0\"></testsuite></testsuites>" > "$host_sidecar"; exit 0'
code="$(run_with zero-registered)"
if [ "$code" = "1" ] && grep -q "no test was registered" "$SCRATCH/zero-registered.log"; then
    ok "exit 1: $(grep -m1 -o 'no test was registered.*' "$SCRATCH/zero-registered.log")"
else
    bad "expected exit 1 with 'no test was registered', got exit $code: $(tail -1 "$SCRATCH/zero-registered.log")"
fi

# --- 4. a clean record beside a non-zero exit ------------------------------

head2 "contradictory-exit-status" "The record reconciles and reports no failure, and the suite exited non-zero anyway — a crash, a signal or a build error. For one round this combination reported green."
stub contradictory 'printf "<testsuites><testsuite name=\"s\" tests=\"2\" failures=\"0\" errors=\"0\" skipped=\"0\"><testcase name=\"a\"/><testcase name=\"b\"/></testsuite></testsuites>" > "$host_sidecar"; exit 4'
code="$(run_with contradictory)"
if [ "$code" = "1" ] && grep -q "the suite exited 4" "$SCRATCH/contradictory.log"; then
    ok "exit 1: $(grep -m1 -o 'the suite exited 4.*' "$SCRATCH/contradictory.log")"
else
    bad "expected exit 1 with 'the suite exited 4', got exit $code: $(tail -1 "$SCRATCH/contradictory.log")"
fi

# --- 5. failures recorded, nothing in the exit code -----------------------

head2 "failures-with-clean-exit" "The record carries failures while the process exited 0. The counts and the exit status are checked separately because they are different facts."
stub failures-clean 'printf "<testsuites><testsuite name=\"s\" tests=\"2\" failures=\"1\" errors=\"0\" skipped=\"0\"><testcase name=\"a\"/><testcase name=\"b\"><failure message=\"x\"/></testcase></testsuite></testsuites>" > "$host_sidecar"; exit 0'
code="$(run_with failures-clean)"
if [ "$code" = "1" ] && grep -q "recorded 1 failure" "$SCRATCH/failures-clean.log"; then
    ok "exit 1: $(grep -m1 -o 'the suite recorded 1 failure.*' "$SCRATCH/failures-clean.log")"
else
    bad "expected exit 1 with 'recorded 1 failure', got exit $code: $(tail -1 "$SCRATCH/failures-clean.log")"
fi

# --- 6. a record whose own attributes disagree ----------------------------

head2 "irreconcilable-counts" "Three testcase elements, tests=1 and skipped=0. Neither figure can be quoted, and the script must say so rather than pick one."
stub mismatch 'printf "<testsuites><testsuite name=\"s\" tests=\"1\" failures=\"0\" errors=\"0\" skipped=\"0\"><testcase name=\"a\"/><testcase name=\"b\"/><testcase name=\"c\"/></testsuite></testsuites>" > "$host_sidecar"; exit 0'
code="$(run_with mismatch)"
if [ "$code" = "1" ] && grep -q "do not reconcile" "$SCRATCH/mismatch.log"; then
    ok "exit 1, and it reports both figures rather than preferring one"
    ok "$(grep -m1 -o 'MISMATCH.*' "$SCRATCH/mismatch.log")"
else
    bad "expected exit 1 with 'do not reconcile', got exit $code: $(tail -1 "$SCRATCH/mismatch.log")"
fi

# --- 7. the real record was not destroyed by any of the above -------------

head2 "real-record-preserved" "These controls overwrite the accounting output directory. The expensive real record must come back."
restore_real_record
if [ -z "$PRESERVED" ]; then
    printf '  note: there was no real record to preserve when this run started\n'
elif [ -n "$(find "$OUT" -name '*.xml' 2>/dev/null)" ]; then
    ok "the real xUnit record is back in place: $(find "$OUT" -name '*.xml' | wc -l) file(s)"
else
    bad "the real record was lost"
fi

printf '\n=== accounting ===\n'
printf 'assertions passed %d · failed %d\n' "$PASSED" "$FAILED"
if [ "$FAILED" -gt 0 ]; then
    printf 'THE ACCOUNTING GATE DOES NOT REFUSE WHAT IT CLAIMS TO REFUSE.\n'
    exit 1
fi
printf 'every documented refusal fires.\n'
