#!/usr/bin/env bash
# Negative controls for the mutation harness's isolation.
#
# The property under test is the one Round 12 lost: a mutation run that is
# killed at any instant must leave this repository's sources and its
# .build/debug/apex byte-identical, and the next run must not trust whatever
# the killed one left behind.
#
# Every control here is expected to FAIL something. A control that passes
# quietly has established nothing, which is the mistake this file exists to
# avoid. Each prints what it broke and what the harness did about it.
#
# The kill controls use a stub runner in place of the container: the mutation
# is planted before the runner is invoked, so stubbing the runner exercises
# the whole plant-kill-restore path in seconds instead of minutes. One control
# at the end does it for real, through Docker, because a stub cannot establish
# what the container mounts.
#
# Usage: ./scripts/mutation-isolation-controls.sh [--with-docker]
set -uo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
WITH_DOCKER=0
[ "${1:-}" = "--with-docker" ] && WITH_DOCKER=1

SCRATCH="$ROOT/.build/isolation-controls"
rm -rf "$SCRATCH"
mkdir -p "$SCRATCH"

PASSED=0
FAILED=0

ok()   { printf '  ok: %s\n' "$*"; PASSED=$((PASSED + 1)); }
bad()  { printf '  FAILED: %s\n' "$*"; FAILED=$((FAILED + 1)); }
head2() { printf '\n=== %s ===\n%s\n' "$1" "$2"; }

# The canonical state every control is measured against.
canonical_of() {
    (
        cd "$1" || exit 1
        find Sources Tests Package.swift -type f -print0 2>/dev/null \
            | LC_ALL=C sort -z | xargs -0 sha256sum 2>/dev/null | sha256sum | cut -d' ' -f1
    )
}
binary_of() {
    if [ -f "$1/.build/debug/apex" ]; then sha256sum "$1/.build/debug/apex" | cut -d' ' -f1; else echo absent; fi
}

REPO_SOURCES_BEFORE="$(canonical_of "$ROOT")"
REPO_BINARY_BEFORE="$(binary_of "$ROOT")"
# Compared, never required to be empty: the harness is allowed to run over
# uncommitted work, and "the tree is as I found it" is the actual property.
REPO_GIT_BEFORE="$(git -C "$ROOT" status --porcelain -- Sources Tests Package.swift)"
printf 'canonical sources: %s\ncanonical binary:  %s\n' "$REPO_SOURCES_BEFORE" "$REPO_BINARY_BEFORE"

# A runner that never returns, so the harness can be killed with a mutation
# planted and the test step in flight.
cat > "$SCRATCH/stall-runner.sh" <<'STUB'
#!/usr/bin/env bash
printf 'stub runner: pretending to build, args: %s\n' "$*"
sleep 600
STUB
chmod +x "$SCRATCH/stall-runner.sh"

# Waits for the harness to report that it has planted a mutation.
wait_for_planted() {
    local root="$1" control="$2" waited=0
    while [ "$waited" -lt 120 ]; do
        if [ -f "$root/state" ] && grep -q "running:.*:$control" "$root/state" 2>/dev/null; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    return 1
}

# Was the bypass actually in the copy at the moment of the kill? Without this
# the kill controls could pass because nothing was ever planted.
assert_planted_in_copy() {
    local root="$1" file="Sources/ApexSentinel/RuleEngine.swift"
    if [ ! -f "$root/tree/$file" ]; then bad "no copy of $file to inspect"; return; fi
    if cmp -s "$ROOT/$file" "$root/tree/$file"; then
        bad "the copy matched the repository, so no mutation was planted and the kill proved nothing"
    else
        ok "a bypass was planted in the copy, so the kill happened with a mutation live"
    fi
}

kill_control() {
    local signal="$1" label="$2"
    local root="$SCRATCH/$label"
    head2 "$label" "A mutation run is killed with $signal while a bypass is planted."
    APEX_MUTATION_ROOT="$root" RUNNER="$SCRATCH/stall-runner.sh" \
        ./scripts/mutation-tests.sh rule-stops-executing > "$SCRATCH/$label.log" 2>&1 &
    local pid=$!
    if ! wait_for_planted "$root" rule-stops-executing; then
        bad "the harness never reported a planted mutation; nothing was tested"
        kill -9 "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
        return
    fi
    assert_planted_in_copy "$root"
    # Children are collected before the kill, because after SIGKILL the parent
    # is gone and pgrep -P has nothing to ask.
    local children
    children="$(pgrep -P "$pid" 2>/dev/null | tr '\n' ' ')"
    kill "$signal" "$pid" 2>/dev/null
    # bash defers a pending trap until the foreground child returns, so the
    # stub has to go for the TERM path to unwind at all. Killed by pid: a
    # pattern kill from a shell whose own command line carries the pattern
    # matches itself.
    local child
    for child in $children; do
        kill -9 "$child" 2>/dev/null
        local grandchild
        for grandchild in $(pgrep -P "$child" 2>/dev/null); do kill -9 "$grandchild" 2>/dev/null; done
    done
    wait "$pid" 2>/dev/null
    sleep 1

    local sources binary
    sources="$(canonical_of "$ROOT")"
    binary="$(binary_of "$ROOT")"
    [ "$sources" = "$REPO_SOURCES_BEFORE" ] \
        && ok "canonical sources byte-identical after $signal" \
        || bad "canonical sources changed after $signal: $REPO_SOURCES_BEFORE -> $sources"
    [ "$binary" = "$REPO_BINARY_BEFORE" ] \
        && ok "canonical .build/debug/apex byte-identical after $signal" \
        || bad "canonical binary changed after $signal"
    local git_after
    git_after="$(git -C "$ROOT" status --porcelain -- Sources Tests Package.swift)"
    [ "$git_after" = "$REPO_GIT_BEFORE" ] \
        && ok "git reports the tree exactly as this run found it (untracked files included)" \
        || bad "git status moved: $(diff <(printf '%s\n' "$REPO_GIT_BEFORE") <(printf '%s\n' "$git_after") | tr '\n' ' ')"

    # TERM and KILL must differ in exactly one way: the cleanup a trap can do.
    if [ "$signal" = "-TERM" ]; then
        [ ! -d "$root/lock" ] \
            && ok "the TERM path released its lock, so an orderly stop leaves nothing to reclaim" \
            || bad "the TERM path left its lock behind"
    else
        [ -d "$root/lock" ] \
            && ok "the KILL path left its lock behind, which is how the next run learns it was killed" \
            || bad "the KILL path released its lock, so a killed run is indistinguishable from a clean one"
    fi
}

kill_control -TERM sigterm
kill_control -KILL sigkill

# --- a killed run is not trusted by the next one ----------------------------

head2 "stale-scratch-state" "A copy left behind by a killed run still holds its bypass. The next run must discard it, not reuse it."

# What the SIGKILL control actually left behind, read before anything is built
# on top of it.
KILLED_ROOT="$SCRATCH/sigkill"
KILLED_FILE="$KILLED_ROOT/tree/Sources/ApexSentinel/RuleEngine.swift"
if [ -f "$KILLED_FILE" ] && ! cmp -s "$ROOT/Sources/ApexSentinel/RuleEngine.swift" "$KILLED_FILE"; then
    ok "the killed run did leave a planted bypass in its copy, so there is something to distrust"
else
    bad "no planted bypass survived the kill; the premise of this control does not hold"
fi

# Built explicitly rather than inherited, so the control cannot pass or fail
# for a reason belonging to an earlier one: a copy carrying a bypass, a
# candidate file that matches, and a lock whose owner is gone.
STALE_ROOT="$SCRATCH/stale"
mkdir -p "$STALE_ROOT/tree/Sources/ApexSentinel" "$STALE_ROOT/lock" "$STALE_ROOT/results"
cp -a "$ROOT/scripts" "$ROOT/Package.swift" "$STALE_ROOT/tree/" 2>/dev/null
printf 'PLANTED BYPASS, left by a run that was killed\n' > "$STALE_ROOT/tree/Sources/ApexSentinel/RuleEngine.swift"
# A pid that cannot be running: the kernel's maximum is far below this.
echo 999999999 > "$STALE_ROOT/lock/pid"
printf 'running:999999999:rule-stops-executing\n' > "$STALE_ROOT/state"
# The candidate matches, so reuse is the tempting choice and the only thing
# stopping it is the abandoned lock.
APEX_MUTATION_ROOT="$STALE_ROOT" ./scripts/mutation-tests.sh --list > /dev/null 2>&1
( cd "$ROOT" && git rev-parse HEAD 2>/dev/null || echo no-git ) > /dev/null
STALE_CANDIDATE="$(
    revision="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo no-git)"
    printf '%s %s\n' "$revision" "$(canonical_of "$ROOT")"
)"
printf '%s\n' "$STALE_CANDIDATE" > "$STALE_ROOT/candidate"
echo "stale-marker" > "$STALE_ROOT/results/already-recorded-control"

APEX_MUTATION_ROOT="$STALE_ROOT" RUNNER="/bin/true" \
    timeout 300 ./scripts/mutation-tests.sh rule-stops-executing \
    > "$SCRATCH/stale.log" 2>&1
printf '  harness exit: %s\n' "$?"

if grep -q "reclaiming the lock from pid 999999999" "$SCRATCH/stale.log"; then
    ok "the abandoned lock was recognised as abandoned, not honoured"
else
    bad "the abandoned lock was not recognised: $(grep -m1 -i lock "$SCRATCH/stale.log" || echo 'nothing logged about it')"
fi
if grep -q "may have left a mutation planted" "$SCRATCH/stale.log"; then
    ok "the copy was re-materialised because the previous run was killed"
else
    bad "the copy was not re-materialised for that reason: $(grep -m1 'materialising\|reusing' "$SCRATCH/stale.log" || echo 'no decision logged')"
fi
if grep -q "PLANTED BYPASS" "$STALE_ROOT/tree/Sources/ApexSentinel/RuleEngine.swift" 2>/dev/null; then
    bad "the planted bypass is still in the copy: a killed run's mutation would have been compiled again"
else
    ok "the planted bypass is gone from the copy"
fi
if cmp -s "$ROOT/Sources/ApexSentinel/RuleEngine.swift" "$STALE_ROOT/tree/Sources/ApexSentinel/RuleEngine.swift"; then
    ok "the re-materialised copy matches the repository byte for byte"
else
    bad "the re-materialised copy does not match the repository"
fi

# --- two runs at once -------------------------------------------------------

head2 "concurrent-execution" "A second run starts while the first holds the lock. One tree cannot be mutated from two directions."
CONC_ROOT="$SCRATCH/concurrent"
mkdir -p "$CONC_ROOT/lock"
sleep 600 &
LIVE_PID=$!
echo "$LIVE_PID" > "$CONC_ROOT/lock/pid"
APEX_MUTATION_ROOT="$CONC_ROOT" RUNNER="/bin/true" \
    timeout 60 ./scripts/mutation-tests.sh rule-stops-executing > "$SCRATCH/concurrent.log" 2>&1
CONC_CODE=$?
kill -9 "$LIVE_PID" 2>/dev/null; wait "$LIVE_PID" 2>/dev/null
if [ "$CONC_CODE" -eq 2 ] && grep -q "refusing" "$SCRATCH/concurrent.log"; then
    ok "the second run refused with exit 2: $(grep -m1 'holds' "$SCRATCH/concurrent.log" | sed 's/^mutation harness: //')"
else
    bad "the second run did not refuse (exit $CONC_CODE): $(tail -1 "$SCRATCH/concurrent.log")"
fi

# --- the integrity instrument can actually detect a change ------------------

head2 "integrity-check-sensitivity" "The digest that guards the canonical tree must move when the canonical tree moves. A gate that cannot go red is not a gate."
FAKE="$SCRATCH/fake-repo"
mkdir -p "$FAKE/Sources/Thing" "$FAKE/Tests/ThingTests"
echo 'let a = 1' > "$FAKE/Sources/Thing/Thing.swift"
echo 'let b = 2' > "$FAKE/Tests/ThingTests/ThingTests.swift"
echo '// manifest' > "$FAKE/Package.swift"
FAKE_BEFORE="$(canonical_of "$FAKE")"
echo 'let a = 2' > "$FAKE/Sources/Thing/Thing.swift"
FAKE_AFTER="$(canonical_of "$FAKE")"
[ "$FAKE_BEFORE" != "$FAKE_AFTER" ] \
    && ok "a one-character edit moved the digest: $FAKE_BEFORE -> $FAKE_AFTER" \
    || bad "the digest did not move, so it would not have caught Round 12's contamination either"
echo 'let a = 1' > "$FAKE/Sources/Thing/Thing.swift"
[ "$(canonical_of "$FAKE")" = "$FAKE_BEFORE" ] \
    && ok "restoring the file restored the digest, so it is a function of content and nothing else" \
    || bad "the digest is not reproducible for identical content"

# --- the runner compiles the copy, whatever the runner is -------------------

head2 "runner-working-directory" "CI replaces the container with RUNNER=env, and env does not change directory. A mutation planted in the copy while the test compiles the repository establishes nothing."
WD_ROOT="$SCRATCH/workdir"
cat > "$SCRATCH/pwd-runner.sh" <<'STUB'
#!/usr/bin/env bash
# Stands in for `env`: reports where the harness invoked it from.
printf 'Test run with 1 test\n'
printf 'runner-cwd: %s\n' "$PWD"
printf 'does this cwd hold the planted bypass? %s\n' \
    "$(grep -c 'guard false else { continue }' Sources/ApexSentinel/RuleEngine.swift 2>/dev/null || echo 0)"
exit 1
STUB
chmod +x "$SCRATCH/pwd-runner.sh"
APEX_MUTATION_ROOT="$WD_ROOT" RUNNER="$SCRATCH/pwd-runner.sh" \
    timeout 300 ./scripts/mutation-tests.sh rule-stops-executing > "$SCRATCH/workdir.log" 2>&1
# The runner's own output is captured per control by the harness, not echoed
# to its stdout.
WD_LOG="$WD_ROOT/logs/rule-stops-executing.log"
if grep -q "runner-cwd: $WD_ROOT/tree" "$WD_LOG" 2>/dev/null; then
    ok "the runner was invoked from the copy: $(grep -m1 'runner-cwd:' "$WD_LOG")"
else
    bad "the runner was invoked from $(grep -m1 'runner-cwd:' "$WD_LOG" 2>/dev/null || echo 'nowhere it reported')"
fi
if grep -q "does this cwd hold the planted bypass? 1" "$WD_LOG" 2>/dev/null; then
    ok "the sources the runner would compile are the mutated ones"
else
    bad "the runner's working directory does not hold the bypass, so the control would have been vacuous"
fi

# --- the container never sees the repository --------------------------------

head2 "container-mount" "A mutation run must mount the copy, never the repository. This is what makes an interrupted build harmless."
if grep -q 'REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE\[0\]}")/.." && pwd)"' scripts/swift-docker.sh \
   && grep -q 'volume "${REPO_ROOT}:/workspace"' scripts/swift-docker.sh; then
    ok "swift-docker.sh mounts the directory it is run from, so the copy's own runner mounts the copy"
else
    bad "swift-docker.sh no longer derives its mount from its own location; the isolation argument does not hold"
fi
if grep -q 'RUNNER="${RUNNER:-$TREE/scripts/swift-docker.sh}"' scripts/mutation-tests.sh; then
    ok "the harness invokes the copy's runner, not the repository's"
else
    bad "the harness does not invoke the copy's runner"
fi

if [ "$WITH_DOCKER" -eq 1 ]; then
    head2 "real-docker-interrupted-build" "A real container build is killed mid-compile. Nothing the compiler wrote may land in the repository."
    DOCK_ROOT="$SCRATCH/docker"
    # Killing a `docker run` client does not stop its container, so the
    # container this control abandons has to be collected by id. Recorded
    # before, stopped after, so an unrelated build on this host is untouched.
    docker ps -q --filter ancestor="${APEX_SWIFT_IMAGE:-swift:6.1}" \
        | LC_ALL=C sort > "$SCRATCH/containers-before.txt" 2>/dev/null || true
    APEX_MUTATION_ROOT="$DOCK_ROOT" ./scripts/mutation-tests.sh rule-stops-executing \
        > "$SCRATCH/docker.log" 2>&1 &
    DOCK_PID=$!
    wait_for_planted "$DOCK_ROOT" rule-stops-executing
    assert_planted_in_copy "$DOCK_ROOT"
    sleep 45   # long enough to be inside the container's compile
    kill -9 "$DOCK_PID" 2>/dev/null; wait "$DOCK_PID" 2>/dev/null
    docker ps -q --filter ancestor="${APEX_SWIFT_IMAGE:-swift:6.1}" \
        | LC_ALL=C sort > "$SCRATCH/containers-after.txt" 2>/dev/null || true
    ORPHANS="$(comm -13 "$SCRATCH/containers-before.txt" "$SCRATCH/containers-after.txt" | tr '\n' ' ')"
    if [ -n "${ORPHANS// /}" ]; then
        printf '  collecting the abandoned container(s): %s\n' "$ORPHANS"
        # shellcheck disable=SC2086
        docker kill $ORPHANS > /dev/null 2>&1 || true
    fi
    sleep 2
    sources="$(canonical_of "$ROOT")"; binary="$(binary_of "$ROOT")"
    [ "$sources" = "$REPO_SOURCES_BEFORE" ] \
        && ok "canonical sources byte-identical after a killed container build" \
        || bad "canonical sources changed: $sources"
    [ "$binary" = "$REPO_BINARY_BEFORE" ] \
        && ok "canonical .build/debug/apex byte-identical after a killed container build" \
        || bad "canonical binary changed"
    if [ -d "$DOCK_ROOT/tree/.build" ]; then
        ok "the mutant's artifacts are in the copy's own .build, not the repository's"
    else
        printf '  note: the copy has no .build yet; the kill landed before any artifact was written\n'
    fi
else
    printf '\nnote: --with-docker not given, so the real interrupted-build control did not run.\n'
fi

printf '\n=== accounting ===\n'
printf 'assertions passed %d · failed %d\n' "$PASSED" "$FAILED"
if [ "$FAILED" -gt 0 ]; then
    printf 'ISOLATION IS NOT ESTABLISHED. Do not run a mutation sweep.\n'
    exit 1
fi
printf 'isolation established.\n'
