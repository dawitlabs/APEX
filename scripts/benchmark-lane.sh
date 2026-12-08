#!/usr/bin/env bash
# The benchmark lane: refuse to measure on a busy host, then measure cold and
# warm with the same suite.
#
# Round 12's figures were taken at loadAverage1m 11.6-17.5 on four logical
# CPUs and are recorded as observations rather than bounds. Round 13 declined
# to add a second contended set, because a number taken under unknown
# contention is worse than no number: a reader cannot tell which part of it is
# APEX. So the conditions are a gate here, not a note in the report.
#
#   ./scripts/benchmark-lane.sh --conditions   # read the host, measure nothing
#   ./scripts/benchmark-lane.sh                # gate, then cold and warm
#
# What "cold" means here, exactly: zero warmup iterations, so the first
# measured iteration pays for whatever the process start costs. It does NOT
# mean cold page caches. Dropping caches needs root on this host and is not
# done, so both lanes run against caches as found, and a cold figure is a
# no-warmup figure. Say it that way round.
#
# Thresholds are deliberately strict and overridable, and every reading is
# recorded whether it passes or not.
set -uo pipefail

cd "$(dirname "$0")/.."
RUNNER="${RUNNER:-./scripts/swift-docker.sh}"
BINARY="${APEX_BENCH_BINARY:-.build/release/apex}"
OUT="${APEX_BENCH_OUT:-.build/benchmark-lane}"

MAX_LOAD="${APEX_BENCH_MAX_LOAD:-1.0}"
MIN_AVAILABLE_MIB="${APEX_BENCH_MIN_AVAILABLE_MIB:-4096}"
MAX_DISK_BUSY_PERCENT="${APEX_BENCH_MAX_DISK_BUSY:-25}"
FORCE="${APEX_BENCH_FORCE:-0}"

mkdir -p "$OUT"
CONDITIONS="$OUT/conditions.txt"

# Disk busy, measured rather than assumed: io_ticks is milliseconds the queue
# was non-empty, so the delta over a known interval is a percentage.
disk_busy_percent() {
    local sample=3 device first second
    device="$(awk '$0 ~ / (nvme[0-9]+n[0-9]+|sd[a-z]|vd[a-z]|mmcblk[0-9]+) / { print $3; exit }' /proc/diskstats)"
    [ -z "$device" ] && { printf 'unknown\n'; return; }
    first="$(awk -v d="$device" '$3 == d { print $13 }' /proc/diskstats)"
    sleep "$sample"
    second="$(awk -v d="$device" '$3 == d { print $13 }' /proc/diskstats)"
    printf '%s %s\n' "$device" "$(( (second - first) / (sample * 10) ))"
}

read -r DISK_DEVICE DISK_BUSY <<< "$(disk_busy_percent)"
LOAD1="$(cut -d' ' -f1 /proc/loadavg)"
CPUS="$(nproc)"
AVAILABLE_MIB="$(awk '/MemAvailable/ { print int($2 / 1024) }' /proc/meminfo)"
CONTAINERS="$(docker ps -q 2>/dev/null | wc -l | tr -d ' ')"
TOP="$(ps -eo pcpu,comm --sort=-pcpu --no-headers | head -3 | tr '\n' ';')"

{
    printf 'host conditions at %s\n' "$(date -Iseconds)"
    printf '  revision          %s\n' "$(git rev-parse HEAD 2>/dev/null || echo no-git)"
    printf '  loadAverage1m     %s  (ceiling %s, %s logical cpus)\n' "$LOAD1" "$MAX_LOAD" "$CPUS"
    printf '  memory available  %s MiB  (floor %s MiB)\n' "$AVAILABLE_MIB" "$MIN_AVAILABLE_MIB"
    printf '  disk busy         %s%% on %s  (ceiling %s%%)\n' "$DISK_BUSY" "$DISK_DEVICE" "$MAX_DISK_BUSY_PERCENT"
    printf '  containers up     %s  (recorded, not gated: they are other projects)\n' "$CONTAINERS"
    printf '  busiest processes %s\n' "$TOP"
} | tee "$CONDITIONS"

REFUSALS=()
awk -v a="$LOAD1" -v b="$MAX_LOAD" 'BEGIN { exit !(a > b) }' \
    && REFUSALS+=("loadAverage1m $LOAD1 is above the $MAX_LOAD ceiling")
[ "$AVAILABLE_MIB" -lt "$MIN_AVAILABLE_MIB" ] \
    && REFUSALS+=("only $AVAILABLE_MIB MiB available, below the $MIN_AVAILABLE_MIB MiB floor")
[ "$DISK_BUSY" = "unknown" ] \
    && REFUSALS+=("disk busy could not be read, so quiet disk is not established")
[ "$DISK_BUSY" != "unknown" ] && [ "$DISK_BUSY" -gt "$MAX_DISK_BUSY_PERCENT" ] \
    && REFUSALS+=("disk $DISK_BUSY% busy, above the $MAX_DISK_BUSY_PERCENT% ceiling")

if [ ${#REFUSALS[@]} -gt 0 ]; then
    printf '\nNOT QUIET ENOUGH TO MEASURE:\n'
    printf '  - %s\n' "${REFUSALS[@]}"
    printf 'Readings recorded at %s. No figure was produced, which is the point.\n' "$CONDITIONS"
    if [ "$FORCE" != "1" ]; then
        printf 'Set APEX_BENCH_FORCE=1 to measure anyway; the output is contended and must say so.\n'
        exit 2
    fi
    printf 'APEX_BENCH_FORCE=1: measuring under contention. These figures are observations, not bounds.\n'
else
    printf '\nquiet enough: every reading is inside its threshold.\n'
fi

[ "${1:-}" = "--conditions" ] && exit 0

# One release binary for both lanes, so the only difference between them is the
# warmup count.
$RUNNER swift build -c release || { printf 'release build failed; nothing measured.\n'; exit 1; }

# lane <name> [warmup] — no warmup argument means the suite's own counts, which
# is what "warm" is: the figures every earlier round recorded.
lane() {
    local name="$1" warmup="${2:-}"
    local override=()
    [ -n "$warmup" ] && override=(--warmup "$warmup")
    printf '\n=== %s lane (warmup %s) ===\n' "$name" "${warmup:-as the suite declares}"
    local started
    started="$(date -Iseconds)"
    $RUNNER "$BINARY" benchmark run . \
        --allow-benchmark-execution "${override[@]}" \
        --format json --output "$OUT/$name.json" > "$OUT/$name.log" 2>&1
    local code=$?
    printf '%s lane exit %s, started %s, finished %s\n' "$name" "$code" "$started" "$(date -Iseconds)"
    tail -3 "$OUT/$name.log"
    return $code
}

lane cold 0; COLD=$?
lane warm;   WARM=$?

{
    printf '\nhost conditions after the lanes, at %s\n' "$(date -Iseconds)"
    printf '  loadAverage1m     %s\n' "$(cut -d' ' -f1 /proc/loadavg)"
    printf '  memory available  %s MiB\n' "$(awk '/MemAvailable/ { print int($2 / 1024) }' /proc/meminfo)"
} | tee -a "$CONDITIONS"

printf '\ncold exit %s · warm exit %s · results in %s\n' "$COLD" "$WARM" "$OUT"
[ "$COLD" -eq 0 ] && [ "$WARM" -eq 0 ]
