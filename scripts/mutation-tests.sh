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
RUNNER="${RUNNER:-./scripts/swift-docker.sh}"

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

# --- APEX Velocity and Efficiency ---------------------------------------------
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
             .outputSchemaMissing, .noWorkloadDeclared, .processingBoundaryUndeclared:
            return true' \
        'case .artifactSizeMismatch, .artifactAbsent, .artifactIsDirectory, .inputSchemaMissing,
             .outputSchemaMissing, .noWorkloadDeclared, .processingBoundaryUndeclared:
            return true'
    check invalid-model-metadata-accepted "IntelligenceEvidenceTests|EcosystemCLITests" \
        "A declared model artifact whose byte count does not match the file on disk is no longer a defect, so a document describing a different model validates."
fi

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

printf '\n'
if [ "$FAILED" -gt 0 ]; then
    printf '%d of %d bypasses were NOT caught.\n' "$FAILED" "$((PASSED + FAILED))"
    exit 1
fi
printf 'all %d bypasses caught.\n' "$PASSED"
