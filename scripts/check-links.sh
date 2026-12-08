#!/usr/bin/env bash
# Every relative Markdown link in the repository resolves to a file that exists.
#
# Why this exists
# ---------------
# ADR 0022 cited the zero-dependency rule as "ADR 0001" and linked
# 0001-no-dependencies.md. The file does not exist and the number was wrong
# too — it is ADR 0002 — so a reader following the link got nothing and a
# reader trusting the number got the wrong decision. Nothing checked it, and
# in a repository whose documentation is the product that is a defect class
# rather than a typo.
#
# What it does NOT do: fetch an http(s) URL. A link checker that hits the
# network fails when the network does, and a gate that fails for reasons
# unrelated to the change is a gate people learn to ignore.
#
# Usage: ./scripts/check-links.sh
set -uo pipefail

cd "$(dirname "$0")/.."

broken=0
checked=0

while IFS= read -r file; do
    directory="$(dirname "$file")"
    while IFS= read -r link; do
        [ -z "$link" ] && continue
        checked=$((checked + 1))
        case "$link" in
            /*) target=".$link" ;;
            *)  target="$directory/$link" ;;
        esac
        if [ ! -e "$target" ]; then
            printf 'BROKEN  %s -> %s\n' "$file" "$link"
            broken=$((broken + 1))
        fi
    done < <(
        grep -oE '\]\([^)]+\)' "$file" \
            | sed 's/^](//; s/)$//' \
            | grep -vE '^(https?:|mailto:|#)' \
            | sed 's/#.*//'
    )
done < <(find . -name '*.md' -not -path './.build/*' -not -path './.git/*')

printf '\n%d relative links checked in %d files\n' \
    "$checked" "$(find . -name '*.md' -not -path './.build/*' -not -path './.git/*' | wc -l)"

if [ "$broken" -gt 0 ]; then
    printf '%d broken.\n' "$broken"
    exit 1
fi
printf 'none broken.\n'
