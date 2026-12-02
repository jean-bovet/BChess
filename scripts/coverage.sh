#!/bin/bash
# The /testflight coverage gate: enforce scripts/coverage-thresholds.json on the logic files of the app target.
# No test runs here. The full run's own test command has code coverage on and writes its result bundle to
# .build/coverage/tests.xcresult (see /testflight §5); this script reads it, or the bundle given as argument.
#   scripts/coverage.sh [--measure] [RUN.xcresult]     --measure prints today's numbers per folder, without checking
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SOURCES=(Shared/Engine Shared/Bridge Shared/Model BChess/UCI)
MEASURE=0
if [[ "${1:-}" == "--measure" ]]; then MEASURE=1; shift; fi
BUNDLE="${1:-$REPO/.build/coverage/tests.xcresult}"
command -v coverage-gate >/dev/null || { echo "error: coverage-gate is not on PATH" >&2; exit 2; }
[[ -d "$BUNDLE" ]] || { echo "error: no test result at $BUNDLE: run the full test run of /testflight §5 first" >&2; exit 2; }

# A result older than a source file it should cover says nothing about the tree that goes out.
ARGS=()
for folder in "${SOURCES[@]}"; do
    ARGS+=(--sources "$folder")
    NEWER="$(find "$REPO/$folder" -type f \( -name '*.swift' -o -name '*.cpp' -o -name '*.hpp' -o -name '*.h' -o -name '*.c' -o -name '*.mm' \) -newer "$BUNDLE" -print -quit)"
    [[ -z "$NEWER" ]] || { echo "error: $NEWER changed after the test run in $BUNDLE: run the tests again" >&2; exit 2; }
done

if [[ $MEASURE == 1 ]]; then
    coverage-gate measure --export "$BUNDLE" --root "$REPO" "${ARGS[@]}" --extension .swift --extension .cpp --extension .mm
    exit 0
fi
coverage-gate check --export "$BUNDLE" --config "$REPO/scripts/coverage-thresholds.json" --root "$REPO"
