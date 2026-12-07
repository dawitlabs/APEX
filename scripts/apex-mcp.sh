#!/usr/bin/env bash
# Runs `apex mcp serve` inside the pinned toolchain container, with standard
# input attached.
#
# This exists because the development host has no Swift runtime, so the binary
# built in the container cannot run outside it. A coding agent on this host
# therefore cannot launch `.build/debug/apex` directly; it launches this.
#
#   apex agent install --claude --command "$PWD/scripts/apex-mcp.sh"
#
# Two differences from scripts/swift-docker.sh, and both matter for a stdio
# protocol:
#
#   -i          keeps standard input open, which a stdio MCP server needs.
#   no `nice`   the server is latency-sensitive and does almost no work.
#
# Everything the container can see is still only the repository: no network, no
# credentials, no Docker socket. Protocol messages go to standard output;
# everything else, including the container runtime's own chatter, goes to
# standard error.
set -euo pipefail

IMAGE="${APEX_SWIFT_IMAGE:-swift:6.1}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BINARY="${APEX_BINARY:-.build/debug/apex}"

exec docker run --rm -i \
    --user "$(id -u):$(id -g)" \
    --env HOME=/tmp \
    --memory="${APEX_CONTAINER_MEMORY:-2g}" \
    --cpus="${APEX_CONTAINER_CPUS:-2}" \
    --network=none \
    --volume "${REPO_ROOT}:/workspace" \
    --workdir /workspace \
    "${IMAGE}" \
    "/workspace/${BINARY}" mcp serve /workspace
