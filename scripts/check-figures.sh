#!/usr/bin/env bash
# The structural figures the documentation states, derived from the thing they
# describe.
#
# Round 12 found a figure in Documentation/engineering/reference-application.md
# that had been wrong since before that round started: "4 findings, 1 critical
# and 3 high", where the fixture actually produced 7. Nothing caught it,
# because that row had no assertion behind it while the rows either side did.
# The lesson generalises: a figure no gate reads will drift.
#
# What this covers and what it does not:
#
#   - It derives each figure from the live source, binary or manifest and
#     compares it with the value recorded here. When they differ it fails, and
#     whoever changed the code reconciles the prose that quotes it.
#   - It does NOT parse prose. Numbers in documentation are often rhetorical
#     ("fifteen rules with stated limitations beat fifty heuristics" is an
#     argument, not a count), and a gate that grepped digits out of Markdown
#     would cry wolf until somebody turned it off. The README's example blocks
#     are pinned separately and properly, by generate-examples.sh.
#   - So a figure that appears only in prose, and in no gate and no test, is
#     still unguarded. That residual is named in the Round 13 report rather
#     than papered over.
#
# Usage: ./scripts/check-figures.sh [--list]
set -uo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
RUNNER="${RUNNER:-./scripts/swift-docker.sh}"
BINARY="${APEX_BINARY:-.build/debug/apex}"

FAILED=0
CHECKED=0

# expect <what> <recorded> <derived> <where the documentation states it>
expect() {
    local what="$1" recorded="$2" derived="$3" where="$4"
    CHECKED=$((CHECKED + 1))
    if [ -z "$derived" ]; then
        printf 'UNDERIVED  %-24s recorded %-5s could not be derived — the gate established nothing\n' "$what" "$recorded"
        FAILED=$((FAILED + 1))
        return
    fi
    if [ "$recorded" = "$derived" ]; then
        printf 'ok         %-24s %s\n' "$what" "$derived"
    else
        printf 'MOVED      %-24s recorded %s, derived %s\n' "$what" "$recorded" "$derived"
        printf '           reconcile: %s\n' "$where"
        FAILED=$((FAILED + 1))
    fi
}

derive_targets() {
    grep -cE '^\s*\.(target|executableTarget)\(' Package.swift
}

derive_skills() {
    find Skills -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' '
}

derive_skill_manifests() {
    find Skills -mindepth 2 -maxdepth 2 -name SKILL.md | wc -l | tr -d ' '
}

derive_controls() {
    ./scripts/mutation-tests.sh --list | wc -l | tr -d ' '
}

derive_categories() {
    ./scripts/mutation-tests.sh --categories 2>/dev/null | wc -l | tr -d ' '
}

# The registry's own reconciliation: every control sits under exactly one
# section header, so the category counts must sum to the control count. A
# control added below the last header, or above the first, breaks this.
derive_categorised() {
    ./scripts/mutation-tests.sh --categories 2>/dev/null \
        | awk '{ sum += $1 } END { print sum + 0 }'
}

derive_layers() {
    python3 -I -c "
import json
d = json.load(open('.apex/config.json'))
print(len(d['sentinel']['architecture']['layers']))
" 2>/dev/null
}

derive_forbidden_edges() {
    python3 -I -c "
import json
d = json.load(open('.apex/config.json'))
print(len(d['sentinel']['architecture']['forbidden']))
" 2>/dev/null
}

derive_rules() {
    $RUNNER "$BINARY" rules list 2>/dev/null \
        | grep -oE '[0-9]+ Sentinel rules' | grep -oE '[0-9]+' | head -1
}

derive_mcp_tools() {
    $RUNNER "$BINARY" mcp tools 2>/dev/null \
        | grep -oE 'MCP tools \([0-9]+\)' | grep -oE '[0-9]+' | head -1
}

if [ "${1:-}" = "--list" ]; then
    printf 'targets skills skill-manifests mutation-controls mutation-categories categorised-controls architecture-layers forbidden-edges sentinel-rules mcp-tools\n'
    exit 0
fi

printf 'figures derived from the candidate at %s\n\n' "$(git rev-parse --short HEAD 2>/dev/null || echo 'no-git')"

# Recorded here, and quoted in the documentation named beside each one. Change
# a figure only together with the prose that states it.
expect "targets"             15  "$(derive_targets)"          "CLAUDE.md 'The targets'; AGENTS.md"
expect "skills"              11  "$(derive_skills)"           "CLAUDE.md 'Skills'; README.md"
expect "skill manifests"     11  "$(derive_skill_manifests)"  "every skill directory needs its SKILL.md"
expect "mutation controls"   84  "$(derive_controls)"         "CLAUDE.md 'Before you say it works'"
expect "mutation categories" 15  "$(derive_categories)"       "CLAUDE.md 'Before you say it works'"
expect "categorised controls" "$(derive_controls)" "$(derive_categorised)" "scripts/mutation-tests.sh --categories: a control under no section header"
expect "architecture layers" 15  "$(derive_layers)"           "CLAUDE.md 'The targets'"
expect "forbidden edges"     143 "$(derive_forbidden_edges)"  "CLAUDE.md 'The targets'"
expect "sentinel rules"      30  "$(derive_rules)"            "README.md 'Policy rules'"
expect "MCP tools"           11  "$(derive_mcp_tools)"        "README.md 'Working with a coding agent'"

printf '\n%d figures checked, %d moved\n' "$CHECKED" "$FAILED"
if [ "$FAILED" -gt 0 ]; then
    printf 'A figure moved. Update the documentation that quotes it, then update this gate.\n'
    exit 1
fi
printf 'every recorded figure still matches what the candidate produces.\n'
