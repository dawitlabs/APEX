#!/usr/bin/env bash
# Writes three synthetic design systems of increasing size, for measuring how
# resolution and audit scale, and times APEX over each.
#
# Synthetic on purpose: the token ids, values and contracts are generated, so
# the graphs are reproducible and nobody's product is involved. The shapes
# follow a real system's proportions — a primitive layer, a semantic layer that
# aliases it, and components that alias that — because a flat graph of literals
# measures parsing rather than resolution.
#
# Usage: ./scripts/generate-design-fixtures.sh
set -euo pipefail

cd "$(dirname "$0")/.."
# Inside the repository, because the container sees only /workspace. The
# directory is ignored by git and removed by hand when you are done.
OUT="$PWD/.apex/design-scale"
CONTAINER_OUT="/workspace/.apex/design-scale"
RUNNER="${RUNNER:-./scripts/swift-docker.sh}"
BINARY="${BINARY:-.build/release/apex}"

rm -rf "$OUT"
mkdir -p "$OUT"

# generate <name> <primitives> <semantic layers> <components> <flows>
generate() {
    SIZE_NAME="$1" PRIMITIVES="$2" LAYERS="$3" COMPONENTS="$4" FLOWS="$5" OUT="$OUT" python3 - <<'PY'
import json, os

name = os.environ["SIZE_NAME"]
primitives = int(os.environ["PRIMITIVES"])
layers = int(os.environ["LAYERS"])
components = int(os.environ["COMPONENTS"])
flows = int(os.environ["FLOWS"])
root = os.path.join(os.environ["OUT"], name)
os.makedirs(os.path.join(root, "tokens"), exist_ok=True)
os.makedirs(os.path.join(root, ".apex"), exist_ok=True)

# A primitive layer of literals: colours, dimensions, durations, curves.
colour = {"$type": "color"}
space = {"$type": "dimension"}
time = {"$type": "duration"}
curve = {"$type": "cubicBezier"}
for index in range(primitives):
    shade = 16 + (index * 7) % 224
    colour[f"c{index}"] = {"$value": f"#{shade:02X}{(shade * 3) % 256:02X}{(shade * 5) % 256:02X}"}
    space[f"s{index}"] = {"$value": {"value": 4 * (1 + index % 16), "unit": "pt"}}
    if index % 8 == 0:
        time[f"d{index}"] = {"$value": {"value": 120 + index % 200, "unit": "ms"}}
        curve[f"e{index}"] = {"$value": [0.2, 0.0, 0.0, 1.0]}
with open(os.path.join(root, "tokens", "primitives.json"), "w") as handle:
    json.dump({"color": colour, "space": space, "time": time, "curve": curve}, handle, indent=2)

# Semantic layers, each aliasing the one below it, so the chains are real.
for layer in range(layers):
    below = "color" if layer == 0 else f"layer{layer - 1}.color"
    belowSpace = "space" if layer == 0 else f"layer{layer - 1}.space"
    document = {
        f"layer{layer}": {
            "color": {"$type": "color", **{
                f"c{index}": {"$value": "{%s.c%d}" % (below, index)} for index in range(primitives)
            }},
            "space": {"$type": "dimension", **{
                f"s{index}": {"$value": "{%s.s%d}" % (belowSpace, index)} for index in range(primitives)
            }},
        }
    }
    with open(os.path.join(root, "tokens", f"layer{layer}.json"), "w") as handle:
        json.dump(document, handle, indent=2)

top = f"layer{layers - 1}" if layers else ""
def token(kind, index):
    if not top:
        return f"{kind}.{'c' if kind == 'color' else 's'}{index % primitives}"
    return f"{top}.{kind}.{'c' if kind == 'color' else 's'}{index % primitives}"

states = ["default", "pressed", "focused", "disabled", "loading"]
system = {
    "schemaVersion": 1,
    "id": f"synthetic.{name}",
    "name": f"Synthetic {name}",
    "version": "1.0.0",
    "tokenFiles": ["tokens/primitives.json"] + [f"tokens/layer{layer}.json" for layer in range(layers)],
    "platforms": ["apple"],
    "colorPairs": [
        {
            "id": f"pair{index}",
            "foregroundToken": token("color", index),
            "backgroundToken": token("color", index + primitives // 2),
            "purpose": "non_text",
            "standard": "wcag22_non_text",
        }
        for index in range(components)
    ],
    "layout": {
        "rhythms": [{"step": {"value": 4, "unit": "pt"}, "tokenPrefix": "space."}],
        "touchTargets": [
            {
                "id": f"target{index}",
                "widthToken": token("space", index),
                "heightToken": token("space", index),
                "standard": "project_declared",
            }
            for index in range(max(1, components // 4))
        ],
    },
    "components": [
        {
            "id": f"component{index}",
            "kind": "button",
            "requiredStates": states,
            "stateOwnership": "SyntheticStyle",
            "states": [
                {
                    "state": state,
                    "tokens": {
                        "background": token("color", index + position),
                        "label": token("color", index + position + 1),
                        "radius": token("space", index + position),
                    },
                }
                for position, state in enumerate(states)
            ],
        }
        for index in range(components)
    ],
    "flows": [
        {
            "id": f"flow{index}",
            "entryPoints": ["entry"],
            "requiredKinds": ["loading", "failure"],
            "destinations": [
                {"id": "entry", "kind": "screen", "transitions": ["busy", "broken"]},
                {"id": "busy", "kind": "loading", "transitions": ["entry"]},
                {"id": "broken", "kind": "failure", "transitions": ["entry"]},
            ],
        }
        for index in range(flows)
    ],
}
with open(os.path.join(root, ".apex", "design.json"), "w") as handle:
    json.dump(system, handle, indent=2)
PY
}

generate small 16 1 2 1
generate representative 120 2 24 4
generate large 900 3 160 24

printf '%-16s %8s %8s %8s %10s %10s %10s\n' size tokens files bytes resolve audit export

for name in small representative large; do
    root="$OUT/$name"
    container="$CONTAINER_OUT/$name"
    bytes="$(find "$root" -name '*.json' -exec cat {} + | wc -c)"
    files="$(find "$root/tokens" -name '*.json' | wc -l)"

    tokens="$($RUNNER "$BINARY" design tokens resolve "$container" --format json 2>/dev/null \
        | python3 -c 'import json,sys; text=sys.stdin.read(); print(len(json.loads(text[text.index("{"):])["tokens"]))')"

    # Three timings, each the whole command including process start, which is
    # what a caller actually waits for. The fastest of three runs, so a
    # background process on the host does not become the reported figure.
    time_of() {
        local best=99999 start end elapsed
        for _ in 1 2 3; do
            start="$(date +%s%N)"
            "$@" > /dev/null 2>&1 || true
            end="$(date +%s%N)"
            elapsed=$(( (end - start) / 1000000 ))
            [ "$elapsed" -lt "$best" ] && best="$elapsed"
        done
        printf '%s' "$best"
    }

    resolve="$(time_of $RUNNER "$BINARY" design tokens resolve "$container" --format json)"
    audit="$(time_of $RUNNER "$BINARY" design audit "$container" --format json)"
    export_ms="$(time_of $RUNNER "$BINARY" design export "$container" --target swift)"
    output="$($RUNNER "$BINARY" design export "$container" --target swift 2>/dev/null | wc -c)"

    printf '%-16s %8s %8s %8s %8sms %8sms %8sms  export %s bytes\n' \
        "$name" "$tokens" "$files" "$bytes" "$resolve" "$audit" "$export_ms" "$output"
done

printf '\nEvery figure is this machine, this build, including process start.\n'
printf 'Fixtures left in %s; delete when finished.\n' "$OUT"
