#!/usr/bin/env bash
# Runs a Swift command inside the pinned toolchain container.
#
# The host (Arch Linux) has no native Swift toolchain, so every build, test and
# verification run happens here. The container has no network, no mounted
# credentials, no SSH agent and no Docker socket: it sees the repository only.
#
# With APEX_JVM_TOOLCHAIN=1 it also sees a JDK and a Kotlin compiler, mounted
# read-only from the host, which is what lets `kotlin.compile` and the four
# `.enabled(if: kotlinToolchainAvailable)` tests execute rather than skip. Both
# paths are the host's own installs; nothing is downloaded and nothing is
# installed into the image. See ADR 0010.
set -euo pipefail

IMAGE="${APEX_SWIFT_IMAGE:-swift:6.1}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

NETWORK_FLAG="--network=none"
if [[ "${APEX_ALLOW_NETWORK:-0}" == "1" ]]; then
    NETWORK_FLAG=""
fi

# The APEX_REQUIRE_* gates turn a skipped integration suite into a failure, so
# a lane that was meant to provision a toolchain cannot go green having
# verified nothing. They live in the test process, which is in the container,
# so they have to cross the boundary: before Round 12 they did not, and setting
# one on the host silenced the gate it was meant to arm.
REQUIRE_ARGS=()
while IFS= read -r name; do
    [[ -n "$name" ]] && REQUIRE_ARGS+=(--env "${name}=${!name}")
done < <(compgen -v | grep '^APEX_REQUIRE_' || true)

TOOLCHAIN_ARGS=()
if [[ "${APEX_JVM_TOOLCHAIN:-0}" == "1" ]]; then
    JDK_HOST="${APEX_JDK_PATH:-$HOME/.local/share/jdk/jdk-21.0.13.1+2}"
    KOTLINC_HOST="${APEX_KOTLINC_PATH:-$HOME/Documents/ph/toolchain/kotlinc}"
    for required in "$JDK_HOST/bin/java" "$KOTLINC_HOST/bin/kotlinc"; do
        if [[ ! -x "$required" ]]; then
            echo "APEX_JVM_TOOLCHAIN=1 but $required is not executable." >&2
            echo "Set APEX_JDK_PATH and APEX_KOTLINC_PATH to the host's own installs." >&2
            exit 2
        fi
    done
    TOOLCHAIN_ARGS=(
        --volume "${JDK_HOST}:/opt/jdk:ro"
        --volume "${KOTLINC_HOST}:/opt/kotlinc:ro"
        --env JAVA_HOME=/opt/jdk
        --env "PATH=/opt/kotlinc/bin:/opt/jdk/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    )
fi

exec docker run --rm \
    --user "$(id -u):$(id -g)" \
    --env HOME=/tmp \
    --memory="${APEX_CONTAINER_MEMORY:-6g}" \
    --cpus="${APEX_CONTAINER_CPUS:-3}" \
    ${NETWORK_FLAG} \
    "${REQUIRE_ARGS[@]+"${REQUIRE_ARGS[@]}"}" \
    "${TOOLCHAIN_ARGS[@]+"${TOOLCHAIN_ARGS[@]}"}" \
    --volume "${REPO_ROOT}:/workspace" \
    --workdir /workspace \
    "${IMAGE}" \
    nice -n 19 "$@"
