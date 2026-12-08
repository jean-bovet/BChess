#!/bin/bash
# The /testflight coverage gate: enforce scripts/coverage-thresholds.json on the logic files of the app target.
# No test runs here. The full run's own test command has code coverage on and writes its result bundle to
# .build/coverage/tests.xcresult (see /testflight §5); this script reads it, or the bundle given as argument.
# Xcode's report (xccov) has no record for header files, so the .hpp files come from the run's own profile, read with
# llvm-cov: the bundle names the build folder of its run (buildProductPath), and the profile is in that folder.
#   scripts/coverage.sh [--measure] [RUN.xcresult]     --measure prints today's numbers per folder, without checking
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SOURCES=(Shared/Engine Shared/Bridge Shared/Model BChess/UCI)
MEASURE=0
if [[ "${1:-}" == "--measure" ]]; then MEASURE=1; shift; fi
BUNDLE="${1:-$REPO/.build/coverage/tests.xcresult}"
command -v coverage-gate >/dev/null || { echo "error: coverage-gate is not on PATH" >&2; exit 2; }
[[ -d "$BUNDLE" ]] || { echo "error: no test result at $BUNDLE: run the full test run of /testflight §5 first" >&2; exit 2; }

REPORT="$(mktemp)"; HEADERS_EXPORT="$(mktemp)"
trap 'rm -f "$REPORT" "$HEADERS_EXPORT"' EXIT
xcrun xccov view --report --json "$BUNDLE" > "$REPORT" || { echo "error: xccov could not read $BUNDLE" >&2; exit 2; }

# The binary the tests ran (BChessTests: the GoogleTest cases and the Swift tests), and its build folder.
BINARY="$(python3 -I -c 'import json,sys
for t in json.load(open(sys.argv[1])).get("targets", []):
    if t.get("name") == "BChessTests.xctest": print(t.get("buildProductPath", ""))' "$REPORT")"
[[ -n "$BINARY" ]] || { echo "error: $BUNDLE has no BChessTests.xctest target: run the full test run of /testflight §5 again" >&2; exit 2; }
[[ -f "$BINARY" && "$BINARY" == */Build/Products/* ]] || { echo "error: the build folder of this test run is gone ($BINARY): run the tests again" >&2; exit 2; }
BUILD="${BINARY%%/Build/Products/*}"
PROFILES=()
for p in "$BUILD"/Build/ProfileData/*/Coverage.profdata; do [[ -e "$p" ]] && PROFILES+=("$p"); done
[[ ${#PROFILES[@]} -ge 1 ]] || { echo "error: no Coverage.profdata under $BUILD/Build/ProfileData: run the tests again" >&2; exit 2; }
[[ ${#PROFILES[@]} -eq 1 ]] || { echo "error: ${#PROFILES[@]} Coverage.profdata under $BUILD/Build/ProfileData (${PROFILES[*]}): run the tests again" >&2; exit 2; }
PROFILE="${PROFILES[0]}"
# A profile written well after the bundle belongs to a later test run of the same build folder.
if (( $(stat -f %m "$PROFILE") > $(stat -f %m "$BUNDLE/Info.plist") + 60 )); then
    echo "error: $PROFILE is newer than $BUNDLE: the build folder was tested again after this result: run the tests again" >&2; exit 2
fi

# A result older than a source file it should cover says nothing about the tree that goes out; the same holds for
# the test binary, whose line mapping the profile needs.
ARGS=(); HEADERS=()
for folder in "${SOURCES[@]}"; do
    ARGS+=(--sources "$folder")
    for ref in "$BUNDLE" "$BINARY"; do
        NEWER="$(find "$REPO/$folder" -type f \( -name '*.swift' -o -name '*.cpp' -o -name '*.hpp' -o -name '*.h' -o -name '*.c' -o -name '*.mm' \) -newer "$ref" -print -quit)"
        [[ -z "$NEWER" ]] || { echo "error: $NEWER changed after the test run in $BUNDLE: run the tests again" >&2; exit 2; }
    done
    while IFS= read -r h; do HEADERS+=("$h"); done < <(find "$REPO/$folder" -type f -name '*.hpp' | sort)
done

# Only the headers: for a file in both exports coverage-gate keeps the record with more covered lines, so an
# unfiltered llvm-cov export would replace xccov's numbers for the .cpp and .mm files.
if [[ ${#HEADERS[@]} -gt 0 ]]; then
    xcrun llvm-cov export -summary-only -instr-profile "$PROFILE" "$BINARY" "${HEADERS[@]}" > "$HEADERS_EXPORT" \
        || { echo "error: llvm-cov could not read $PROFILE" >&2; exit 2; }
else
    echo '{"data":[]}' > "$HEADERS_EXPORT"
fi

if [[ $MEASURE == 1 ]]; then
    coverage-gate measure --export "$REPORT" --export "$HEADERS_EXPORT" --root "$REPO" "${ARGS[@]}" --extension .swift --extension .cpp --extension .mm --extension .hpp
    exit 0
fi
coverage-gate check --export "$REPORT" --export "$HEADERS_EXPORT" --config "$REPO/scripts/coverage-thresholds.json" --root "$REPO"
