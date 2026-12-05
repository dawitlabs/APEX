#!/usr/bin/env bash
# Proves that Sentinel's guards actually hold, by breaking each one and
# watching a test go red.
#
# A gate that has never failed is not a gate. Every check below names a way
# somebody could make APEX report a clean audit of a project that is not
# clean: a rule that stops running, a baseline that swallows everything, an
# expired suppression that never expires, a boundary that is no longer
# enforced, a secret that reaches the report, an incomplete analysis that
# passes. For each, this script edits the source to introduce exactly that
# bypass, runs the test that is supposed to catch it, and fails if the test
# still passes.
#
# Mutations are restored from a file copy, never from git: `git checkout --`
# would also discard uncommitted work in the same file.
#
# Usage: ./scripts/mutation-tests.sh [name ...]
set -uo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
BACKUP="$(mktemp -d)"
RUNNER="./scripts/swift-docker.sh"

restore() {
    local relative saved
    for relative in "${MUTATED[@]:-}"; do
        [ -n "$relative" ] || continue
        saved="$BACKUP/$(echo "$relative" | tr / _)"
        if [ -f "$saved" ]; then
            cp "$saved" "$ROOT/$relative"
            rm -f "$saved"
        fi
    done
    MUTATED=()
}

trap 'restore; rm -rf "$BACKUP"' EXIT INT TERM

MUTATED=()

# mutate <relative path> <python replacement expression>
mutate() {
    local relative="$1" old="$2" new="$3"
    local saved="$BACKUP/$(echo "$relative" | tr / _)"
    # Only the FIRST mutation of a file may write the backup. Two mutations in
    # one check otherwise save the already-mutated text as the pristine copy,
    # and the restore leaves the file half broken.
    if [ ! -f "$saved" ]; then
        cp "$ROOT/$relative" "$saved"
        MUTATED+=("$relative")
    fi
    if ! OLD="$old" NEW="$new" python3 - "$ROOT/$relative" <<'PY'
import os, sys
path = sys.argv[1]
old, new = os.environ["OLD"], os.environ["NEW"]
text = open(path).read()
count = text.count(old)
if count != 1:
    sys.exit(f"anchor appears {count} times in {path}, expected exactly once")
open(path, "w").write(text.replace(old, new))
PY
    then
        MUTATION_FAILED=1
    fi
}

PASSED=0
FAILED=0
MUTATION_FAILED=0
SELECTED=("$@")

selected() {
    [ ${#SELECTED[@]} -eq 0 ] && return 0
    local name
    for name in "${SELECTED[@]}"; do [ "$name" = "$1" ] && return 0; done
    return 1
}

# check <name> <test filter> <what the bypass is>
check() {
    local name="$1" filter="$2" description="$3"
    printf '\n=== %s ===\n%s\n' "$name" "$description"
    if [ "$MUTATION_FAILED" -ne 0 ]; then
        printf 'STALE ANCHOR: the mutation did not apply, so nothing was tested.\n'
        printf '              The source moved; update this check to match it.\n'
        MUTATION_FAILED=0
        FAILED=$((FAILED + 1))
        restore
        return
    fi
    local log="$BACKUP/$name.log"
    $RUNNER swift test --filter "$filter" > "$log" 2>&1
    local code=$?

    # A mutation that will not compile demonstrates nothing: the suite "failed",
    # but no assertion was ever evaluated. Treat it as a broken mutation.
    if grep -qE "^.*error: (cannot|use of|value of|missing|type |expected|ambiguous)" "$log" \
        || grep -q "error: fatalError" "$log"; then
        printf 'BROKEN MUTATION: the source no longer compiles, so nothing was tested.\n'
        sed -n 's/^.*error: /  /p' "$log" | sort -u | head -3
        FAILED=$((FAILED + 1))
        restore
        return
    fi

    if grep -qE "swift-runtime:|Fatal error:|Crash" "$log"; then
        printf 'BROKEN MUTATION: the program crashed, so no assertion was evaluated.\n'
        FAILED=$((FAILED + 1))
        restore
        return
    fi

    local executed
    executed="$(grep -oE 'Test run with [0-9]+ test' "$log" | grep -oE '[0-9]+' | head -1)"
    if [ -z "$executed" ] || [ "$executed" -eq 0 ]; then
        printf 'NO TESTS RAN: the filter "%s" selected nothing, so this check is vacuous.\n' "$filter"
        FAILED=$((FAILED + 1))
        restore
        return
    fi

    local caught
    caught="$(grep -oE '✘ Test "[^"]+" failed after' "$log" | sed -e 's/✘ Test //' -e 's/ failed after//' | head -3 | tr '\n' ' ')"
    if [ "$code" -eq 0 ] || [ -z "$caught" ]; then
        printf 'NOT CAUGHT: %s tests ran and all passed with the bypass in place.\n' "$executed"
        printf '            %s is not defended by "%s".\n' "$name" "$filter"
        FAILED=$((FAILED + 1))
    else
        printf 'caught by %s of %s tests: %s\n' \
            "$(grep -cE '✘ Test "[^"]+" failed after' "$log")" "$executed" "$caught"
        PASSED=$((PASSED + 1))
    fi
    restore
}

if selected rule-stops-executing; then
    mutate Sources/ApexSentinel/RuleEngine.swift \
        'guard !evaluation.outcome.establishesAbsence, evaluation.outcome != .findings else { continue }' \
        'guard false else { continue }'
    check rule-stops-executing "GateTests|MandatoryRuleTests" \
        "A mandatory rule stops running and the gate no longer notices."
fi

if selected incomplete-reported-as-absent; then
    mutate Sources/ApexSentinel/RuleContract.swift \
        'case .notApplicable, .unsupported, .skipped, .notExecuted, .inconclusive, .infrastructureError:
            return false' \
        'case .notApplicable, .unsupported, .notExecuted, .inconclusive, .infrastructureError:
            return false
        case .skipped: return true'
    check incomplete-reported-as-absent "RuleOutcomeTests" \
        "An unrun rule claims it established the defect is absent."
fi

if selected baseline-accepts-everything; then
    # Every finding is looked up by a key the baseline always holds, so a
    # finding that is not in the baseline is accepted as though it were.
    mutate Sources/ApexSentinel/Baseline.swift \
        'guard let entry = accepted[key] else {
                comparison.new.append(finding)
                continue
            }' \
        'guard let entry = accepted[key] ?? accepted.values.first else {
                comparison.new.append(finding)
                continue
            }'
    check baseline-accepts-everything "BaselineTests" \
        "The baseline comparison accepts every finding as already known."
fi

if selected expired-suppression-stays-active; then
    mutate Sources/ApexSentinel/RuleEngine.swift \
        'if let expiry, expiry < now { continue }' \
        'if let expiry, expiry < now, false { continue }'
    check expired-suppression-stays-active "SuppressionTests" \
        "An expired suppression keeps silencing its finding for ever."
fi

if selected forbidden-dependency-ignored; then
    mutate Sources/ApexSentinel/Rules/ArchitectureRules.swift \
        'for edge in graph.edges where forbidden.contains("\(edge.from)\u{0}\(edge.to)") {' \
        'for edge in graph.edges where forbidden.contains("\(edge.to)\u{0}\(edge.from)") {'
    check forbidden-dependency-ignored "ArchitectureRuleTests" \
        "A declared boundary is no longer enforced and imports across it are ignored."
fi

if selected secret-reaches-the-report; then
    mutate Sources/ApexSentinel/Rules/SupplyChainRules.swift \
        'evidence: "\(url.scheme)://\(hasPassword ? Redactor.placeholder : user)@\(url.endpoint)",' \
        'evidence: url.raw,'
    check secret-reaches-the-report "SentinelRedactionTests" \
        "The matched credential is written into the finding's evidence."
fi

printf '\n'
if [ "$FAILED" -gt 0 ]; then
    printf '%d of %d bypasses were NOT caught.\n' "$FAILED" "$((PASSED + FAILED))"
    exit 1
fi
printf 'all %d bypasses caught.\n' "$PASSED"
