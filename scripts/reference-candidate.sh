#!/usr/bin/env bash
# Materialises the reference application's corrected candidate.
#
#   scripts/reference-candidate.sh <destination>
#
# Fixtures/ReferenceApplication is the defective state, with eight documented
# defects. Fixtures/ReferenceApplicationCorrection/overlay holds only the files
# the correction changes — eleven of them — so a reader can see the whole fix as
# a diff and no unchanged file exists twice in the repository.
#
# The destination is copied, then overlaid, then listed. It is a new directory
# every time: this script never writes into either fixture, and refuses a
# destination that already holds anything.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE="${REPO_ROOT}/Fixtures/ReferenceApplication"
OVERLAY="${REPO_ROOT}/Fixtures/ReferenceApplicationCorrection/overlay"

DESTINATION="${1:-}"
if [[ -z "$DESTINATION" ]]; then
    echo "usage: $0 <destination>" >&2
    exit 2
fi
if [[ -e "$DESTINATION" && -n "$(ls -A "$DESTINATION" 2>/dev/null)" ]]; then
    echo "refusing to overlay into a non-empty destination: $DESTINATION" >&2
    exit 2
fi

mkdir -p "$DESTINATION"
DESTINATION="$(cd "$DESTINATION" && pwd)"

cp -R "${SOURCE}/." "${DESTINATION}/"
# The defective tree's own evidence is not the candidate's evidence.
rm -rf "${DESTINATION}/.apex/evidence" "${DESTINATION}/.apex/performance" "${DESTINATION}/.build"

ADDITIONS="${REPO_ROOT}/Fixtures/ReferenceApplicationCorrection/additions.txt"

REPLACED=0
ADDED=0
while IFS= read -r relative; do
    target="${DESTINATION}/${relative}"
    if [[ -f "$target" ]]; then
        REPLACED=$((REPLACED + 1))
    elif grep -qxF "$relative" <(grep -v '^#' "$ADDITIONS"); then
        ADDED=$((ADDED + 1))
    else
        echo "overlay file is neither in the fixture nor listed in additions.txt: ${relative}" >&2
        exit 1
    fi
    mkdir -p "$(dirname "$target")"
    cp "${OVERLAY}/${relative}" "$target"
done < <(cd "$OVERLAY" && find . -type f | sed 's|^\./||' | sort)

# A release candidate is produced at the moment of the cut, not committed with
# a date on it. Three of this project's requirements declare
# maximumEvidenceAgeHours, measured from the candidate's own recordedAt, so a
# committed timestamp would make the gate pass this week and fail next week with
# nothing having changed.
CANDIDATE="${DESTINATION}/.apex/release-candidate.json"
STAMP="$(date -u -d '1 minute ago' +%Y-%m-%dT%H:%M:%SZ)"
sed -i -E "s/\"(generatedAt|startedAt|finishedAt|recordedAt)\": \"[^\"]*\"/\"\\1\": \"${STAMP}\"/" "${CANDIDATE}"
grep -q "${STAMP}" "${CANDIDATE}" || { echo "no timestamp was stamped in ${CANDIDATE}; its evidence would age" >&2; exit 1; }

echo "corrected candidate at ${DESTINATION}"
echo "replaced ${REPLACED} file(s) and added ${ADDED} from the overlay"
