#!/usr/bin/env bash
#
# Regenerates .apex/config.json's architecture policy from Package.swift.
#
# The layer graph is not a description: arch.forbidden-import and
# arch.layer-cycle fail this repository's own audit on a crossing, and with
# eleven layers there are 110 ordered pairs to classify. Hand-maintaining them
# is how a forbidden edge quietly goes missing, so they are derived from
# `swift package dump-package` — the manifest the compiler itself reads.
#
#   scripts/generate-architecture-policy.sh           rewrite the policy
#   scripts/generate-architecture-policy.sh --check    fail if it is stale
#
# The only input is the manifest, so running this twice on the same manifest
# produces the same bytes and --check can be a CI gate.

set -euo pipefail

cd "$(dirname "$0")/.."

MODE="${1:-write}"
if [[ "$MODE" != "write" && "$MODE" != "--check" ]]; then
    echo "usage: $0 [--check]" >&2
    exit 2
fi

# The manifest travels in the environment because the script below arrives on
# stdin, and only one of the two can.
export APEX_MANIFEST_JSON="$(./scripts/swift-docker.sh swift package dump-package)"

python3 -I - "$MODE" <<'PY'
import json
import os
import sys

MODE = sys.argv[1]
CONFIG = ".apex/config.json"

manifest = json.loads(os.environ["APEX_MANIFEST_JSON"])

# One layer per library target plus the executable. The test target depends on
# everything by design and is not a layer.
EXCLUDED = {"ApexTests"}

def layer_name(module):
    return module.removeprefix("Apex").lower()

targets = [t for t in manifest["targets"] if t["name"] not in EXCLUDED]
order = [t["name"] for t in targets]
direct = {}
for target in targets:
    deps = []
    for dependency in target["dependencies"]:
        if "byName" in dependency:
            deps.append(dependency["byName"][0])
    direct[target["name"]] = [d for d in deps if d in order]

layers = [
    {
        "modules": [module],
        "name": layer_name(module),
        "paths": [f"Sources/{module}"],
    }
    for module in order
]

# Every ordered pair of distinct layers that the manifest does not declare as a
# direct dependency. A transitive path is forbidden too: ApexCLI reaching
# ApexCore through ApexReporting is a declared dependency of ApexReporting, not
# a licence for ApexCore to import ApexCLI, and a layer that needs a module it
# does not declare must declare it.
forbidden = []
for source in order:
    for target in order:
        if source == target or target in direct[source]:
            continue
        forbidden.append({
            "from": layer_name(source),
            "reason": f"Package.swift does not list {target} as a dependency of {source}",
            "to": layer_name(target),
        })

with open(CONFIG) as handle:
    config = json.load(handle)

architecture = config["sentinel"]["architecture"]
architecture["layers"] = layers
architecture["forbidden"] = forbidden

rendered = json.dumps(config, indent=2, sort_keys=True) + "\n"

if MODE == "--check":
    with open(CONFIG) as handle:
        current = handle.read()
    if current == rendered:
        print(f"architecture policy is current: {len(layers)} layers, {len(forbidden)} forbidden edges")
        sys.exit(0)
    print(
        f"{CONFIG} does not match Package.swift. Run scripts/generate-architecture-policy.sh.",
        file=sys.stderr,
    )
    sys.exit(1)

with open(CONFIG, "w") as handle:
    handle.write(rendered)
print(f"wrote {CONFIG}: {len(layers)} layers, {len(forbidden)} forbidden edges")
PY
