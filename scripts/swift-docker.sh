#!/usr/bin/env bash
# Runs a Swift command inside the pinned toolchain container.
#
# The host (Arch Linux) has no native Swift toolchain, so every build, test and
# verification run happens here. The container has no network, no mounted
# credentials, no SSH agent and no Docker socket: it sees the repository only.
set -euo pipefail

IMAGE="${APEX_SWIFT_IMAGE:-swift:6.1}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

NETWORK_FLAG="--network=none"
if [[ "${APEX_ALLOW_NETWORK:-0}" == "1" ]]; then
    NETWORK_FLAG=""
fi

exec docker run --rm \
    --user "$(id -u):$(id -g)" \
    --env HOME=/tmp \
    --memory="${APEX_CONTAINER_MEMORY:-6g}" \
    --cpus="${APEX_CONTAINER_CPUS:-3}" \
    ${NETWORK_FLAG} \
    --volume "${REPO_ROOT}:/workspace" \
    --workdir /workspace \
    "${IMAGE}" \
    nice -n 19 "$@"
