#!/bin/bash
# Checks for scripts/coverage.sh with stub tools: a stub `xcrun` answers `xccov view --report --json` and
# `llvm-cov export`, a stub `coverage-gate` records its arguments. Nothing real is measured; the real numbers are
# checked by hand on a real test run (planning/OPS-2-coverage-headers.md §4).
#
#   scripts/test_coverage.sh [case ...]                 # all cases, or the named ones
#   COVERAGE_SCRIPT=/path/to/copy scripts/test_coverage.sh   # test a mutated copy
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${COVERAGE_SCRIPT:-$ROOT/scripts/coverage.sh}"
FAILED=0
ORIG_PATH="$PATH"

# A scratch repo tree with a few sources, a result bundle, and the run's build folder it names.
setup() {
    T="$(mktemp -d)"
    mkdir -p "$T/bin" "$T/repo/scripts" "$T/repo/Shared/Engine/Algorithm" "$T/repo/Shared/Bridge" "$T/repo/Shared/Model" \
        "$T/repo/BChess/UCI" "$T/repo/.build/coverage/tests.xcresult" "$T/dd/Build/ProfileData/AAA" \
        "$T/dd/Build/Products/Debug/BChessTests.xctest/Contents/MacOS"
    cp "$SCRIPT" "$T/repo/scripts/coverage.sh"
    echo '{}' > "$T/repo/scripts/coverage-thresholds.json"
    SRC=(Shared/Engine/A.cpp Shared/Engine/A.hpp Shared/Engine/Algorithm/B.hpp Shared/Engine/Algorithm/C.h
         Shared/Bridge/D.mm Shared/Model/E.swift BChess/UCI/F.swift)
    for f in "${SRC[@]}"; do : > "$T/repo/$f"; touch -t 202601010000 "$T/repo/$f"; done
    BIN="$T/dd/Build/Products/Debug/BChessTests.xctest/Contents/MacOS/BChessTests"
    PROFILE="$T/dd/Build/ProfileData/AAA/Coverage.profdata"
    : > "$BIN"; : > "$PROFILE"
    BUNDLE="$T/repo/.build/coverage/tests.xcresult"
    echo plist > "$BUNDLE/Info.plist"
    touch -t 202601010100 "$BIN"
    touch -t 202601020000 "$BUNDLE/Info.plist" "$BUNDLE" "$PROFILE"
    cat > "$T/report.json" <<EOF
{"targets":[{"name":"BChess.app","buildProductPath":"$T/dd/Build/Products/Debug/BChess.app/Contents/MacOS/BChess"},
{"name":"BChessTests.xctest","buildProductPath":"$BIN"}]}
EOF
    export STUB_LOG="$T/calls.log" STUB_REPORT="$T/report.json"
    unset STUB_LLVM_FAIL STUB_GATE_EXIT
    : > "$STUB_LOG"
    cat > "$T/bin/xcrun" <<'STUB'
#!/bin/bash
echo "xcrun $*" >> "$STUB_LOG"
case "$1 $2" in
    "xccov view") cat "$STUB_REPORT" ;;
    "llvm-cov export") [[ -z "${STUB_LLVM_FAIL:-}" ]] || exit 1; echo '{"data":[],"stub":"llvm"}' ;;
    *) exit 9 ;;
esac
STUB
    cat > "$T/bin/coverage-gate" <<'STUB'
#!/bin/bash
echo "coverage-gate $*" >> "$STUB_LOG"
prev=""
for a in "$@"; do [[ "$prev" == --export ]] && echo "export-content $(tr -d '\n' < "$a")" >> "$STUB_LOG"; prev="$a"; done
exit "${STUB_GATE_EXIT:-0}"
STUB
    chmod +x "$T/bin/xcrun" "$T/bin/coverage-gate"
    PATH="$T/bin:/usr/bin:/bin:/usr/sbin:/sbin"
}

# run [args...]: runs the copy under test, sets OUT and CODE
run() {
    OUT="$(cd "$T/repo" && bash scripts/coverage.sh "$@" 2>&1)"; CODE=$?
}

check() {   # check NAME CONDITION-RESULT(0 = true) [detail]
    if [[ "$2" == 0 ]]; then echo "ok   $1"; else echo "FAIL $1 ${3:-}"; FAILED=1; fi
}
expect_code() { [[ "$CODE" == "$2" ]]; check "$1 exit $2" $? "(got $CODE: $OUT)"; }
expect_out() { [[ "$OUT" == *"$2"* ]]; check "$1 says '$2'" $? "(got: $OUT)"; }
calls() { grep -c "$1" "$STUB_LOG"; }
finish() { PATH="$ORIG_PATH"; rm -rf "$T"; }

case_passesBothExports() {
    setup; run
    expect_code passesBothExports 0
    local gate; gate="$(grep '^coverage-gate' "$STUB_LOG")"
    [[ "$(grep -o -- '--export' <<<"$gate" | wc -l)" -eq 2 && "$gate" == "coverage-gate check "* \
        && "$gate" == *"--config $T/repo/scripts/coverage-thresholds.json"* && "$gate" == *"--root $T/repo"* ]]
    check "passesBothExports gate got two exports, the config and the root" $? "($gate)"
    local contents; contents="$(grep '^export-content' "$STUB_LOG")"
    [[ "$(sed -n 1p <<<"$contents")" == *BChessTests.xctest* && "$(sed -n 2p <<<"$contents")" == *'"stub":"llvm"'* ]]
    check "passesBothExports first export is xccov's report, second llvm-cov's" $? "($contents)"
    local llvm; llvm="$(grep 'llvm-cov export' "$STUB_LOG")"
    [[ "$llvm" == *"-instr-profile $PROFILE $BIN "* && "$llvm" == *"$T/repo/Shared/Engine/A.hpp"* \
        && "$llvm" == *"$T/repo/Shared/Engine/Algorithm/B.hpp"* && "$llvm" != *".cpp"* && "$llvm" != *"C.h"* && "$llvm" != *".swift"* ]]
    check "passesBothExports llvm-cov got the profile, the binary and only the .hpp files" $? "($llvm)"
    [[ "$(calls 'xccov view')" -eq 1 ]]; check "passesBothExports xccov ran once" $?
    finish
}
case_measureCountsHeaders() {
    setup; run --measure
    expect_code measureCountsHeaders 0
    local gate; gate="$(grep '^coverage-gate' "$STUB_LOG")"
    [[ "$gate" == "coverage-gate measure "* && "$(grep -o -- '--export' <<<"$gate" | wc -l)" -eq 2 && "$gate" == *"--extension .hpp"* ]]
    check "measureCountsHeaders gate got two exports and .hpp" $? "($gate)"
    finish
}
case_noTestsTargetInTheReport() {
    setup; echo '{"targets":[{"name":"BChess.app","buildProductPath":"/x/BChess"}]}' > "$T/report.json"; run
    expect_code noTestsTargetInTheReport 2; expect_out noTestsTargetInTheReport BChessTests
    finish
}
case_buildFolderGone() {
    setup; rm "$BIN"; run
    expect_code buildFolderGone 2; expect_out buildFolderGone "build folder of this test run is gone"
    finish
}
case_noProfile() {
    setup; rm "$PROFILE"; run
    expect_code noProfile 2; expect_out noProfile "no Coverage.profdata"
    finish
}
case_twoProfiles() {
    setup; mkdir "$T/dd/Build/ProfileData/BBB"; : > "$T/dd/Build/ProfileData/BBB/Coverage.profdata"
    touch -t 202601020000 "$T/dd/Build/ProfileData/BBB/Coverage.profdata"; run
    expect_code twoProfiles 2; expect_out twoProfiles "2 Coverage.profdata"
    finish
}
case_profileFromALaterRun() {
    setup; touch -t 202601020200 "$PROFILE"; run
    expect_code profileFromALaterRun 2; expect_out profileFromALaterRun "tested again"
    [[ "$(calls coverage-gate)" -eq 0 ]]; check "profileFromALaterRun gate not called" $?
    finish
}
case_sourceNewerThanTheBinary() {
    setup; touch -t 202601010200 "$T/repo/Shared/Engine/Algorithm/B.hpp"; run
    expect_code sourceNewerThanTheBinary 2; expect_out sourceNewerThanTheBinary "changed after the test run"
    finish
}
case_sourceNewerThanTheBundle() {
    setup; touch -t 202601030000 "$T/repo/Shared/Model/E.swift"; touch -t 202601040000 "$BIN"; run
    expect_code sourceNewerThanTheBundle 2; expect_out sourceNewerThanTheBundle "changed after the test run"
    finish
}
case_llvmCovFails() {
    setup; export STUB_LLVM_FAIL=1; run
    expect_code llvmCovFails 2
    [[ "$(calls coverage-gate)" -eq 0 ]]; check "llvmCovFails gate not called" $?
    finish
}
case_gateExitCodeIsKept() {
    setup; export STUB_GATE_EXIT=1; run
    expect_code gateExitCodeIsKept 1
    finish
}

CASES=(passesBothExports measureCountsHeaders noTestsTargetInTheReport buildFolderGone noProfile twoProfiles
       profileFromALaterRun sourceNewerThanTheBinary sourceNewerThanTheBundle llvmCovFails gateExitCodeIsKept)
[[ $# -eq 0 ]] || CASES=("$@")
for c in "${CASES[@]}"; do "case_$c"; done
exit "$FAILED"
