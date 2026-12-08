#!/usr/bin/env bash
# Proves that APEX's guards actually hold, by breaking each one and watching a
# test go red.
#
# A gate that has never failed is not a gate. Every check below names a way
# somebody could make APEX report a clean reading of a project that is not
# clean: a rule that stops running, a baseline that swallows everything, an
# expired suppression that never expires, a boundary that is no longer
# enforced, a secret that reaches the report, an incomplete analysis that
# passes. For each, this script introduces exactly that bypass, runs the test
# that is supposed to catch it, and fails if the test still passes.
#
# Mutations never touch this repository. See scripts/mutation-isolation.sh for
# why, and for what a killed run leaves behind.
#
# Usage:
#   ./scripts/mutation-tests.sh [name ...]   # all, or the named controls
#   ./scripts/mutation-tests.sh --resume     # skip controls already recorded
#   ./scripts/mutation-tests.sh --list       # print every control name
#   ./scripts/mutation-tests.sh --categories # print the category registry
#
# Results accumulate under .build/mutation/results, one file per control,
# bound to a candidate identity. A run against a different candidate refuses
# to reuse them.
set -uo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"

RESUME=0
LIST_ONLY=0
CATEGORIES_ONLY=0
SELECTED=()
for argument in "$@"; do
    case "$argument" in
        --resume) RESUME=1 ;;
        --list) LIST_ONLY=1 ;;
        --categories) CATEGORIES_ONLY=1 ;;
        -*) printf 'unknown option: %s\n' "$argument" >&2; exit 2 ;;
        *) SELECTED+=("$argument") ;;
    esac
done

# shellcheck source=scripts/mutation-isolation.sh
. "$ROOT/scripts/mutation-isolation.sh"

PASSED=0
FAILED=0
SKIPPED=0
MUTATION_FAILED=0
MUTATED=()
TREE_CONTAMINATED=0

if [ "$LIST_ONLY" -eq 1 ]; then
    sed -n 's/^if selected \([a-z0-9-]*\); then$/\1/p' "$0"
    exit 0
fi

# --categories: every control assigned to the section header above it, counted.
# Nothing is recorded here, so the breakdown cannot go stale the way the prose
# in CLAUDE.md did: it was wrong for three of its fourteen areas. A control
# under no header is a defect in the registry and is named rather than counted.
if [ "$CATEGORIES_ONLY" -eq 1 ]; then
    awk '
        /^# --- / {
            name = $0
            sub(/^# --- /, "", name)
            sub(/[ -]+$/, "", name)
            category = name
            next
        }
        /^if selected [a-z0-9-]+; then$/ {
            if (category == "") {
                orphan = $3
                sub(/;$/, "", orphan)
                orphans = orphans " " orphan
                next
            }
            if (!(category in count)) order[++categories] = category
            count[category]++
            total++
            next
        }
        END {
            for (i = 1; i <= categories; i++) printf "%d\t%s\n", count[order[i]], order[i]
            if (orphans != "") {
                printf "UNCATEGORISED:%s\n", orphans > "/dev/stderr"
                exit 1
            }
            printf "%d controls in %d categories\n", total, categories > "/dev/stderr"
        }
    ' "$0"
    exit $?
fi

CANDIDATE="$(candidate_identity)"
CANDIDATE_BINDING="$(candidate_binding)"
CANONICAL_BEFORE="$(canonical_digest)"
BINARY_BEFORE="$(binary_digest)"

acquire_lock

# Stale scratch state: a previous run that was killed, or a copy made from a
# different candidate, is discarded rather than trusted. Fail closed.
if [ ! -d "$TREE" ]; then
    materialise_tree "no copy exists yet"
elif [ "$TREE_CONTAMINATED" -eq 1 ]; then
    materialise_tree "the previous run was killed and may have left a mutation planted"
elif [ "$(cat "$CANDIDATE_FILE" 2>/dev/null || echo none)" != "$CANDIDATE" ]; then
    materialise_tree "the candidate moved since the copy was made"
    printf 'discarding results recorded against the previous candidate.\n'
    rm -rf "$RESULTS"
else
    printf 'reusing the existing mutation tree for this candidate.\n'
fi

mkdir -p "$RESULTS" "$LOGS"
RUNNER="${RUNNER:-$TREE/scripts/swift-docker.sh}"
# Sequential controls, and a container narrower than the host, so a multi-hour
# sweep leaves the machine usable. Override deliberately, not by accident.
export APEX_CONTAINER_CPUS="${APEX_CONTAINER_CPUS:-2}"

printf 'candidate: %s\n' "$CANDIDATE"
printf 'tree:      %s\n' "$TREE"
printf 'results:   %s\n' "$RESULTS"
printf 'container: %s cpus\n' "$APEX_CONTAINER_CPUS"

cleanup() {
    local code=$?
    restore
    mark_state "idle"
    release_lock
    exit $code
}
trap cleanup EXIT INT TERM

# mutate <relative path> <old text> <new text>
#
# Writes into the copy. The repository is the restore reference and is opened
# read-only.
mutate() {
    local relative="$1" old="$2" new="$3"
    case " ${MUTATED[*]:-} " in
        *" $relative "*) : ;;
        *) MUTATED+=("$relative") ;;
    esac
    [ -f "$TREE/$relative" ] || { printf 'MISSING IN COPY: %s\n' "$relative"; MUTATION_FAILED=1; return; }
    if ! OLD="$old" NEW="$new" python3 -I - "$TREE/$relative" <<'PY'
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

record() {
    printf '%s\n' "$2" > "$RESULTS/$1"
}

# check <name> <test filter> <what the bypass is>
check() {
    local name="$1" filter="$2" description="$3"
    printf '\n=== %s ===\n%s\n' "$name" "$description"

    # The candidate must not move under a running sweep: evidence recorded
    # against one tree does not transfer to another.
    local now_binding
    now_binding="$(candidate_binding)"
    if [ "$now_binding" != "$CANDIDATE_BINDING" ]; then
        printf 'CANDIDATE MOVED: Sources, Tests or Package.swift changed while this sweep was running.\n'
        printf '                 Every result after this point would describe a different tree.\n'
        printf '                 before %s\n                 now    %s\n' "$CANDIDATE_BINDING" "$now_binding"
        FAILED=$((FAILED + 1))
        record "$name" "errored|candidate moved mid-sweep"
        restore
        exit 1
    fi

    mark_state "running:$$:$name"
    local log="$LOGS/$name.log"
    local started
    started="$(date +%s)"

    if [ "$MUTATION_FAILED" -ne 0 ]; then
        printf 'STALE ANCHOR: the mutation did not apply, so nothing was tested.\n'
        printf '              The source moved; update this check to match it.\n'
        MUTATION_FAILED=0
        FAILED=$((FAILED + 1))
        record "$name" "stale|the anchor no longer matches the source"
        restore
        return
    fi

    # Proof the mutation is actually in the file the compiler will read. A
    # control that silently failed to apply reports "caught" for whatever
    # unrelated reason the suite was already red.
    local planted=0 relative
    for relative in "${MUTATED[@]:-}"; do
        [ -n "$relative" ] || continue
        if ! cmp -s "$ROOT/$relative" "$TREE/$relative"; then planted=1; fi
    done
    if [ "$planted" -ne 1 ]; then
        printf 'NOT PLANTED: the copy is identical to the repository, so no bypass was introduced.\n'
        FAILED=$((FAILED + 1))
        record "$name" "errored|mutation left the copy unchanged"
        restore
        return
    fi

    # Run from inside the copy, not from the repository. The container runner
    # derives its mount from its own location and would be correct either way,
    # but CI passes RUNNER=env to use its native toolchain, and `env` does not
    # change directory: without this the mutation sits in the copy while the
    # test compiles the canonical sources, and the control establishes nothing.
    ( cd "$TREE" && "$RUNNER" swift test --filter "$filter" ) > "$log" 2>&1
    local code=$?
    local elapsed=$(( $(date +%s) - started ))

    if grep -qE "^.*error: (cannot|use of|value of|missing|type |expected|ambiguous)" "$log" \
        || grep -q "error: fatalError" "$log"; then
        printf 'BROKEN MUTATION: the source no longer compiles, so nothing was tested. (%ss)\n' "$elapsed"
        sed -n 's/^.*error: /  /p' "$log" | sort -u | head -3
        FAILED=$((FAILED + 1))
        record "$name" "refused|the mutant does not compile"
        restore
        return
    fi

    if grep -qE "swift-runtime:|Fatal error:|Crash" "$log"; then
        printf 'BROKEN MUTATION: the program crashed, so no assertion was evaluated. (%ss)\n' "$elapsed"
        FAILED=$((FAILED + 1))
        record "$name" "refused|the mutant crashed"
        restore
        return
    fi

    local executed
    executed="$(grep -oE 'Test run with [0-9]+ test' "$log" | grep -oE '[0-9]+' | head -1)"
    if [ -z "$executed" ] || [ "$executed" -eq 0 ]; then
        printf 'NO TESTS RAN: the filter "%s" selected nothing, so this check is vacuous. (%ss)\n' "$filter" "$elapsed"
        FAILED=$((FAILED + 1))
        record "$name" "errored|the filter selected no test"
        restore
        return
    fi

    local caught
    caught="$(grep -oE '✘ Test "[^"]+" failed after' "$log" | sed -e 's/✘ Test //' -e 's/ failed after//' | head -3 | tr '\n' ' ')"
    if [ "$code" -eq 0 ] || [ -z "$caught" ]; then
        printf 'NOT CAUGHT: %s tests ran and all passed with the bypass in place. (%ss)\n' "$executed" "$elapsed"
        printf '            %s is not defended by "%s".\n' "$name" "$filter"
        FAILED=$((FAILED + 1))
        record "$name" "missed|$executed tests ran, none failed"
    else
        local failures
        failures="$(grep -cE '✘ Test "[^"]+" failed after' "$log")"
        printf 'caught by %s of %s tests: %s (%ss)\n' "$failures" "$executed" "$caught" "$elapsed"
        PASSED=$((PASSED + 1))
        record "$name" "caught|$failures of $executed tests|${elapsed}s"
    fi
    restore
}

# selected <name> — also the resume gate, so a recorded control is not re-run.
selected() {
    if [ "$RESUME" -eq 1 ] && [ -f "$RESULTS/$1" ]; then
        printf '\n=== %s ===\nalready recorded for this candidate: %s\n' "$1" "$(cat "$RESULTS/$1")"
        SKIPPED=$((SKIPPED + 1))
        return 1
    fi
    [ ${#SELECTED[@]} -eq 0 ] && return 0
    local name
    for name in "${SELECTED[@]}"; do [ "$name" = "$1" ] && return 0; done
    return 1
}

# --- Sentinel -----------------------------------------------------------------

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

# --- Velocity and Efficiency --------------------------------------------------
#
# The same discipline for the performance gates. Each of these is a way to make
# APEX report a performance result that is better than the truth: a benchmark
# that never ran, a warmup counted as a measurement, a failure dropped from the
# sample, two different quantities compared, a missing metric read as zero, a
# violated budget passed, lost coverage called an improvement.

if selected unauthorized-execution; then
    mutate Sources/ApexBenchmark/BenchmarkRunner.swift \
        'guard request.authorized else {' \
        'guard request.authorized || true else {'
    check unauthorized-execution "BenchmarkExecutionTests" \
        "A benchmark runs without --allow-benchmark-execution."
fi

if selected warmup-counted-as-measurement; then
    mutate Sources/ApexPerformance/BenchmarkEvidence.swift \
        'iterations.filter { $0.role == .measured }' \
        'iterations'
    check warmup-counted-as-measurement "BenchmarkExecutionTests|PerformanceStatisticsTests" \
        "Warmup iterations reach the statistics, so a cold first run flatters or spoils the summary."
fi

if selected failed-iterations-dropped; then
    mutate Sources/ApexBenchmark/BenchmarkRunner.swift \
        'failedMeasuredIterations: failedMeasured,' \
        'failedMeasuredIterations: 0,'
    check failed-iterations-dropped "BenchmarkExecutionTests" \
        "Iterations that failed are counted as none, so a benchmark that never succeeded reports as measured."
fi

if selected incompatible-units-compared; then
    mutate Sources/ApexPerformance/Comparison.swift \
        'if current.unit != baseline.unit || current.method != baseline.method || current.scope != baseline.scope {' \
        'if false {'
    check incompatible-units-compared "BenchmarkComparisonTests" \
        "Two measurements in different units, by different methods or at different scopes are compared as one quantity."
fi

if selected changed-scope-treated-as-equivalent; then
    mutate Sources/ApexPerformance/Comparison.swift \
        'if current.unit != baseline.unit || current.method != baseline.method || current.scope != baseline.scope {' \
        'if current.unit != baseline.unit || current.method != baseline.method {'
    check changed-scope-treated-as-equivalent "BenchmarkComparisonTests" \
        "A metric measured at a new scope is compared with the old scope's numbers as though they were the same measurement."
fi

if selected missing-metric-read-as-zero; then
    mutate Sources/ApexPerformance/Budgets.swift \
        "guard let statistics = result.recomputedStatistics().first(where: { \$0.metricID == budget.metric }) else {
            return missing(\"Benchmark '\\(budget.benchmark)' collected no observation of '\\(budget.metric)'.\")
        }" \
        "let statistics = result.recomputedStatistics().first(where: { \$0.metricID == budget.metric })
            ?? MetricStatistics(metricID: budget.metric, unit: budget.unit, method: .monotonicClock, scope: .targetProcess, sampleCount: 1, minimum: 0, maximum: 0, mean: 0, median: 0)"
    check missing-metric-read-as-zero "PerformanceBudgetTests" \
        "A metric the run never measured is read as zero, so every budget on it passes."
fi

if selected violated-budget-reported-as-passing; then
    mutate Sources/ApexPerformance/Budgets.swift \
        'if let maximum = budget.maximum, observed > maximum {' \
        'if let maximum = budget.maximum, observed > maximum, false {'
    check violated-budget-reported-as-passing "PerformanceBudgetTests" \
        "A statistic above the budget's maximum is reported as satisfied."
fi

if selected lost-coverage-called-improvement; then
    mutate Sources/ApexPerformance/Comparison.swift \
        'comparison.benchmarksMissingFromCurrent = baselineIDs.filter { !currentIDs.contains($0) }' \
        'comparison.benchmarksMissingFromCurrent = []'
    check lost-coverage-called-improvement "BenchmarkComparisonTests" \
        "A benchmark the baseline measured and this run did not is silently dropped, so fewer benchmarks reads as a clean comparison."
fi

# --- interaction and media evidence -----------------------------------------
#
# Every bypass below makes APEX report that an application behaved correctly
# when the trace says it did not, or lets an account identifier out of the
# machine.

if selected cancelled-interaction-commits; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        'let late = commits.filter { $0.timestampNanoseconds > firstCancel.timestampNanoseconds }' \
        'let late: [InteractionEvent] = []'
    check cancelled-interaction-commits "LifecycleInvariantTests|ExperienceSentinelRuleTests" \
        "A cancelled interaction commits and the verifier reports the scenario as verified."
fi

if selected superseded-generation-overwrites; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        '&& (start.generation ?? Int.min) > generation' \
        '&& (start.generation ?? Int.min) < generation'
    check superseded-generation-overwrites "LifecycleInvariantTests" \
        "A superseded generation completes over a newer one and latest-intent ownership no longer notices."
fi

if selected duplicate-terminal-accepted; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        'if completions.count > 1 {' \
        'if completions.count > 1, false {'
    check duplicate-terminal-accepted "LifecycleInvariantTests" \
        "An operation completes twice and the duplicate is accepted, so a duplicated commit goes unreported."
fi

if selected exclusive-overlap-ignored; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        'case .resourceAcquired:
                        if let existing = holder {' \
        'case .resourceAcquired:
                        if let existing = holder, false {'
    check exclusive-overlap-ignored "LifecycleInvariantTests" \
        "Two holders of a resource declared exclusive overlap and the verifier reports no conflict."
fi

if selected incomplete-trace-marked-successful; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        'let blockingDefects = defects.filter { $0.code != .producerDeclaredGap }' \
        'let blockingDefects: [TraceDefect] = []'
    check incomplete-trace-marked-successful "LifecycleInvariantTests|ExperienceCLITests" \
        "A structurally defective trace is verified anyway, so a document that contradicts itself passes."
fi

if selected missing-metric-treated-as-zero; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        'guard let observation, observation.provenance.carriesValue, observation.value != nil else {' \
        'guard let observation, observation.provenance.carriesValue || true, observation.value != nil || true else {'
    check missing-metric-treated-as-zero "EvidenceSufficiencyTests|ExperienceMeasurementExportTests" \
        "A required measurement the events never yielded is accepted as present, so a budget on it can be satisfied by nothing."
fi

if selected buffering-double-counted; then
    mutate Sources/ApexExperience/ScenarioMeasurement.swift \
        'ClockInterval.merged(intervals).reduce(Int64(0)) { $0 + $1.nanoseconds }' \
        'intervals.reduce(Int64(0)) { $0 + $1.nanoseconds }'
    check buffering-double-counted "PlaybackVerificationTests" \
        "Overlapping buffering intervals are summed instead of merged, so rebuffering can exceed the session it happened in."
fi

if selected owner-identifier-leaks; then
    mutate Sources/ApexExperience/ExperienceRedaction.swift \
        'let digest = FindingFingerprint.hash("apex.experience.owner\u{0}\(scope.rawValue)\u{0}\(identifier)")
        return "\(scope.rawValue):\(String(digest.prefix(tokenLength)))"' \
        'return "\(scope.rawValue):\(identifier)"'
    check owner-identifier-leaks "ExperienceRedactionTests|ExperienceCLITests" \
        "An account identifier is printed verbatim in a portable report instead of as a token."
fi

# --- the benchmark spawner ----------------------------------------------------

if selected inherited-signal-state; then
    mutate Sources/ApexBenchmark/SpawnedProcess.swift \
        'posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        )' \
        'posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))'
    check inherited-signal-state "BenchmarkExecution" \
        "A workload inherits APEX's signal mask, so one that waits for its own child hangs until the watchdog kills it and the iteration is reported as a timeout."
fi

# --- Design -----------------------------------------------------------------
# Each of these is a way to make a design system that is not consistent audit
# as though it were: a cycle that resolves, a reference that quietly defaults,
# a contrast failure that passes, a missing state nobody reports, two units
# treated as the same unit, an escape that no longer escapes, two screenshots
# that are not the same workload compared anyway, and evidence that was never
# read reported as a pass.

if selected design-cycle-accepted; then
    mutate Sources/ApexDesign/TokenResolver.swift \
        'if let cycleStart = inProgress.firstIndex(of: id) {' \
        'if let cycleStart = inProgress.firstIndex(of: id), false {'
    check design-cycle-accepted "DesignResolutionTests|DesignCompositeResolutionTests" \
        "A reference cycle is no longer detected, so a token defined in terms of itself resolves."
fi

if selected design-missing-reference-defaulted; then
    # The commonest way a design system goes quietly wrong: an alias to a token
    # nobody declares becomes a plausible-looking black.
    mutate Sources/ApexDesign/TokenResolver.swift \
        'message: "references '"'"'{\(target)}'"'"', which no token document declares. No value was substituted."
                    ))
                    return nil' \
        'message: "references '"'"'{\(target)}'"'"', which no token document declares. No value was substituted."
                    ))
                    return .string("#000000")'
    check design-missing-reference-defaulted "DesignResolutionTests|DesignPolicyTests" \
        "A dangling reference is given a default value instead of failing to resolve."
fi

if selected design-contrast-violation-passes; then
    mutate Sources/ApexDesign/DesignAudit.swift \
        'for evaluation in report.evaluations {
            switch evaluation.outcome {
            case .satisfied:
                continue' \
        'for evaluation in report.evaluations {
            switch evaluation.outcome {
            case .satisfied, .violated:
                continue'
    check design-contrast-violation-passes "DesignColorPolicyTests|DesignCLITests" \
        "A declared colour pair below its standard is reported as satisfying it."
fi

if selected design-missing-state-ignored; then
    mutate Sources/ApexDesign/DesignAudit.swift \
        'guard contract.declaration(for: state) == nil else { continue }' \
        'guard contract.declaration(for: state) != nil else { continue }'
    check design-missing-state-ignored "DesignContractTests|DesignSentinelRuleTests" \
        "A component that requires a state and declares nothing for it is reported as complete."
fi

if selected design-incompatible-units-accepted; then
    mutate Sources/ApexDesign/DesignUnits.swift \
        'public func isComparable(with other: DimensionUnit) -> Bool { self == other }' \
        'public func isComparable(with other: DimensionUnit) -> Bool { true }'
    check design-incompatible-units-accepted "DesignUnitTests|DesignStructuralPolicyTests" \
        "Points, dp, sp and px are treated as interchangeable, so a dp spacing token measures against a pt grid."
fi

if selected design-source-escaping-bypassed; then
    mutate Sources/ApexDesign/TokenExport.swift \
        'public static func quoted(_ text: String, for target: ExportTarget) -> String {
        var output = ""' \
        'public static func quoted(_ text: String, for target: ExportTarget) -> String {
        return "\"\(text)\""
        var output = ""'
    check design-source-escaping-bypassed "DesignIdentifierTests|DesignGeneratedSwiftCompilationTests" \
        "Token text is written into generated source unescaped, so a quote in a font name closes the literal."
fi

if selected design-incompatible-screenshots-compared; then
    mutate Sources/ApexDesign/VisualEvidence.swift \
        'if baseline.screen != candidate.screen { reasons.append(.differentScreen) }' \
        'if false { reasons.append(.differentScreen) }'
    mutate Sources/ApexDesign/VisualEvidence.swift \
        'if first.viewportWidth != second.viewportWidth || first.viewportHeight != second.viewportHeight {
            reasons.append(.differentViewport)
        }' \
        'if false {
            reasons.append(.differentViewport)
        }'
    check design-incompatible-screenshots-compared "DesignVisualComparisonTests|DesignCLITests" \
        "Two captures of different screens or viewports are compared as though they were the same visual workload."
fi

if selected design-missing-evidence-passes; then
    mutate Sources/ApexDesign/DesignAudit.swift \
        'outcome: .notExecuted,
                summary: "\(document.visualEvidence.count) evidence records are declared and none was loaded",' \
        'outcome: .passed,
                summary: "\(document.visualEvidence.count) evidence records are declared and none was loaded",'
    check design-missing-evidence-passes "DesignSentinelRuleTests|DesignAuditOutcomeTests" \
        "A declared evidence record that could not be read is reported as a pass."
fi

# --- platform capabilities and declared models --------------------------------

if selected required-capability-missing-passes; then
    mutate Sources/ApexEcosystem/EcosystemReport.swift \
        '                                outcome = .evidenceMissing
                                summary = "required, and nothing in the \(detection.sourceFileCount) source file(s) and \(detection.configurationFileCount) configuration document(s) in scope declares it"' \
        '                                outcome = .satisfied
                                summary = "required, and nothing in the \(detection.sourceFileCount) source file(s) and \(detection.configurationFileCount) configuration document(s) in scope declares it"'
    check required-capability-missing-passes "EcosystemPolicyTests|EcosystemCLITests" \
        "A capability the owner declared as required, with no evidence anywhere in the project, is reported as satisfied."
fi

if selected unknown-capability-reads-as-absent; then
    mutate Sources/ApexEcosystem/EcosystemReport.swift \
        'if descriptor == nil {
                    outcome = .unknownCapability' \
        'if descriptor == nil {
                    outcome = .optionalAbsent'
    check unknown-capability-reads-as-absent "EcosystemPolicyTests|EcosystemCLITests" \
        "A capability id this build has no descriptor for is reported as absent rather than unknown, so a policy written for a newer APEX silently passes."
fi

if selected unreadable-scope-establishes-absence; then
    mutate Sources/ApexEcosystem/EcosystemReport.swift \
        '                            if detection.isIncomplete {
                                outcome = .inconclusive' \
        '                            if false {
                                outcome = .inconclusive'
    check unreadable-scope-establishes-absence "EcosystemPolicyTests" \
        "A document APEX could not read no longer makes a required capability inconclusive, so an unreadable Info.plist establishes absence."
fi

if selected prohibited-capability-ignored; then
    mutate Sources/ApexEcosystem/EcosystemReport.swift \
        'case .evidenceMissing, .configurationEvidenceMissing, .prohibitedPresent,
             .unknownCapability, .inconclusive:
            return true' \
        'case .evidenceMissing, .configurationEvidenceMissing,
             .unknownCapability, .inconclusive:
            return true
        case .prohibitedPresent:
            return false'
    check prohibited-capability-ignored "EcosystemPolicyTests|EcosystemCLITests" \
        "A capability the owner explicitly prohibited is present in the project and no longer fails the gate."
fi

if selected invalid-model-metadata-accepted; then
    mutate Sources/ApexEcosystem/IntelligenceValidation.swift \
        'case .artifactAbsent, .artifactIsDirectory, .inputSchemaMissing,
             .outputSchemaMissing, .noWorkloadDeclared, .processingBoundaryUndeclared,
             .digestNotComputed:
            return true' \
        'case .artifactSizeMismatch, .artifactAbsent, .artifactIsDirectory, .inputSchemaMissing,
             .outputSchemaMissing, .noWorkloadDeclared, .processingBoundaryUndeclared,
             .digestNotComputed:
            return true'
    check invalid-model-metadata-accepted "IntelligenceEvidenceTests|EcosystemCLITests" \
        "A declared model artifact whose byte count does not match the file on disk is no longer a defect, so a document describing a different model validates."
fi

# --- authorization ------------------------------------------------------------

if selected unauthorized-use-accepted; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        '                let uses = group.all([.authorizationUsed])
                guard !uses.isEmpty else { continue }
                guard let grant = group.first(.authorizationGranted) else {' \
        '                let uses = group.all([.authorizationUsed])
                guard !uses.isEmpty, group.first(.authorizationGranted) != nil else { continue }
                guard let grant = group.first(.authorizationGranted) else {'
    check unauthorized-use-accepted "AuthorizationContractTests" \
        "A deep link or notification action uses an authorization the scenario never records a grant for, and the invariant stays silent."
fi

if selected revoked-authorization-reusable; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        'guard let revocation = group.first(.authorizationRevoked) else { continue }' \
        'guard group.first(.authorizationRevoked) == nil, let revocation = group.first(.authorizationGranted) else { continue }'
    check revoked-authorization-reusable "AuthorizationContractTests" \
        "A withdrawn consent is used afterwards and the revocation is no longer looked at."
fi

if selected cross-account-authorization-ignored; then
    mutate Sources/ApexExperience/LifecycleVerifier.swift \
        'for use in uses where use.resourceOwner?.identifier != nil
                && use.resourceOwner?.identifier != granted {' \
        'for use in uses where use.resourceOwner?.identifier != nil
                && use.resourceOwner?.identifier == granted {'
    check cross-account-authorization-ignored "AuthorizationContractTests" \
        "One account's authorization is spent on another account's behalf and the owner comparison no longer notices."
fi

# --- the Markdown boundary ----------------------------------------------------

if selected report-markdown-escaping-bypassed; then
    mutate Sources/ApexReporting/SafeText.swift \
        'public static func markdown(_ raw: String) -> String {
        var result = ""' \
        'public static func markdown(_ raw: String) -> String {
        if true { return plain(raw) }
        var result = ""'
    check report-markdown-escaping-bypassed "SafeTextTests|EcosystemCLITests" \
        "Text out of the inspected project reaches a Markdown report unescaped, so a committed path can put a link, a table column or raw HTML into a report attached to a pull request."
fi

# --- release certification ----------------------------------------------------
#
# Eight ways somebody could make `apex certify gate` approve a release it has
# no evidence for, plus the two boundaries the artifact readers rest on. Each
# one is a single edit a reviewer might wave through.

if selected certification-mandatory-requirement-ignored; then
    mutate Sources/ApexCertification/CertificationGate.swift \
        '    public var blockers: [RequirementResult] {
        results.filter { $0.mandatory && !$0.outcome.satisfiesMandatory }
    }' \
        '    public var blockers: [RequirementResult] {
        []
    }'
    check certification-mandatory-requirement-ignored "CertificationGateTests|CertifyCLITests" \
        "A mandatory requirement that did not pass stops blocking the gate, so every release passes whatever its evidence says."
fi

if selected certification-zero-tests-accepted; then
    mutate Sources/ApexCertification/CertificationEvidence.swift \
        '    public var satisfiesNonzeroExecution: Bool {
        guard let executed else { return false }
        return executed > 0
    }' \
        '    public var satisfiesNonzeroExecution: Bool {
        true
    }'
    check certification-zero-tests-accepted "CertificationGateTests|CertifyCLITests" \
        "A test record reporting zero executed tests satisfies a requirement that tests have run, so a suite that skipped everything certifies a release."
fi

if selected certification-unsupported-counts-as-pass; then
    mutate Sources/ApexCertification/CertificationGate.swift \
        '    public var satisfiesMandatory: Bool { self == .passed || self == .waived }' \
        '    public var satisfiesMandatory: Bool { self != .failed }'
    check certification-unsupported-counts-as-pass "CertificationGateTests|CertifyCLITests" \
        "An outcome this host could not establish counts as a pass, so a production gate succeeds on a machine with no Xcode, no device and no signing tool."
fi

if selected certification-expired-waiver-applies; then
    mutate Sources/ApexCertification/CertificationEvidence.swift \
        '        guard instant < expiresAt else { return false }
        return stages.isEmpty || stages.contains(stage)' \
        '        return stages.isEmpty || stages.contains(stage)'
    check certification-expired-waiver-applies "CertificationGateTests" \
        "A waiver stays in force past its expiry, so an exception accepted once never has to be reviewed again."
fi

if selected certification-declared-digest-accepted; then
    mutate Sources/ApexCertification/CertificationGate.swift \
        '            case .absent, .declared:
                return result(
                    .incomplete,
                    "no digest was computed for the artifact, so the declared one establishes nothing about its bytes"
                )' \
        '            case .absent, .declared:
                return result(
                    .passed,
                    "no digest was computed for the artifact, so the declared one establishes nothing about its bytes"
                )'
    check certification-declared-digest-accepted "CertificationGateTests" \
        "A digest nobody recomputed satisfies the digest requirement, so a document claiming the right hash is enough to certify any bytes."
fi

if selected certification-dirty-tree-ignored; then
    mutate Sources/ApexCertification/CertificationGate.swift \
        '            if candidate.source.dirty == true {
                return result(
                    .failed,
                    "the working tree was dirty when this evidence was recorded, so the artifact cannot be attributed to \(revision)",' \
        '            if candidate.source.dirty == false {
                return result(
                    .failed,
                    "the working tree was dirty when this evidence was recorded, so the artifact cannot be attributed to \(revision)",'
    check certification-dirty-tree-ignored "CertificationGateTests|CertifyCLITests" \
        "An artifact built from a dirty working tree satisfies source correspondence, so a release is attributed to a revision it cannot be rebuilt from."
fi

if selected certification-imported-evidence-counts-as-local; then
    mutate Sources/ApexCertification/CertificationEvidence.swift \
        '    public var isLocallyExecuted: Bool { self == .localExecution }' \
        '    public var isLocallyExecuted: Bool { self != .declared }'
    check certification-imported-evidence-counts-as-local "CertificationGateTests" \
        "Evidence that arrived as a document counts as evidence APEX executed, so a requireLocalExecution requirement is satisfied by a file somebody wrote."
fi

if selected certification-hostile-archive-still-read; then
    mutate Sources/ApexCertification/ArchiveInventory.swift \
        '        case .pathTraversal, .absolutePath, .windowsAbsolutePath, .symlink,
             .duplicateEntry, .entryCountExceeded, .uncompressedSizeExceeded,
             .compressionRatioExceeded, .unsafeEntryName, .malformedMetadata,
             .archiveTooLarge, .inconsistentMetadata:
            return true
        case .nestedArchive:
            return false' \
        '        case .nestedArchive, .pathTraversal, .absolutePath, .windowsAbsolutePath,
             .symlink, .duplicateEntry, .entryCountExceeded, .uncompressedSizeExceeded,
             .compressionRatioExceeded, .unsafeEntryName, .malformedMetadata,
             .archiveTooLarge, .inconsistentMetadata:
            return false'
    check certification-hostile-archive-still-read "ArchiveSecurityTests|CertifyCLITests" \
        "No archive defect marks an artifact as unsafe to extract, so a report tells a consumer it is safe to unzip an archive carrying a traversing name or a symbolic link."
fi

if selected certification-unsafe-entry-name-allowed; then
    mutate Sources/ApexCertification/ArchiveInventory.swift \
        '    public static func unsafeNameReason(_ name: String) -> String? {' \
        '    public static func unsafeNameReason(_ name: String) -> String? {
        if true { return nil }'
    check certification-unsafe-entry-name-allowed "ArchiveSecurityTests" \
        "An entry name carrying a control character, an escape sequence or a newline is no longer unsafe, so a crafted name reaches a report as structure."
fi

if selected certification-terminal-escaping-bypassed; then
    mutate Sources/ApexReporting/TerminalLine.swift \
        '        public mutating func appendInterpolation(_ value: String) {
            accumulated += SafeText.plain(value)
        }' \
        '        public mutating func appendInterpolation(_ value: String) {
            accumulated += value
        }'
    check certification-terminal-escaping-bypassed "TerminalEscapingTests|CertifyCLITests" \
        "A value interpolated into a terminal line is no longer sanitized, so an artifact entry name or a project name can drive the reader terminal: clear the screen, move the cursor over a real count, open a hyperlink or write the clipboard."
fi

# --- the evidence a gate reads ------------------------------------------------
#
# Four ways a requirement could report a pass, or stop being reachable at all,
# because of how the report that feeds it is read. Each of these was a real
# defect found in Round 09 by running the pipeline end to end: three of the four
# report readers looked for a key no command writes, so `security_rules`,
# `design_checks` and `accessibility_evidence` could never pass, and
# `performance_budgets` had no flag to supply its evidence with.

if selected certification-audit-report-key-wrong; then
    mutate Sources/ApexCLI/CertifyCommands.swift \
        'if let rules = audit.object["evaluations"] as? [[String: Any]] {' \
        'if let rules = audit.object["ruleOutcomes"] as? [[String: Any]] {'
    check certification-audit-report-key-wrong "ReferenceApplicationTests|CertifyCLITests" \
        "The audit report is read under a key 'apex audit --json' does not write, so every rule that ran clean is invisible and a mandatory security_rules requirement can never pass."
fi

if selected certification-design-report-key-wrong; then
    mutate Sources/ApexCLI/CertifyCommands.swift \
        'if let checks = design.object["evaluations"] as? [[String: Any]] {' \
        'if let checks = design.object["checks"] as? [[String: Any]] {'
    check certification-design-report-key-wrong "CertifyCLITests|ReferenceApplicationTests" \
        "The design report is read under a key 'apex design audit --json' does not write, so a design_checks requirement reports that every named check established nothing."
fi

if selected certification-accessibility-needs-no-device; then
    mutate Sources/ApexCertification/CertificationGate.swift \
        '                let needsDevice = outcome.hasPrefix("requires_native_verification")' \
        '                let needsDevice = false'
    check certification-accessibility-needs-no-device "ReferenceApplicationTests" \
        "An accessibility requirement a device is needed for is reported as a product defect rather than as evidence this host cannot produce, which is the distinction the unsupported outcome exists for."
fi

if selected performance-trace-budget-unreachable; then
    mutate Sources/ApexPerformance/BenchmarkDefinition.swift \
        'guard seen.contains(budget.benchmark) || budget.traceDerivedBenchmark else {' \
        'guard seen.contains(budget.benchmark) else {'
    check performance-trace-budget-unreachable "BenchmarkDefinitionTests" \
        "A budget on a scenario measured from an interaction trace is refused at load, because a trace-derived scenario has no executable to declare: the documented workflow becomes unusable and no interaction metric can be budgeted."
fi

if selected ecosystem-plist-array-member-ignored; then
    mutate Sources/ApexEcosystem/PlatformCapability.swift \
        '        return requiredArrayMembers.contains { members.contains(.string($0)) }' \
        '        return true'
    check ecosystem-plist-array-member-ignored "ReferenceApplicationTests|EcosystemCapabilityTests" \
        "An array-valued Info.plist key matches a signal whatever is in the array, so UIBackgroundModes carrying only 'processing' reports push notifications: an over-report that would fail a prohibited-capability gate for something the document does not declare."
fi

# --- the agent layer ----------------------------------------------------------
#
# Seven bypasses, each one a way to make APEX tell a coding agent something
# untrue, or to let a model-generated request reach something it must not.

if selected agent-root-confinement-removed; then
    mutate Sources/ApexAgent/AgentScope.swift \
        '        guard parts.count >= rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else {
            return nil
        }
        return Array(parts.dropFirst(rootParts.count))' \
        '        return Array(parts.dropFirst(min(rootParts.count, parts.count)))'
    check agent-root-confinement-removed "AgentScopeTests|AgentProtocolTests" \
        "Containment no longer holds, so an absolute path, a traversal and a symbolic link out of the project all resolve: a model-generated argument reads any file on the machine."
fi

if selected agent-unauthorized-execution-allowed; then
    mutate Sources/ApexAgent/AgentScope.swift \
        '    public init(root: URL, allowsExecution: Bool = false, limits: AgentLimits = .default) throws {' \
        '    public init(root: URL, allowsExecution: Bool = true, limits: AgentLimits = .default) throws {'
    check agent-unauthorized-execution-allowed "AgentScopeTests|AgentProtocolTests" \
        "The scope defaults to allowing execution, so the one field that says whether a build or a benchmark may be spawned is on by default and no caller had to ask for it."
fi

if selected agent-owner-configuration-overwritten; then
    mutate Sources/ApexAgent/AgentInstallation.swift \
        '        guard let entry = recorded[key] else {
            return PlannedChange(
                url: url, label: key, action: .conflictExistingIntegration, kind: kind, contents: nil,
                note: "a file is already here that APEX did not write; move it aside and run install again"
            )
        }
        guard entry.hash == FindingFingerprint.hash(existing) else {
            return PlannedChange(
                url: url, label: key, action: .conflictOwnerModified, kind: kind, contents: nil,
                note: "APEX wrote this file and it has been edited since; your edit is kept"
            )
        }' \
        '        _ = recorded[key]'
    check agent-owner-configuration-overwritten "AgentInstallTests" \
        "Neither conflict is detected, so a skill file the developer wrote, and one APEX wrote and the developer then edited, are both overwritten by install."
fi

if selected agent-stale-evidence-marked-current; then
    mutate Sources/ApexAgent/ContextEngine.swift \
        '    public static func freshness(of recorded: String?, against tree: String?, exists: Bool) -> EvidenceFreshness {' \
        '    public static func freshness(of recorded: String?, against tree: String?, exists: Bool) -> EvidenceFreshness {
        if true { return .current }'
    check agent-stale-evidence-marked-current "AgentContextTests" \
        "Every stored run reports as current, so a verification recorded at another revision — or never recorded at all — is handed to an agent as the state of the tree in front of it."
fi

if selected agent-critical-findings-dropped; then
    mutate Sources/ApexAgent/AgentContext.swift \
        '    public static let undroppableSeverities: Set<FindingSeverity> = [.critical, .high]' \
        '    public static let undroppableSeverities: Set<FindingSeverity> = []'
    check agent-critical-findings-dropped "AgentContextTests" \
        "No severity is protected from the byte budget, so a compact context drops a critical finding to fit a number and reports the project as having fewer problems than it has."
fi

if selected agent-release-blockers-hidden; then
    mutate Sources/ApexAgent/ContextEngine.swift \
        '        let blockers = report.results
            .filter { $0.mandatory && !$0.outcome.satisfiesMandatory }' \
        '        let blockers = report.results
            .filter { _ in false }'
    check agent-release-blockers-hidden "AgentContextTests" \
        "A mandatory requirement that did not pass is no longer a blocker, so a context document reports a release as unblocked while the gate it would face fails."
fi

if selected agent-mcp-output-contaminated; then
    mutate Sources/ApexAgent/AgentText.swift \
        '        guard text.unicodeScalars.contains(where: SafeText.isControl) else { return text }' \
        '        if true { return text }'
    check agent-mcp-output-contaminated "AgentProtocolTests" \
        "Project text reaches a tool result unsanitized, so a crafted file name carries an escape sequence into the client terminal, and a newline into the stdio framing that every later response depends on."
fi

# --- evidence integrity -------------------------------------------------------
#
# The first six are the correction to the report-substitution defect. Each one
# re-opens exactly one of the twelve substitutions and must be caught.

if selected foreign-report-certifies-release; then
    # The headline defect: a report about another project satisfies a mandatory
    # requirement. Project correspondence stops being binding.
    mutate Sources/ApexCertification/EvidenceCorrespondence.swift \
        'public static let alwaysBinding: [EvidenceIdentityField] = [.project, .payload]' \
        'public static let alwaysBinding: [EvidenceIdentityField] = []'
    check foreign-report-certifies-release "EvidenceSubstitutionTests|CertifyCLITests" \
        "A clean audit report from an unrelated project certifies this release again, which is the Round 10 P0 defect."
fi

if selected modified-report-accepted; then
    # The payload digest no longer decides anything, so a report edited after
    # it was produced reads as unmodified.
    mutate Sources/ApexCertification/EvidenceCorrespondence.swift \
        'let matched = expected == found' \
        'let matched = expected == found || field == .payload'
    check modified-report-accepted "EvidenceSubstitutionTests" \
        "A report whose bytes do not match the digest the candidate declared reads as unmodified."
fi

if selected read-document-claims-local-execution; then
    # The reader believes the document's own claim instead of establishing a
    # trust of its own, so a file on disk carries a claim only a run can make.
    #
    # Mutating `ceilingForReadDocument` upward was tried first and caught
    # nothing, because effectiveTrust computes min(.integrityChecked, ceiling)
    # and raising a ceiling clamps nothing. An ineffective mutation is not a
    # passing control, and that is why this one targets the return value.
    mutate Sources/ApexCertification/EvidenceCorrespondence.swift \
        'return min(payloadMatched ? .integrityChecked : .imported, EvidenceTrust.ceilingForReadDocument)' \
        'return declared ?? (payloadMatched ? .integrityChecked : .imported)'
    check read-document-claims-local-execution "EvidenceSubstitutionTests" \
        "A report claiming it was locally executed is believed, so a file on disk carries a claim only a run can make."
fi

if selected legacy-report-reads-as-corresponding; then
    # A report with no envelope is treated as though every field matched,
    # which is how an old report satisfies an identity requirement by saying
    # nothing.
    mutate Sources/ApexCertification/EvidenceCorrespondence.swift \
        'guard !legacy else { return .producerAsserted }' \
        'guard !legacy else { return .integrityChecked }'
    check legacy-report-reads-as-corresponding "EvidenceSubstitutionTests" \
        "A pre-Round-10 report with no envelope reaches integrity_checked, so saying nothing is as good as corresponding."
fi

if selected synthetic-evidence-promoted; then
    # A fixture that happens to name the right project is promoted to the
    # trust of a real reading.
    mutate Sources/ApexCertification/EvidenceCorrespondence.swift \
        'if declared == .synthetic { return .synthetic }' \
        'if declared == .synthetic, false { return .synthetic }'
    check synthetic-evidence-promoted "EvidenceSubstitutionTests" \
        "Synthetic evidence is promoted by corresponding, so an authored fixture satisfies a mandatory gate."
fi

if selected mandatory-requirement-has-no-trust-floor; then
    # A mandatory requirement that declares no minimum accepts anything.
    mutate Sources/ApexCertification/ReleasePolicy.swift \
        'return mandatory ? .imported : nil' \
        'return nil'
    check mandatory-requirement-has-no-trust-floor "EvidenceSubstitutionTests" \
        "A mandatory requirement accepts evidence of any trust, so a fixture or a bare producer claim satisfies it."
fi

if selected input-identity-silently-unavailable; then
    # A truncated or unavailable input identity reads as comparable, so two
    # different input states compare equal by both being unknown.
    mutate Sources/ApexCore/EvidenceEnvelope.swift \
        'public var isComparable: Bool { combinedDigest != nil && !truncated }' \
        'public var isComparable: Bool { true }'
    check input-identity-silently-unavailable "EvidenceTests|EvidenceSubstitutionTests" \
        "An input identity nobody could compute reads as comparable, so evidence from a different input state satisfies a current-state requirement."
fi

# --- reliability --------------------------------------------------------------

if selected reliability-invariant-never-evaluated; then
    # Every reliability invariant stops being evaluated. A contract that
    # declares a retry policy gets silence, and silence reads as a pass.
    mutate Sources/ApexExperience/ReliabilityVerifier.swift \
        '        for group in index.operations {
            guard let operationContract = contract.operationContract(for: group.subject) else { continue }' \
        '        for group in index.operations where false {
            guard let operationContract = contract.operationContract(for: group.subject) else { continue }'
    check reliability-invariant-never-evaluated "ReliabilityVerificationTests" \
        "No retry or deadline invariant is evaluated, so a declared contract establishes nothing and reports nothing."
fi

if selected retry-attempts-counted-not-read; then
    # Attempts are counted from repetitions instead of read from the attempt
    # field, so a trace truncated by a byte budget under-reports the budget it
    # actually spent.
    mutate Sources/ApexExperience/ReliabilityVerifier.swift \
        '            let attempts = group.events.compactMap(\.attempt)' \
        '            let attempts = [group.count(.operationRetried)]'
    check retry-attempts-counted-not-read "ReliabilityVerificationTests" \
        "The retry budget is counted from repetitions rather than read, so a truncated trace reports a budget it did not spend."
fi

if selected empty-denominator-reads-as-perfect; then
    # A ratio over no observations becomes 1.0 instead of unavailable, which
    # is how a scenario that measured nothing reports a perfect success rate.
    # The guard line alone appears twice in this file (here and in the
    # rebuffer ratio), so the anchor carries the line after it.
    mutate Sources/ApexExperience/ScenarioMeasurement.swift \
        'guard denominator > 0 else {
            let unfinished = inFlight > 0' \
        'guard denominator >= 0 else {
            let unfinished = inFlight > 0'
    check empty-denominator-reads-as-perfect "ReliabilityVerificationTests|DurableWriteRecoveryTests" \
        "A ratio over an empty denominator produces a number, so a scenario with nothing to measure reports a rate."
fi

if selected duplicate-side-effect-key-printed; then
    # The idempotency key reaches the report, so a product deriving one from a
    # payment reference puts that reference in a document meant to be shared.
    mutate Sources/ApexExperience/ReliabilityVerifier.swift \
        '                subject: ExperienceRedaction.idempotencyToken(key),' \
        '                subject: key,'
    check duplicate-side-effect-key-printed "ReliabilityVerificationTests" \
        "An idempotency key is printed into a violation, so a key derived from a payment reference leaves the machine."
fi

# --- the concurrency check's negative control ---------------------------------

if selected concurrency-mode-control-removed; then
    # The negative control is skipped, so a compiler ignoring the language
    # mode produces a pass over sources nobody checked.
    mutate Sources/ApexSwift/SwiftConcurrencyCheck.swift \
        '        if case .failed(let reason) = await verifyModeIsInEffect(' \
        '        if false, case .failed(let reason) = await verifyModeIsInEffect('
    check concurrency-mode-control-removed "SwiftConcurrencyCheckTests" \
        "The language-mode control is skipped, so a compiler ignoring -swift-version reports a pass over unchecked sources."
fi

# --- networking ---------------------------------------------------------------

if selected network-invariant-never-evaluated; then
    # Every network invariant stops being evaluated. A contract declaring a
    # retry ceiling, a cache partition and a cleartext prohibition gets
    # silence back, and silence reads as a pass.
    mutate Sources/ApexExperience/NetworkVerifier.swift \
        '        let policy = contract.network
        guard policy.isConfigured else { return }' \
        '        let policy = contract.network
        guard policy.isConfigured, false else { return }'
    check network-invariant-never-evaluated "NetworkVerificationTests" \
        "No network invariant is evaluated, so a declared contract establishes nothing and reports nothing."
fi

if selected network-silent-transport-reads-as-secure; then
    # A request that records neither a scheme nor a transport falls through to
    # a pass instead of being reported as undecidable. Omitting the field
    # would make a cleartext request read as clean.
    mutate Sources/ApexExperience/NetworkVerifier.swift \
        '                    guard network.recordsTransport else {
                        silent.append(event)
                        continue
                    }' \
        '                    guard network.recordsTransport else {
                        continue
                    }'
    check network-silent-transport-reads-as-secure "NetworkVerificationTests" \
        "A request recording no transport at all passes the cleartext invariant instead of reporting it could not be decided."
fi

if selected network-cache-owner-mismatch-ignored; then
    # One cache key read under two accounts stops being a violation, which is
    # the cross-user contamination defect the invariant exists for.
    mutate Sources/ApexExperience/NetworkVerifier.swift \
        '        guard identifiers.count > 1 else { return }' \
        '        guard identifiers.count > 2_000_000 else { return }'
    check network-cache-owner-mismatch-ignored "NetworkVerificationTests" \
        "A cache entry read under two different account owners is no longer reported."
fi

if selected network-unknown-freshness-reads-as-fresh; then
    # A cache read with no age or no lifetime passes instead of reporting that
    # freshness is undecidable, so a project that records neither gets a clean
    # cache verdict for free.
    mutate Sources/ApexExperience/NetworkVerifier.swift \
        '                    if !undecidedReported {
                        state.undecided(
                            descriptor,
                            subject: subject,
                            reason: "a cache read of this entry records no ageNanoseconds, no freshnessLifetimeNanoseconds, or neither, and APEX supplies no freshness lifetime of its own"
                        )' \
        '                    if false {
                        state.undecided(
                            descriptor,
                            subject: subject,
                            reason: "a cache read of this entry records no ageNanoseconds, no freshnessLifetimeNanoseconds, or neither, and APEX supplies no freshness lifetime of its own"
                        )'
    check network-unknown-freshness-reads-as-fresh "NetworkVerificationTests" \
        "A cache read recording no age and no lifetime passes the freshness invariant silently."
fi

if selected network-unsafe-retry-key-ignored; then
    # A POST retried with nothing to recognise the repeat by stops being a
    # critical finding, which is the duplicate side effect the invariant is
    # there to catch.
    mutate Sources/ApexExperience/NetworkVerifier.swift \
        '            if unsafeSends.count > 1 {' \
        '            if unsafeSends.count > 1, false {'
    check network-unsafe-retry-key-ignored "NetworkVerificationTests" \
        "An unkeyed POST retried twice no longer violates the idempotency invariant."
fi

if selected network-budget-measured-to-first-terminal; then
    # The Round 11 defect, reintroduced: a total timeout budget measured to the
    # operation's first terminal event ends at the failure that caused the
    # retry, so no retried operation can ever exceed its budget.
    mutate Sources/ApexExperience/NetworkVerifier.swift \
        '        guard let terminal = terminals.max(by: earlier) else {' \
        '        guard let terminal = terminals.min(by: earlier) else {'
    check network-budget-measured-to-first-terminal "NetworkVerificationTests" \
        "A total timeout budget measured to the first terminal event, so a retried operation can never exceed it."
fi

if selected network-resumption-satisfied-by-any-later; then
    # The Round 11 defect, reintroduced: one resumption late in a stream
    # satisfies every reconnection before it, so a session that restarted
    # delivery repeatedly reports one clean resumption.
    mutate Sources/ApexExperience/NetworkVerifier.swift \
        '                    let deadline = nextBreak?.sequence ?? Int.max' \
        '                    let deadline = Int.max'
    check network-resumption-satisfied-by-any-later "NetworkVerificationTests" \
        "A single late resumption satisfies every earlier reconnection, so restarted delivery goes unreported."
fi

if selected network-interruption-counts-as-an-ending; then
    # The Round 11 defect, reintroduced: any stream.interrupted satisfies
    # requireTerminalEvent, so a stream that dropped, reconnected and whose
    # trace simply stops reads as one that said how it ended.
    mutate Sources/ApexExperience/NetworkVerifier.swift \
        '            let last = group.events.max(by: earlier)' \
        '            let last = group.events.first { $0.kind.isStreamTerminal }'
    check network-interruption-counts-as-an-ending "NetworkVerificationTests" \
        "An interruption followed by a reconnection satisfies requireTerminalEvent, so an unfinished stream reads as finished."
fi

if selected network-simulated-fault-goes-inert; then
    # A simulated fault emits well-behaved traffic instead of the defect it is
    # named for. The simulator would then report a clean run for a scenario
    # that establishes nothing, which is worse than no simulator at all.
    mutate Sources/ApexExperience/NetworkSimulation.swift \
        '        case .redirectCredentialLeak:
            emitRedirectLeak(&recorder, &clock, &sequence)' \
        '        case .redirectCredentialLeak:
            emitHealthyRequest(&recorder, &clock, &sequence)'
    check network-simulated-fault-goes-inert "NetworkSimulationTests" \
        "A fault stops emitting its defect, so the simulation reports nothing and reads as healthy."
fi

if selected network-structural-defect-not-reported; then
    # A response with no status, a request with no method or a cache event with
    # no key digest stops being a producer defect, so an unusable trace reads
    # as evidence.
    mutate Sources/ApexExperience/TraceValidation.swift \
        '            defects += networkFields(of: event, scenarioID: id)' \
        '            defects += networkFields(of: event, scenarioID: id).prefix(0)'
    check network-structural-defect-not-reported "NetworkVerificationTests" \
        "A statusless response and a methodless request are no longer structural defects, so an unusable trace reads as evidence."
fi


printf '\n=== canonical integrity ===\n'
restore
mark_state "idle"

INTEGRITY_FAILED=0

CANONICAL_AFTER="$(canonical_digest)"
if [ "$CANONICAL_BEFORE" = "$CANONICAL_AFTER" ]; then
    printf 'canonical sources unchanged: %s\n' "$CANONICAL_AFTER"
else
    printf 'CANONICAL SOURCES CHANGED: a mutation reached the repository.\n'
    printf '  before %s\n  after  %s\n' "$CANONICAL_BEFORE" "$CANONICAL_AFTER"
    git -C "$ROOT" status --porcelain -- "${CANONICAL_SCOPE[@]}" | sed 's/^/  /'
    INTEGRITY_FAILED=1
fi

BINARY_AFTER="$(binary_digest)"
if [ "$BINARY_BEFORE" = "$BINARY_AFTER" ]; then
    printf 'canonical binary unchanged: %s\n' "$BINARY_AFTER"
else
    printf 'CANONICAL BINARY CHANGED: a mutant was compiled into .build/debug/apex.\n'
    printf '  before %s\n  after  %s\n' "$BINARY_BEFORE" "$BINARY_AFTER"
    INTEGRITY_FAILED=1
fi

# The copy is disposable, and keeping it is only worth the disk while a sweep
# may be resumed. A completed sweep gives it back.
if [ "$FAILED" -eq 0 ] && [ "$SKIPPED" -eq 0 ] && [ ${#SELECTED[@]} -eq 0 ]; then
    rm -rf "$TREE"
    printf 'mutation tree discarded.\n'
else
    printf 'mutation tree kept at %s for --resume.\n' "$TREE"
fi

printf '\n=== accounting ===\n'
total=$((PASSED + FAILED + SKIPPED))
printf 'caught %d · not caught %d · already recorded %d · controls touched %d\n' \
    "$PASSED" "$FAILED" "$SKIPPED" "$total"
printf 'registered controls: %d\n' "$(sed -n 's/^if selected \([a-z0-9-]*\); then$/\1/p' "$0" | wc -l)"
printf 'per-control results: %s\n' "$RESULTS"

if [ "$INTEGRITY_FAILED" -ne 0 ]; then
    printf '\nISOLATION FAILED. Do not trust this run, and do not trust .build/debug/apex.\n'
    exit 3
fi
if [ "$FAILED" -gt 0 ]; then
    printf '\n%d control(s) did not establish their guard.\n' "$FAILED"
    exit 1
fi
if [ "$PASSED" -eq 0 ] && [ "$SKIPPED" -eq 0 ]; then
    printf '\nNOTHING RAN. A sweep that selects no control proves nothing.\n'
    exit 1
fi
printf '\nall %d bypasses caught.\n' "$PASSED"
