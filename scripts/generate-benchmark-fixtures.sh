#!/usr/bin/env bash
# Generates the synthetic repository the scaling benchmark measures discovery
# against. It is not committed: 4800 generated files would dominate the
# repository and tell a reader nothing the generator does not.
#
#   ./scripts/generate-benchmark-fixtures.sh
#
# The tree is written under .apex/benchmark-fixtures, which is ignored, and is
# deterministic: the same inputs produce the same files, so two runs of the
# scaling benchmark measure the same workload.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="${REPO}/.apex/benchmark-fixtures/SyntheticMixed"
COMPONENTS="${APEX_FIXTURE_COMPONENTS:-12}"
SOURCES_PER_COMPONENT="${APEX_FIXTURE_SOURCES:-400}"

rm -rf "${ROOT}"
mkdir -p "${ROOT}"

for index in $(seq 1 "${COMPONENTS}"); do
    if (( index % 2 == 1 )); then
        component="${ROOT}/swift/Package${index}"
        mkdir -p "${component}/Sources/Module${index}" "${component}/Tests/Module${index}Tests"
        cat > "${component}/Package.swift" <<SWIFTPM
// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "Package${index}",
    targets: [
        .target(name: "Module${index}"),
        .testTarget(name: "Module${index}Tests", dependencies: ["Module${index}"]),
    ]
)
SWIFTPM
        for file in $(seq 1 "${SOURCES_PER_COMPONENT}"); do
            cat > "${component}/Sources/Module${index}/Type${file}.swift" <<SOURCE
import Foundation

struct Type${file} {
    let identifier: Int
    let name: String

    func describe() -> String {
        "\(name)#\(identifier)"
    }
}
SOURCE
        done
        for file in $(seq 1 20); do
            cat > "${component}/Tests/Module${index}Tests/Type${file}Tests.swift" <<SOURCE
import Testing
@testable import Module${index}

@Test("Type${file} describes itself")
func type${file}Describes() {
    #expect(Type${file}(identifier: ${file}, name: "a").describe() == "a#${file}")
}
SOURCE
        done
    else
        component="${ROOT}/kotlin/module${index}"
        mkdir -p "${component}/src/main/kotlin/com/example/module${index}" "${component}/src/test/kotlin/com/example/module${index}"
        cat > "${component}/build.gradle.kts" <<GRADLE
plugins { kotlin("jvm") version "2.0.0" }

repositories { mavenCentral() }
GRADLE
        cat > "${component}/settings.gradle.kts" <<GRADLE
rootProject.name = "module${index}"
GRADLE
        for file in $(seq 1 "${SOURCES_PER_COMPONENT}"); do
            cat > "${component}/src/main/kotlin/com/example/module${index}/Type${file}.kt" <<SOURCE
package com.example.module${index}

data class Type${file}(val identifier: Int, val name: String) {
    fun describe(): String = "\$name#\$identifier"
}
SOURCE
        done
        for file in $(seq 1 20); do
            cat > "${component}/src/test/kotlin/com/example/module${index}/Type${file}Test.kt" <<SOURCE
package com.example.module${index}

import kotlin.test.Test
import kotlin.test.assertEquals

class Type${file}Test {
    @Test
    fun describes() = assertEquals("a#${file}", Type${file}(${file}, "a").describe())
}
SOURCE
        done
    fi
done

echo "wrote $(find "${ROOT}" -type f | wc -l) files under ${ROOT#"${REPO}/"}"

# Interaction traces for the experience benchmarks. Generated rather than
# committed for the same reason as the tree above: the large one is a quarter
# of a million events, and the generator says everything about it that the
# bytes would. `apex experience synthesize` is reproducible from its seed, so
# two runs measure the same workload.
APEX="${REPO}/.build/release/apex"
if [ -x "${APEX}" ]; then
    TRACES="${REPO}/.apex/benchmark-fixtures/traces"
    mkdir -p "${TRACES}"
    "${APEX}" experience synthesize --output "${TRACES}/small.json" \
        --scenarios 1 --events 40 --seed 1 > /dev/null
    "${APEX}" experience synthesize --output "${TRACES}/mixed.json" \
        --scenarios 40 --events 120 --seed 2 > /dev/null
    # Sized to land just under TraceLimits' 16 MiB default: the largest trace
    # APEX accepts without the owner raising the limit is the ceiling worth
    # measuring against.
    "${APEX}" experience synthesize --output "${TRACES}/large.json" \
        --scenarios 120 --events 400 --seed 3 > /dev/null
    printf 'wrote %s\n' "${TRACES}"
    ls -l "${TRACES}" | tail -n +2
else
    printf 'skipped the interaction traces: %s is not built.\n' "${APEX}" >&2
    printf 'Run swift build -c release first, then this script again.\n' >&2
fi
