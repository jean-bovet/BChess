#!/bin/bash
# Lifecycle checks for scripts/snapshot-gallery.sh: stub `xcrun`, `xcodebuild`, `simpool`, `buildlock` and `caffeinate`
# answer from a state file and log every call, so no real simulator or build is touched. PATH is the stubs plus the system
# directories only, so a real `simpool` / `buildlock` is never reached: the fallback cases run without them, the pool_*
# cases add stubs of both (pool_setup). The script under test runs from a scratch tree whose
# scripts/preview-gallery.py is a stub too (previews/ of the checkout is never written).
#
#   scripts/test_snapshot_gallery.sh [case ...]                 # all cases, or the named ones
#   SNAPSHOT_GALLERY_SCRIPT=/path/to/copy scripts/test_snapshot_gallery.sh   # test a mutated copy (SNAPSHOT_MAC_SCRIPT: the Mac one)
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${SNAPSHOT_GALLERY_SCRIPT:-$ROOT/scripts/snapshot-gallery.sh}"
SCRIPT_MAC="${SNAPSHOT_MAC_SCRIPT:-$ROOT/scripts/snapshot-mac.sh}"
FAILED=0
ORIG_PATH="$PATH"; ORIG_TMPDIR="${TMPDIR:-}"
UDID="11111111-2222-3333-4444-555555555555"
POOL_UDID="77777777-0000-0000-0000-000000000000"

setup() {   # $1 = state of the "BChess Agent" simulator: Booted | Shutdown | missing
    T="$(mktemp -d)"
    mkdir -p "$T/bin"
    export TMPDIR="$T" STUB_LOG="$T/calls.log" STUB_STATE="$T/state" BCHESS_SNAPSHOT_DD="$T/dd" BCHESS_SNAPSHOT_KILL_GRACE=1 \
        STUB_UDID="$UDID" BCHESS_SNAPSHOT_LOCK="$T/gallery.lock"
    unset SIMULATOR_UDID PREVIEW_GALLERY_OUT STUB_BUILD_FAIL STUB_TEST_MODE STUB_BUILD_BLOCK STUB_TEST_BLOCK STUB_ACQUIRE_FAIL STUB_ACQUIRE_BLOCK STUB_CHECK STUB_TEST_LINGER STUB_BOUNDARY STUB_BUILDLOCK_GIVEUP STUB_RELEASE_SLOW STUB_RELEASE_FAIL STUB_SHUTDOWN_SLOW STUB_SHUTDOWN_FAIL STUB_LIST_HANG STUB_BOOT_BLOCK BCHESS_SNAPSHOT_LOCK_WAIT
    : > "$STUB_LOG"
    # probe NAME: appends "NAME fd9=open|closed lockfile=open|closed lock=held|free" to probe.log: whether the stub
    # inherited a descriptor 9 or any descriptor on the gallery lock file, and whether the lock is held at that moment
    cat > "$T/probe.sh" <<'PROBE'
probe() {
    local fd=closed file=closed lk=free f inode
    { true >&9; } 2>/dev/null && fd=open
    # By inode: /dev/fd reports its own device, so -ef never matches
    inode="$(/usr/bin/stat -f %i "$BCHESS_SNAPSHOT_LOCK" 2>/dev/null)"
    for f in /dev/fd/*; do [ -n "$inode" ] && [ "$(/usr/bin/stat -f %i "$f" 2>/dev/null)" = "$inode" ] && file=open; done
    /usr/bin/lockf -k -s -t 0 "$BCHESS_SNAPSHOT_LOCK" true 2>/dev/null || lk=held
    echo "$1 fd9=$fd lockfile=$file lock=$lk" >> "$TMPDIR/probe.log"
}
# A stub that blocks as a real xcodebuild under buildlock does: it waits on a background sleep (a bash trap runs only
# once a foreground command has ended) and takes 1 s to die on TERM. Its trap ignores the other signals first, so a
# group signal does not shorten its death, touches "dying", and stops and reaps its sleep, so nothing is left behind.
slow_block() {
    trap 'trap "" INT TERM HUP; touch "$TMPDIR/dying"; kill "$S" 2>/dev/null; wait "$S" 2>/dev/null; sleep 1; exit 143' TERM
    sleep 60 < /dev/null > /dev/null 2>&1 & S=$!
    wait "$S"
}
PROBE
    if [ "$1" = missing ]; then : > "$STUB_STATE"; else echo "$1" > "$STUB_STATE"; fi
    # The state file holds the simulator's state (Booted|Shutdown); empty = it does not exist.
    cat > "$T/bin/xcrun" <<'STUB'
#!/bin/bash
echo "$*" >> "$STUB_LOG"
. "$TMPDIR/probe.sh"; probe xcrun
[ "$1" = simctl ] || exit 99
state="$(cat "$STUB_STATE")"
case "$2" in
    list)
        # The late child of a give-back that was told to stop: a listing that hangs once the shutdown has been TERMed
        [ "${STUB_LIST_HANG:-}" = 1 ] && [ -e "$TMPDIR/shutdown.termed" ] && { echo $$ > "$TMPDIR/list.pid"; exec sleep 60; }
        echo "== Devices =="; echo "-- iOS 27.0 --"
        if [ -n "$state" ] && { [ "$3 $4" = "devices available" ] || [ "$state" = Booted ]; }; then
            echo "    BChess Agent ($STUB_UDID) ($state)"
        fi ;;
    create) echo Shutdown > "$STUB_STATE"; echo "$STUB_UDID" ;;
    bootstatus)
        [ -n "${STUB_BOOT_BLOCK:-}" ] && { echo $$ > "$TMPDIR/boot.pid"; slow_block; }
        echo Booted > "$STUB_STATE" ;;
    shutdown)
        # hang: never ends (the recorded pid is the hanging process itself). term-fail: a process that installs its own
        # TERM handler (a shell stub cannot trap a signal that was ignored when it started) and only then says it is
        # ready; on TERM it touches shutdown.termed and fails with the state left Booted.
        [ "${STUB_SHUTDOWN_SLOW:-}" = hang ] && { echo $$ > "$TMPDIR/shutdown.pid"; touch "$TMPDIR/shutting-down"; exec sleep 60; }
        [ "${STUB_SHUTDOWN_SLOW:-}" = term-fail ] && { echo $$ > "$TMPDIR/shutdown.pid"; exec /usr/bin/python3 -c "
import os, signal, time
tmp = os.environ['TMPDIR']
def on_term(*_):
    open(tmp + '/shutdown.termed', 'w').close()
    os._exit(1)
signal.signal(signal.SIGTERM, on_term)
open(tmp + '/shutting-down', 'w').close()
time.sleep(60)
"; }
        case "${STUB_SHUTDOWN_SLOW:-}" in hang|term-fail|"") ;; *) touch "$TMPDIR/shutting-down"; sleep "$STUB_SHUTDOWN_SLOW" ;; esac
        [ "${STUB_SHUTDOWN_FAIL:-}" = 1 ] && exit 1
        echo Shutdown > "$STUB_STATE" ;;
esac
exit 0
STUB
    cat > "$T/bin/xcodebuild" <<'STUB'
#!/bin/bash
echo "xcodebuild $* device=${TEST_RUNNER_BCHESS_SNAPSHOT_DEVICE:-}" >> "$STUB_LOG"
. "$TMPDIR/probe.sh"; probe "xcodebuild $1"
case "$1" in
    build-for-testing)
        [ -n "${STUB_BUILD_BLOCK:-}" ] && { echo $$ > "$TMPDIR/xcb.pid"; exec sleep 60; }
        [ -n "${STUB_BUILD_FAIL:-}" ] && exit 1
        exit 0 ;;
    test-without-building)
        [ "${STUB_TEST_BLOCK:-}" = slow ] && { echo $$ > "$TMPDIR/xcb.pid"; slow_block; }
        [ -n "${STUB_TEST_BLOCK:-}" ] && { echo $$ > "$TMPDIR/xcb.pid"; exec sleep 60; }
        [ "${STUB_TEST_MODE:-ok}" = fail ] && exit 1
        [ -n "${STUB_TEST_LINGER:-}" ] && { sleep 3 < /dev/null > /dev/null 2>&1 & echo $! > "$TMPDIR/linger.pid"; }
        mkdir -p "$TEST_RUNNER_BCHESS_SNAPSHOT_DIR"; echo '[]' > "$TEST_RUNNER_BCHESS_SNAPSHOT_DIR/manifest.json"
        echo "gallery: 0 scenario(s) rendered"
        # The measured boundary line the real test prints; STUB_BOUNDARY replaces it, an empty one prints none
        [ -n "${STUB_BOUNDARY-x}" ] && printf '%s\n' "${STUB_BOUNDARY-gallery: boundaries settings=0 library=0 network=0}"
        exit 0 ;;
esac
exit 0
STUB
    cat > "$T/bin/caffeinate" <<'STUB'
#!/bin/bash
echo "caffeinate $*" >> "$STUB_LOG"
STUB
    cat > "$T/bin/open" <<'STUB'
#!/bin/bash
echo "open $*" >> "$STUB_LOG"
. "$TMPDIR/probe.sh"; probe open
STUB
    chmod +x "$T/bin/"*
    export PATH="$T/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    MARKER="$T/bchess-snapshot-gallery.$UDID.booted"
    TREE="$T/tree"; mkdir -p "$TREE/scripts"
    cp "$SCRIPT" "$TREE/scripts/snapshot-gallery.sh"
    cp "$ROOT/scripts/languages.sh" "$ROOT/scripts/gallery-common.sh" "$TREE/scripts/"
    cat > "$TREE/scripts/preview-gallery.py" <<'STUB'
import os, sys
with open(os.environ['TMPDIR'] + '/pg.log', 'a') as handle:
    handle.write(' '.join(sys.argv[1:]) + '\n')
if '--import' in sys.argv:
    out = os.environ.get('PREVIEW_GALLERY_OUT', 'previews')
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, 'index.html'), 'w').close()
    sys.exit(0 if os.path.isfile(os.path.join(sys.argv[sys.argv.index('--import') + 1], 'manifest.json')) else 1)
if os.environ.get('STUB_CHECK') == 'fail':
    print('CHECK FAILED [en] (1):'); sys.exit(1)
print('CHECK OK [en]: 0 cards')
STUB
}

# The pool tools: `simpool acquire` prints POOL_UDID (or fails with 75, or blocks), `buildlock` runs the command after
# `--`, its output appended to --log.
pool_setup() {
    setup Shutdown
    cat > "$T/bin/simpool" <<'STUB'
#!/bin/bash
echo "simpool $*" >> "$STUB_LOG"
. "$TMPDIR/probe.sh"; probe "simpool $1"
case "$1" in
    acquire)
        [ -n "${STUB_ACQUIRE_FAIL:-}" ] && { echo "simpool: no simulator within the wait" >&2; exit 75; }
        [ "${STUB_ACQUIRE_BLOCK:-}" = grant ] && { echo "77777777-0000-0000-0000-000000000000"; echo $$ > "$TMPDIR/acquire.pid"; slow_block; }
        [ -n "${STUB_ACQUIRE_BLOCK:-}" ] && { echo $$ > "$TMPDIR/acquire.pid"; exec sleep 60; }
        echo "77777777-0000-0000-0000-000000000000" ;;
    release)
        [ -n "${STUB_RELEASE_FAIL:-}" ] && exit 1
        # hang: never ends. hang-term: a process with its own TERM handler (see the shutdown stub), ready once it
        # touches `releasing`; on TERM it writes release.term and exits 3. Either way the recorded pid is the process itself.
        [ "${STUB_RELEASE_SLOW:-}" = hang ] && { echo $$ > "$TMPDIR/release.pid"; touch "$TMPDIR/releasing"; exec sleep 60 < /dev/null > /dev/null 2>&1; }
        [ "${STUB_RELEASE_SLOW:-}" = hang-term ] && { echo $$ > "$TMPDIR/release.pid"; exec /usr/bin/python3 -c "
import os, signal, time
tmp = os.environ['TMPDIR']
def on_term(*_):
    open(tmp + '/release.term', 'w').close()
    os._exit(3)
signal.signal(signal.SIGTERM, on_term)
open(tmp + '/releasing', 'w').close()
time.sleep(60)
"; }
        if [ -n "${STUB_RELEASE_SLOW:-}" ]; then
            echo $$ > "$TMPDIR/release.pid"; touch "$TMPDIR/releasing"
            sleep "$STUB_RELEASE_SLOW" < /dev/null > /dev/null 2>&1
            echo "simpool released $2" >> "$STUB_LOG"
        fi ;;
    *) exit 2 ;;
esac
STUB
    cat > "$T/bin/buildlock" <<'STUB'
#!/bin/bash
echo "buildlock $*" >> "$STUB_LOG"
. "$TMPDIR/probe.sh"; probe buildlock
# STUB_BUILDLOCK_GIVEUP: no build slot (or folder) within the wait, buildlock's own 75, the command never runs
[ -n "${STUB_BUILDLOCK_GIVEUP:-}" ] && { echo "buildlock: gave up waiting" >&2; exit 75; }
log=""
while [ "$1" != -- ]; do
    case "$1" in --log) log="$2"; shift 2 ;; --folder|--wait) shift 2 ;; *) shift ;; esac
done
shift
if [ -n "$log" ]; then exec "$@" >> "$log" 2>&1; else exec "$@"; fi
STUB
    chmod +x "$T/bin/simpool" "$T/bin/buildlock"
}

expect() {   # $1 = case name, $2 = condition description, rest = test command
    local name="$1" what="$2"; shift 2
    if "$@"; then echo "ok   $name: $what"; else echo "FAIL $name: $what"; FAILED=1; fi
}
called() { grep -q -- "$1" "$STUB_LOG"; }
not_called() { ! called "$1"; }
state_is() { [ "$(cat "$STUB_STATE")" = "$1" ]; }
gallery() { "$TREE/scripts/snapshot-gallery.sh" "$@" > "$T/out.log" 2>&1; }

# --- fallback: no simpool / buildlock on PATH, the script's own simulator ---

fallback_run() {   # creates the missing simulator, boots it, renders, shuts it down; xcodebuild without buildlock
    setup missing
    gallery --no-open; local status=$?
    expect fallback_run "exits zero" [ "$status" = 0 ]
    expect fallback_run "reached CHECK OK" grep -q "CHECK OK" "$T/out.log"
    expect fallback_run "created its simulator" called "simctl create BChess Agent"
    expect fallback_run "booted it" called "simctl bootstatus $UDID -b"
    expect fallback_run "tested on it, no parallel testing" called "xcodebuild test-without-building .*-destination id=$UDID .*-parallel-testing-enabled NO"
    expect fallback_run "shut it down" called "simctl shutdown $UDID"
    expect fallback_run "left it shut down" state_is Shutdown
    expect fallback_run "no pool, no buildlock" not_called "simpool\|buildlock"
    expect fallback_run "kept the Mac awake for its own lifetime" called "caffeinate -dims -w [0-9]"
}

fallback_keep_booted() {
    setup Shutdown
    gallery --keep-booted --no-open; local status=$?
    expect fallback_keep_booted "exits zero" [ "$status" = 0 ]
    expect fallback_keep_booted "left it booted" state_is Booted
    expect fallback_keep_booted "no shutdown" not_called "simctl shutdown"
    gallery --shutdown; status=$?
    expect fallback_keep_booted "--shutdown exits zero" [ "$status" = 0 ]
    expect fallback_keep_booted "--shutdown shut it down" state_is Shutdown
}

fallback_borrowed() {   # booted by somebody else: used, never shut down
    setup Booted
    gallery --no-open; local status=$?
    expect fallback_borrowed "exits zero" [ "$status" = 0 ]
    expect fallback_borrowed "not shut down" not_called "simctl shutdown"
}

fallback_test_fails() {
    setup Shutdown
    STUB_TEST_MODE=fail gallery --no-open; local status=$?
    expect fallback_test_fails "exits non-zero" [ "$status" != 0 ]
    expect fallback_test_fails "shut its simulator down" state_is Shutdown
}

# --- the pool: a lease from simpool, builds under buildlock, never a simulator of its own ---

no_simctl_lifecycle() {   # $1 = case
    expect "$1" "no simctl create, boot, shutdown or erase" not_called "simctl \(create\|boot\|bootstatus\|shutdown\|erase\)"
    expect "$1" "no marker written" bash -c '! ls "$0"/bchess-snapshot-gallery.* >/dev/null 2>&1' "$T"
}

pool_run() {
    pool_setup
    gallery --no-open; local status=$?
    expect pool_run "exits zero" [ "$status" = 0 ]
    expect pool_run "reached CHECK OK" grep -q "CHECK OK" "$T/out.log"
    expect pool_run "a full run runs the full check" grep -qx -- "--check" "$T/pg.log"
    expect pool_run "leased an iphone for its own process" called "simpool acquire --spec iphone --pid "
    expect pool_run "built under buildlock on the DerivedData folder" called "buildlock --folder $T/dd --log .* -- xcodebuild build-for-testing"
    expect pool_run "tested under buildlock without a build slot" called "buildlock --folder $T/dd --log .* --no-slot -- xcodebuild test-without-building"
    expect pool_run "on the leased simulator, no parallel testing" called "xcodebuild test-without-building .*-destination id=$POOL_UDID .*-parallel-testing-enabled NO"
    expect pool_run "tests in the US region, the iphone device, the snapshot test only" called "xcodebuild test-without-building .*-testRegion US .*-only-testing:BChessGalleryTests/GallerySuites/SnapshotGalleryTests device=iphone"
    expect pool_run "the page lands in previews/" test -f "$TREE/previews/index.html"
    expect pool_run "released the lease" called "simpool release $POOL_UDID --app ch.arizona-software.BChess"
    expect pool_run "released after the test" bash -c 'grep -n "test-without-building\|simpool release" "$0" | tail -1 | grep -q "simpool release"' "$STUB_LOG"
    expect pool_run "kept the Mac awake for its own lifetime" called "caffeinate -dims -w [0-9]"
    expect pool_run "forwarded the zero boundary line" grep -q -x "  gallery: boundaries settings=0 library=0 network=0" "$T/out.log"
    expect pool_run "no fixed network echo" bash -c '! grep -q "network: none" "$0"' "$T/out.log"
    no_simctl_lifecycle pool_run
}

pool_options() {   # --keep-booted and --shutdown are no-ops with the pool
    pool_setup
    gallery --keep-booted --no-open; local status=$?
    expect pool_options "--keep-booted exits zero" [ "$status" = 0 ]
    expect pool_options "--keep-booted says the pool keeps it booted" grep -q "the pool keeps its simulators booted" "$T/out.log"
    expect pool_options "released the lease" called "simpool release $POOL_UDID"
    gallery --shutdown; status=$?
    expect pool_options "--shutdown exits zero" [ "$status" = 0 ]
    expect pool_options "--shutdown says nothing done" grep -q "nothing done" "$T/out.log"
    expect pool_options "no simctl call at all" not_called "simctl"
    no_simctl_lifecycle pool_options
}

pool_acquire_fails() {   # no simulator within simpool's wait: fails with 1, nothing built, nothing released
    pool_setup
    STUB_ACQUIRE_FAIL=1 gallery --no-open; local status=$?
    expect pool_acquire_fails "exits 1 (not simpool's 75)" [ "$status" = 1 ]
    expect pool_acquire_fails "says so" grep -q "No iphone simulator from the pool" "$T/out.log"
    expect pool_acquire_fails "no build started" not_called xcodebuild
    expect pool_acquire_fails "nothing to release" not_called "simpool release"
    no_simctl_lifecycle pool_acquire_fails
}

pool_failed_expects() {   # $1 = case, $2 = status
    expect "$1" "exits non-zero" [ "$2" != 0 ]
    expect "$1" "released the lease" called "simpool release $POOL_UDID"
    no_simctl_lifecycle "$1"
}
pool_build_fails() { pool_setup; STUB_BUILD_FAIL=1 gallery --no-open; pool_failed_expects pool_build_fails $?
    expect pool_build_fails "no test started" not_called "xcodebuild test-without-building"; }
pool_test_fails() { pool_setup; STUB_TEST_MODE=fail gallery --no-open; pool_failed_expects pool_test_fails $?; }
# 75 means the gallery lock only: buildlock giving up (its own 75) ends the run with 1, on both scripts
buildlock_gives_up() {
    pool_setup
    STUB_BUILDLOCK_GIVEUP=1 gallery --no-open; local status=$?
    pool_failed_expects buildlock_gives_up "$status"
    expect buildlock_gives_up "exits 1 (not buildlock's 75)" [ "$status" = 1 ]
    expect buildlock_gives_up "nothing imported" bash -c '! grep -q -e "--import" "$0" 2> /dev/null' "$T/pg.log"
    mac_setup
    STUB_BUILDLOCK_GIVEUP=1 mac --no-open; status=$?
    expect buildlock_gives_up "Mac: exits 1 (not buildlock's 75)" [ "$status" = 1 ]
    expect buildlock_gives_up "Mac: nothing imported" test ! -e "$T/imported.txt"
}
pool_check_fails() { pool_setup; STUB_CHECK=fail gallery --no-open; pool_failed_expects pool_check_fails $?
    expect pool_check_fails "said CHECK FAILED" grep -q "CHECK FAILED" "$T/out.log"; }

start_signalled() {   # $1 = own|shared (own: its own session and process group, as a terminal's foreground job), rest = VAR=value
    # for the script: the script in the background, its pid in $PID. A background job ignores SIGINT: restore it, as a
    # terminal's Ctrl-C would reach the script.
    local own="$1" setsid=""; shift
    [ "$own" = own ] && setsid="os.setsid(); "
    env "$@" python3 -c "import os, signal, sys; ${setsid}signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])" \
        "$TREE/scripts/snapshot-gallery.sh" --no-open > "$T/out.log" 2>&1 &
    PID=$!
}

pool_signalled() {   # $1 = signal, $2 = phase (acquire|build|test)
    local sig="$1" phase="$2" want block pidfile name="pool_signalled_$(echo "$1" | tr A-Z a-z)_$2"
    case "$sig" in INT) want=130 ;; TERM) want=143 ;; HUP) want=129 ;; esac
    pool_setup
    pidfile="$T/xcb.pid"
    case "$phase" in acquire) block=STUB_ACQUIRE_BLOCK; pidfile="$T/acquire.pid" ;; build) block=STUB_BUILD_BLOCK ;; test) block=STUB_TEST_BLOCK ;; esac
    start_signalled shared "$block=1"
    local pid=$PID i
    for i in $(seq 1 100); do [ -s "$pidfile" ] && break; sleep 0.1; done
    kill -"$sig" "$pid"
    for i in $(seq 1 30); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    expect "$name" "ended within 3 s of the signal" bash -c '! kill -0 "$0" 2>/dev/null' "$pid"
    expect "$name" "the blocking child was stopped" bash -c '! kill -0 "$(cat "$0")" 2>/dev/null' "$pidfile"
    # The script has ended but is not reaped yet: its lock holder lets go on the exit itself, within a second
    wait_for 2 lock_free
    expect "$name" "the gallery lock is free" lock_free
    kill -KILL "$pid" 2>/dev/null; [ -s "$pidfile" ] && kill -KILL "$(cat "$pidfile")" 2>/dev/null
    wait "$pid"; local status=$?
    expect "$name" "exits $want" [ "$status" = "$want" ]
    if [ "$phase" = acquire ]; then
        expect "$name" "no lease granted: nothing released" not_called "simpool release"
        expect "$name" "no build started" not_called xcodebuild
    else
        expect "$name" "released the lease" called "simpool release $POOL_UDID"
        expect "$name" "the lock was still held while the cleanup released the lease" probed "^simpool release fd9=closed lockfile=closed lock=held"
    fi
    no_simctl_lifecycle "$name"
}
pool_signalled_int_acquire() { pool_signalled INT acquire; }
pool_signalled_int_build() { pool_signalled INT build; }
pool_signalled_int_test() { pool_signalled INT test; }
pool_signalled_term_test() { pool_signalled TERM test; }
pool_signalled_hup_build() { pool_signalled HUP build; }

pool_duo() {   # the Duo pass: a duo lease, device=duo, the page under previews/duo, the iPhone gallery untouched
    pool_setup
    gallery --device duo --no-open; local status=$?
    expect pool_duo "exits zero" [ "$status" = 0 ]
    expect pool_duo "leased a duo, never an iphone" called "simpool acquire --spec duo --pid "
    expect pool_duo "no iphone lease" not_called "spec iphone"
    expect pool_duo "tested with device=duo" called "xcodebuild test-without-building .*-testRegion US .*device=duo"
    expect pool_duo "the page is in previews/duo/index.html" test -f "$TREE/previews/duo/index.html"
    expect pool_duo "no page in previews/" bash -c '! test -e "$0/previews/index.html"' "$TREE"
    expect pool_duo "released the lease once" bash -c '[ "$(grep -c "simpool release" "$0")" = 1 ]' "$STUB_LOG"
    expect pool_duo "released the duo" called "simpool release $POOL_UDID"
    no_simctl_lifecycle pool_duo
}

pool_ipad() {   # the iPad pass: an ipad lease, device=ipad, the page under previews/ipad, the iPhone gallery untouched
    pool_setup
    gallery --device ipad --no-open; local status=$?
    expect pool_ipad "exits zero" [ "$status" = 0 ]
    expect pool_ipad "leased an ipad, never an iphone" called "simpool acquire --spec ipad --pid "
    expect pool_ipad "no iphone lease" not_called "spec iphone"
    expect pool_ipad "tested with device=ipad" called "xcodebuild test-without-building .*-testRegion US .*device=ipad"
    expect pool_ipad "the page is in previews/ipad/index.html" test -f "$TREE/previews/ipad/index.html"
    expect pool_ipad "no page in previews/" bash -c '! test -e "$0/previews/index.html"' "$TREE"
    expect pool_ipad "released the lease once" bash -c '[ "$(grep -c "simpool release" "$0")" = 1 ]' "$STUB_LOG"
    expect pool_ipad "released the ipad" called "simpool release $POOL_UDID"
    no_simctl_lifecycle pool_ipad
}

unknown_device() {   # --device watch: exit 2 before any lease or build
    pool_setup
    gallery --device watch --no-open; local status=$?
    expect unknown_device "exits 2" [ "$status" = 2 ]
    expect unknown_device "says so" grep -q "unknown device" "$T/out.log"
    expect unknown_device "no lease" not_called "simpool"
    expect unknown_device "no build" not_called "xcodebuild"
    no_simctl_lifecycle unknown_device
}

simulator_udid() {   # SIMULATOR_UDID: used as is, never leased, never released
    pool_setup
    SIMULATOR_UDID="99999999-0000-0000-0000-000000000000" gallery --no-open; local status=$?
    expect simulator_udid "exits zero" [ "$status" = 0 ]
    expect simulator_udid "no lease" not_called "simpool acquire"
    expect simulator_udid "tested on that id" called "xcodebuild test-without-building .*-destination id=99999999-0000-0000-0000-000000000000 "
    expect simulator_udid "no release" not_called "simpool release"
    no_simctl_lifecycle simulator_udid
}

fallback_udid() {   # SIMULATOR_UDID without the pool: used as is, never marked, booted, shut down or released
    setup Booted
    echo "$UDID" > "$MARKER"   # a stale marker of an earlier run must not make it ours
    SIMULATOR_UDID="$UDID" gallery --no-open; local status=$?
    expect fallback_udid "exits zero" [ "$status" = 0 ]
    expect fallback_udid "tested on that id" called "xcodebuild test-without-building .*-destination id=$UDID "
    expect fallback_udid "no create, boot, bootstatus or shutdown" not_called "simctl \(create\|boot\|bootstatus\|shutdown\|erase\)"
    expect fallback_udid "left it booted" state_is Booted
    expect fallback_udid "the marker is untouched" test -f "$MARKER"
    expect fallback_udid "no pool call" not_called "simpool"
    setup missing
    SIMULATOR_UDID="$UDID" gallery --no-open; status=$?
    expect fallback_udid "an unknown simulator is not created either" not_called "simctl \(create\|boot\|bootstatus\|shutdown\|erase\)"
}

pool_languages() {   # --lang: one lease and one build, a test run and an import per language; only English is checked
    pool_setup
    gallery --lang fr,he --only x --no-open; local status=$?
    expect pool_languages "exits zero" [ "$status" = 0 ]
    expect pool_languages "French in the French region" called "xcodebuild test-without-building .*-testLanguage fr -testRegion FR "
    expect pool_languages "Hebrew in the Israeli region" called "xcodebuild test-without-building .*-testLanguage he -testRegion IL "
    expect pool_languages "no English run" not_called "-testLanguage en"
    expect pool_languages "one lease" bash -c '[ "$(grep -c "simpool acquire" "$0")" = 1 ]' "$STUB_LOG"
    expect pool_languages "one build" bash -c '[ "$(grep -c "^xcodebuild build-for-testing" "$0")" = 1 ]' "$STUB_LOG"
    expect pool_languages "two test runs" bash -c '[ "$(grep -c "^xcodebuild test-without-building" "$0")" = 2 ]' "$STUB_LOG"
    expect pool_languages "released the lease once" bash -c '[ "$(grep -c "simpool release" "$0")" = 1 ]' "$STUB_LOG"
    expect pool_languages "imported French with --lang fr" grep -q -- "--import .* --lang fr" "$T/pg.log"
    expect pool_languages "imported Hebrew with --lang he" grep -q -- "--import .* --lang he" "$T/pg.log"
    expect pool_languages "a language run is not checked" bash -c '! grep -q -- "--check" "$0"' "$T/pg.log"
    no_simctl_lifecycle pool_languages
    # English in the list: imported as before (partial), and the check runs once
    pool_setup
    gallery --lang en,fr --only x --no-open; status=$?
    expect pool_languages "en,fr exits zero" [ "$status" = 0 ]
    expect pool_languages "English run in the US region" called "xcodebuild test-without-building .*-testLanguage en -testRegion US "
    expect pool_languages "English imported without --lang" grep -q -- "--import [^ ]* --partial$" "$T/pg.log"
    expect pool_languages "English is checked, the partial check of the run's scenarios" grep -qx -- "--check --only x" "$T/pg.log"
    expect pool_languages "reached CHECK OK" grep -q "CHECK OK" "$T/out.log"
    # Refusals: before any lease or build
    local bad
    for bad in "--lang xx --only x" "--lang fr,xx --only x" "--lang es --only x" "--lang fr" "--lang de,it" "--lang"; do
        pool_setup
        gallery $bad --no-open; status=$?
        expect pool_languages "\"$bad\" exits 2" [ "$status" = 2 ]
        expect pool_languages "\"$bad\" leased nothing, built nothing" not_called "simpool\|xcodebuild"
    done
    # English alone needs no --only: the default run
    pool_setup
    gallery --lang en --no-open; status=$?
    expect pool_languages "--lang en without --only is the default run" [ "$status" = 0 ]
}

mac_languages() {   # the Mac gallery: --lang renders all six windows per language, no --only needed
    mac_setup
    mac --lang ar,it --no-open; local status=$?
    expect mac_languages "exits zero" [ "$status" = 0 ]
    expect mac_languages "Arabic in the Saudi region" called "xcodebuild test .*-testLanguage ar -testRegion SA "
    expect mac_languages "Italian in the Italian region" called "xcodebuild test .*-testLanguage it -testRegion IT "
    expect mac_languages "no English run" not_called "-testLanguage en"
    expect mac_languages "imported Arabic with --lang ar" grep -q -- "--import .* --lang ar" "$T/pg.log"
    expect mac_languages "imported Italian with --lang it" grep -q -- "--import .* --lang it" "$T/pg.log"
    expect mac_languages "a language run is not checked" bash -c '! grep -q -- "--check" "$0"' "$T/pg.log"
    local bad
    for bad in "--lang xx" "--lang"; do
        mac_setup
        mac $bad --no-open; status=$?
        expect mac_languages "\"$bad\" exits 2" [ "$status" = 2 ]
        expect mac_languages "\"$bad\" ran nothing" not_called "xcodebuild"
    done
    mac_setup
    mac --lang en --no-open; status=$?
    expect mac_languages "--lang en is the default run: checked" grep -q -- "^--check$" "$T/pg.log"
}

# --- the page script, real, on a fake manifest and real PNGs ---

png() {   # $1 = path, $2 = grey level: a PNG with one pixel 16 levels off (a render); $3 = blank: one colour everywhere;
          # $4 x $5 = its pixel size (default 12 x 12: a 6x6 pt card at 2x, a 4x4 pt one at 3x)
    python3 -c 'import struct, sys, zlib
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
level = int(sys.argv[2]); width, height = int(sys.argv[4]), int(sys.argv[5])
row = b"\x00" + bytes([level, level, level]) * width
other = level - 16 if level > 127 else level + 16
last = b"\x00" + bytes([level, level, level]) * (width - 1) + (bytes([level] * 3) if sys.argv[3] == "blank" else bytes([other] * 3))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(row * (height - 1) + last)) + chunk(b"IEND", b""))' "$1" "$2" "${3:-}" "${4:-12}" "${5:-12}"
}

page_setup() {   # a scratch tree with the real page script, the luminance helper and the scenarios file
    # The real tools again (the stubs' PATH and TMPDIR of an earlier case are gone), for the swift helper
    export PATH="$ORIG_PATH"; if [ -n "$ORIG_TMPDIR" ]; then export TMPDIR="$ORIG_TMPDIR"; else unset TMPDIR; fi
    T="$(mktemp -d)"
    TREE="$T/tree"; mkdir -p "$TREE/scripts" "$TREE/BChessGalleryTests"
    cp "$ROOT/scripts/preview-gallery.py" "$ROOT/scripts/preview-luminance.swift" "$TREE/scripts/"
    cp "$ROOT/BChessGalleryTests/GalleryScenarios.swift" "$TREE/BChessGalleryTests/"
    unset PREVIEW_GALLERY_OUT
    PAGE="python3 $TREE/scripts/preview-gallery.py"
}

fake_run() {   # $1 = directory, $2... = "slug:platform" (platform empty: none in the manifest entry); a light and a dark PNG each
    # (12 x 12 px: a 6x6 pt card at 2x; at 3x a 4x4 pt one, for duo-inner and for every card when $FAKE_DUO_PASS is set)
    local dir="$1" entry slug platform points scale json="" sep=""; shift
    mkdir -p "$dir"
    for entry in "$@"; do
        slug="${entry%%:*}"; platform="${entry#*:}"
        if [ -n "${FAKE_DUO_PASS:-}" ] || [ "$platform" = duo-inner ]; then points="[4,4]" scale=3; else points="[6,6]" scale=2; fi
        png "$dir/$slug.png" 240; png "$dir/$slug.dark.png" 20
        json="$json$sep{\"name\":\"$slug\",\"group\":\"G\",\"slug\":\"$slug\",\"size\":\"${points:1:1}x${points:3:1}\",\"points\":$points,\"scale\":$scale${platform:+,\"platform\":\"$platform\"}}"; sep=","
    done
    echo "[$json]" > "$dir/manifest.json"
}

layout() {   # images in <platform>/, the manifest in data/, the page at the top only
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:" "beta:duo-inner"
    png "$T/run/stray.png" 100
    $PAGE --import "$T/run" > "$T/out.log" 2>&1; local status=$?
    expect layout "the import exits zero" [ "$status" = 0 ]
    expect layout "no platform means iphone/" test -f previews/iphone/alpha.png -a -f previews/iphone/alpha.dark.png
    expect layout "the platform picks the folder" test -f previews/duo-inner/beta.png
    expect layout "an image the manifest does not name lands in other/" test -f previews/other/stray.png
    expect layout "the manifest is in data/" test -f previews/data/manifest.json
    expect layout "only the page and folders at the top" bash -c 'cd previews && [ "$(ls | sort | tr "\n" " ")" = "data duo-inner index.html iphone other " ]'
    expect layout "the page links the folder" grep -q 'href="duo-inner/beta.png"' previews/index.html
    expect layout "the page links iphone/" grep -q 'href="iphone/alpha.dark.png"' previews/index.html
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect layout "the check names the stray image by folder" grep -q "stray image (no scenario): other/stray.png" "$T/check.log"
    rm previews/other/stray.png
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect layout "the check passes without it" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    # A flat gallery of an earlier version is migrated by the next command
    rm -rf previews; mkdir previews
    cp "$T/run/alpha.png" "$T/run/alpha.dark.png" "$T/run/beta.png" "$T/run/beta.dark.png" "$T/run/manifest.json" previews/
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect layout "a flat gallery is migrated" test -f previews/duo-inner/beta.dark.png -a -f previews/iphone/alpha.png -a -f previews/data/manifest.json
    expect layout "the migrated gallery checks" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    expect layout "nothing flat is left" bash -c '! ls previews/*.png previews/manifest.json 2>/dev/null | grep -q .'
    # Resumable: a half-moved folder (the manifest moved, an image still at the top) is finished by the next command
    mv previews/iphone/alpha.png previews/alpha.png
    $PAGE --check > "$T/check.log" 2>&1
    expect layout "a half-moved folder is finished" test -f previews/iphone/alpha.png -a ! -e previews/alpha.png
    # data/coverage.json survives a full import
    echo '{}' > previews/data/coverage.json
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    expect layout "coverage.json survives a full import" test -f previews/data/coverage.json
    cd "$ROOT" || return; rm -rf "$T"
}

preserve() {   # a full import deletes only the PNGs the gallery owns
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:" "beta:duo-inner"
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    echo notes > previews/iphone/keep.txt
    png previews/iphone/stale.png 50
    mkdir -p previews/notes previews/pending
    echo review > previews/notes/review.txt
    png previews/notes/shot.png 50
    png previews/pending/old.png 50; echo '[]' > previews/pending/manifest.json
    $PAGE --import "$T/run" >> "$T/out.log" 2>&1; local status=$?
    expect preserve "the second full import exits zero" [ "$status" = 0 ]
    expect preserve "an unrelated folder survives" test -f previews/notes/review.txt -a -f previews/notes/shot.png
    expect preserve "a nested flat gallery survives" test -f previews/pending/old.png -a -f previews/pending/manifest.json
    expect preserve "a non-PNG in an image folder survives" test -f previews/iphone/keep.txt
    expect preserve "a stale PNG of an owned folder is replaced" test ! -e previews/iphone/stale.png
    expect preserve "the new images are in place" test -f previews/iphone/alpha.png -a -f previews/duo-inner/beta.dark.png
    cd "$ROOT" || return; rm -rf "$T"
}

skipped() {   # a card the pass could not render honestly: in the manifest with its reason, no images, the check accepts only that
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:"
    python3 - "$T/run/manifest.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
manifest.append({"name": "beta", "group": "G", "slug": "beta", "size": "678x466", "points": [678, 466], "scale": 2, "platform": "iphone", "skipped": "the Duo cannot mount it"})
json.dump(manifest, open(path, "w"))
PY
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect skipped "the check passes with the skipped card's pair missing" [ "$status" = 0 ]
    expect skipped "it counts every card" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    expect skipped "the line after CHECK OK names the card and why" bash -c '[ "$(sed -n 2p "$0")" = "beta skipped: the Duo cannot mount it" ] && [ "$(wc -l < "$0")" -eq 2 ]' "$T/check.log"
    expect skipped "the page says why" grep -q "not rendered on this pass: the Duo cannot mount it" previews/index.html
    # Without the flag the same gap fails the check
    python3 - previews/data/manifest.json <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
for entry in manifest:
    entry.pop("skipped", None)
json.dump(manifest, open(path, "w"))
PY
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect skipped "a missing pair without the flag fails" [ "$status" != 0 ]
    expect skipped "and names the missing image" grep -q "missing: iphone/beta.png" "$T/check.log"
    expect skipped "no skipped line once the flag is gone" bash -c '! grep -q "skipped:" "$0"' "$T/check.log"
    cd "$ROOT" || return; rm -rf "$T"
}

partial_counts() {   # a partial import says how many cards it rendered and how many it kept; a full or language one says nothing more
    page_setup
    cd "$TREE" || return
    fake_run "$T/all" "alpha:" "beta:" "gamma:" "delta:"
    flag "$T/all/manifest.json" delta skipped '"the Duo cannot mount it"'
    rm "$T/all/delta.png" "$T/all/delta.dark.png"
    $PAGE --import "$T/all" > "$T/full.log" 2>&1
    expect partial_counts "a full import prints no counts" grep -qx "imported 6 image(s) into previews/" "$T/full.log"
    # The run renders alpha only; its manifest still lists every card
    mkdir -p "$T/one"; cp "$T/all/alpha.png" "$T/all/alpha.dark.png" "$T/all/manifest.json" "$T/one/"
    $PAGE --import "$T/one" --partial > "$T/partial.log" 2>&1; local status=$?
    expect partial_counts "the partial import exits zero" [ "$status" = 0 ]
    expect partial_counts "one rendered, beta and gamma kept, the skipped delta not counted" grep -qx "imported 2 image(s) into previews/: 1 card(s) rendered, 2 kept from earlier imports" "$T/partial.log"
    # A kept card must have an image: with beta's gone, one is kept
    rm previews/iphone/beta.png previews/iphone/beta.dark.png
    $PAGE --import "$T/one" --partial > "$T/partial.log" 2>&1
    expect partial_counts "a card with no image in the gallery is not kept" grep -qx "imported 2 image(s) into previews/: 1 card(s) rendered, 1 kept from earlier imports" "$T/partial.log"
    $PAGE --import "$T/all" > "$T/full.log" 2>&1
    expect partial_counts "a second full import prints no counts" grep -qx "imported 6 image(s) into previews/" "$T/full.log"
    mkdir -p "$T/fr"; cp "$T/all/alpha.png" "$T/all/manifest.json" "$T/fr/"
    $PAGE --import "$T/fr" --lang fr > "$T/lang.log" 2>&1
    expect partial_counts "a language import prints no such suffix" bash -c '! grep -q "kept from earlier imports" "$0"' "$T/lang.log"
    cd "$ROOT" || return; rm -rf "$T"
}

partial_drops_deleted() {   # a partial import removes the images of scenarios its manifest no longer has, nothing else
    page_setup
    cd "$TREE" || return
    fake_run "$T/all" "alpha:" "beta:" "gamma:" "delta:duo-inner"
    $PAGE --import "$T/all" > "$T/full.log" 2>&1
    mkdir -p previews/iphone/fr; cp "$T/all/beta.png" previews/iphone/fr/
    cp "$T/all/alpha.png" previews/iphone/notes.png
    # The run renders alpha only; beta and delta were deleted from the scenarios
    mkdir -p "$T/one"; cp "$T/all/alpha.png" "$T/all/alpha.dark.png" "$T/one/"
    python3 -c 'import json, sys; m = json.load(open(sys.argv[1])); json.dump([e for e in m if e["slug"] not in ("beta", "delta")], open(sys.argv[2], "w"))' \
        "$T/all/manifest.json" "$T/one/manifest.json"
    $PAGE --import "$T/one" --partial > "$T/partial.log" 2>&1; local status=$?
    expect partial_drops_deleted "exits zero" [ "$status" = 0 ]
    expect partial_drops_deleted "the deleted card's images are gone" bash -c '[ ! -e previews/iphone/beta.png ] && [ ! -e previews/iphone/beta.dark.png ]'
    expect partial_drops_deleted "also in another platform folder" bash -c '[ ! -e previews/duo-inner/delta.png ] && [ ! -e previews/duo-inner/delta.dark.png ]'
    expect partial_drops_deleted "says how many it removed" grep -qx "removed 4 image(s) of scenarios the manifest no longer has" "$T/partial.log"
    expect partial_drops_deleted "a card the manifest still has is kept" bash -c '[ -e previews/iphone/gamma.png ] && [ -e previews/iphone/gamma.dark.png ]'
    expect partial_drops_deleted "the rendered card is there" test -e previews/iphone/alpha.dark.png
    expect partial_drops_deleted "a language folder is left alone" test -e previews/iphone/fr/beta.png
    expect partial_drops_deleted "a file no manifest named is left alone" test -e previews/iphone/notes.png
    $PAGE --import "$T/one" --partial > "$T/partial.log" 2>&1
    expect partial_drops_deleted "nothing left to remove: no such line" bash -c '! grep -q "^removed" "$0"' "$T/partial.log"
    cd "$ROOT" || return; rm -rf "$T"
}

partial_check() {   # --check --only PATTERN [--platform P]: judges only the run's scenarios, so a fresh gallery passes
    page_setup
    cd "$TREE" || return
    fake_run "$T/all" "alpha-one:" "beta:" "gamma:duo-inner" "alpha-wide:duo-inner"
    # A fresh worktree: the run rendered alpha-one and alpha-wide only, its manifest lists every card
    mkdir -p "$T/one"; cp "$T/all/alpha-"* "$T/all/manifest.json" "$T/one/"
    $PAGE --import "$T/one" --partial > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect partial_check "the full check fails on the cards never rendered" [ "$status" != 0 ]
    expect partial_check "and names them" grep -q "missing: iphone/beta.png" "$T/check.log"
    $PAGE --check --only alpha > "$T/check.log" 2>&1; status=$?
    expect partial_check "the partial check passes" [ "$status" = 0 ]
    expect partial_check "it prints the partial line with the count of its cards" grep -qx "CHECK OK \[en\] (partial): 2 cards, light and dark complete and correctly lit" "$T/check.log"
    $PAGE --check --only " Alpha-One , zzz" > "$T/check.log" 2>&1; status=$?
    expect partial_check "the pattern matches as the snapshot test does (comma-separated, trimmed, any case)" grep -qx "CHECK OK \[en\] (partial): 1 cards, light and dark complete and correctly lit" "$T/check.log"
    $PAGE --check --only alpha --platform duo-inner > "$T/check.log" 2>&1; status=$?
    expect partial_check "--platform narrows it to one platform" grep -qx "CHECK OK \[en\] (partial): 1 cards, light and dark complete and correctly lit" "$T/check.log"
    $PAGE --check --platform duo-inner > "$T/check.log" 2>&1; status=$?
    expect partial_check "--platform alone judges that platform, gamma missing" grep -q "missing: duo-inner/gamma.png" "$T/check.log"
    expect partial_check "and only it" bash -c '! grep -q "iphone/" "$0"' "$T/check.log"
    $PAGE --check --only zzz > "$T/check.log" 2>&1; status=$?
    expect partial_check "a pattern that matches nothing fails" [ "$status" != 0 ]
    expect partial_check "and says so" grep -q "no scenario matches zzz" "$T/check.log"
    # Every rule still applies to the selected cards
    cp previews/iphone/alpha-one.png previews/iphone/alpha-one.dark.png
    $PAGE --check --only alpha-one > "$T/check.log" 2>&1; status=$?
    expect partial_check "a selected card is still judged (dark identical to light)" grep -q "dark identical to light: alpha-one" "$T/check.log"
    expect partial_check "and fails" [ "$status" != 0 ]
    expect partial_check "a failed partial check says partial" grep -q "^CHECK FAILED \[en\] (partial)" "$T/check.log"
    cp "$T/all/alpha-one.dark.png" previews/iphone/
    # A selected card's stray image (an image of a skipped card) is reported; another card's is not judged
    flag previews/data/manifest.json alpha-one skipped '"the Duo cannot mount it"'
    $PAGE --check --only alpha-one > "$T/check.log" 2>&1; status=$?
    expect partial_check "an image of a selected skipped card is stray" grep -q "stray image (no scenario): iphone/alpha-one.png" "$T/check.log"
    flag previews/data/manifest.json alpha-one skipped ''
    png previews/iphone/beta.png 20
    $PAGE --check --only alpha > "$T/check.log" 2>&1; status=$?
    expect partial_check "an unselected card's bad image is not judged" [ "$status" = 0 ]
    # The scenario file is always read
    printf '%s\n' '    AnyView(Text("x").preferredColorScheme(.dark))' >> BChessGalleryTests/GalleryScenarios.swift
    $PAGE --check --only alpha > "$T/check.log" 2>&1; status=$?
    expect partial_check "a forced appearance in the scenario file fails a partial check too" grep -q "forced appearance or locale: GalleryScenarios.swift" "$T/check.log"
    $PAGE --only alpha > "$T/check.log" 2>&1; status=$?
    expect partial_check "--only without --check is refused" [ "$status" = 2 ]
    cd "$ROOT" || return; rm -rf "$T"
}

flag() {   # $1 = manifest, $2 = slug, $3 = key, $4 = JSON value (empty: remove the key)
    python3 - "$@" <<'PY'
import json, sys
path, slug, key, value = sys.argv[1:5]
manifest = json.load(open(path))
for entry in manifest:
    if entry["slug"] == slug:
        if value: entry[key] = json.loads(value)
        else: entry.pop(key, None)
json.dump(manifest, open(path, "w"))
PY
}

document_canvas() {   # a card dark in both appearances by design: the pair is judged, not each image
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:" "canvas:"
    png "$T/run/canvas.png" 60; png "$T/run/canvas.dark.png" 20
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect document_canvas "without the flag a dark light image fails" [ "$status" != 0 ]
    expect document_canvas "and is named" grep -q "dark render in the light slot: iphone/canvas.png" "$T/check.log"
    flag previews/data/manifest.json canvas documentCanvas true
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect document_canvas "with the flag the darker-in-dark pair passes" [ "$status" = 0 ]
    expect document_canvas "it counts every card" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    png previews/iphone/canvas.dark.png 60
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect document_canvas "a dark image as light as the light one fails" [ "$status" != 0 ]
    expect document_canvas "and the pair is named" grep -q "document canvas not darker in dark: iphone/canvas (luminance" "$T/check.log"
    png previews/iphone/canvas.dark.png 52   # 8 levels apart: 0.03, under the 0.05 the pair needs
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect document_canvas "a pair less than 0.05 apart fails" grep -q "document canvas not darker in dark" "$T/check.log"
    cd "$ROOT" || return; rm -rf "$T"
}

imagery() {   # full-bleed imagery that does not darken: the luminance rules are waived, the byte-identical rule is not
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:" "map:"
    png "$T/run/map.png" 102; png "$T/run/map.dark.png" 101
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect imagery "without the flag a map as dark in light as in dark fails" [ "$status" != 0 ]
    expect imagery "and is named" grep -q "dark render in the light slot: iphone/map.png" "$T/check.log"
    flag previews/data/manifest.json map imagery true
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect imagery "with the flag the pair passes" [ "$status" = 0 ]
    expect imagery "it counts every card" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    cp previews/iphone/map.png previews/iphone/map.dark.png
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect imagery "a dark image byte-identical to the light one still fails" grep -q "dark identical to light: map" "$T/check.log"
    cd "$ROOT" || return; rm -rf "$T"
}

render_scale() {   # an image not at its entry's points x scale fails; the scale is read, never guessed from flags or folders
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:" "ipad-inner:ipad"
    flag "$T/run/manifest.json" alpha points '[6,6]'
    flag "$T/run/manifest.json" alpha scale 3   # a 6x6 pt card captured at 3x: 18 x 18 px
    png "$T/run/alpha.png" 240 "" 18 18; png "$T/run/alpha.dark.png" 20 "" 18 18
    flag "$T/run/manifest.json" ipad-inner points '[4,4]'   # a Duo inner pose on the iPad pass: platform ipad, 12 x 12 px at 3x
    flag "$T/run/manifest.json" ipad-inner scale 3
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect render_scale "a 6x6 pt card at scale 3 with 18x18 images passes, and an inner pose with no duoInner flag" [ "$status" = 0 ]
    expect render_scale "it counts every card" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    png previews/iphone/alpha.dark.png 20 "" 18 18
    flag previews/data/manifest.json alpha scale 2   # now a 6x6 pt card at 2x with an 18x18 dark image
    png previews/iphone/alpha.png 240 "" 12 12
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect render_scale "a light/dark pair of different sizes fails" [ "$status" != 0 ]
    expect render_scale "the dark image, its size, the points and the scale are named" grep -q "wrong render scale: iphone/alpha.dark.png is 18x18 px, not 6x6 pt at 2x (12x12)" "$T/check.log"
    png previews/iphone/alpha.dark.png 20
    png previews/ipad/ipad-inner.png 240 "" 8 8   # a Duo inner pose at 2x
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect render_scale "a Duo inner pose at 2x fails" grep -q "wrong render scale: ipad/ipad-inner.png is 8x8 px, not 4x4 pt at 3x (12x12)" "$T/check.log"
    fake_run "$T/duo" "alpha:"   # entries at scale 2 and 12x12 px, imported as the Duo gallery: no folder-name guess
    PREVIEW_GALLERY_OUT=previews/duo $PAGE --import "$T/duo" > "$T/out.log" 2>&1
    PREVIEW_GALLERY_OUT=previews/duo $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect render_scale "the previews/duo folder name forces no scale" [ "$status" = 0 ]
    cd "$ROOT" || return; rm -rf "$T"
}

render_size_missing() {   # an entry without a valid points and scale fails the check, named, skipped cards too
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:" "beta:"
    python3 - "$T/run/manifest.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
manifest.append({"name": "gamma", "group": "G", "slug": "gamma", "size": "6x6", "platform": "iphone", "skipped": "no pair"})
json.dump(manifest, open(path, "w"))
PY
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect render_size_missing "an entry without points and scale (a skipped one) fails" [ "$status" != 0 ]
    expect render_size_missing "and is named" grep -q "no render size in the manifest (points, scale): iphone/gamma" "$T/check.log"
    flag previews/data/manifest.json gamma points '[6,6]'; flag previews/data/manifest.json gamma scale 2
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect render_size_missing "with points and scale the skipped entry passes" grep -q "CHECK OK \[en\]: 3 cards" "$T/check.log"
    local key bad
    for case in 'points|' 'scale|' 'scale|true' 'scale|0' 'scale|-2' 'scale|NaN' 'scale|Infinity' 'scale|"2"' 'points|[6]' 'points|[6, 0]' 'points|[-6, 6]' \
                'points|[true, 6]' 'points|[6, NaN]' 'points|[1e309, 6]' 'points|[6, 6, 6]' 'points|"6x6"' 'points|null'; do
        key="${case%%|*}"; bad="${case#*|}"
        flag previews/data/manifest.json alpha "$key" "$bad"
        $PAGE --check > "$T/check.log" 2>&1; status=$?
        expect render_size_missing "$key ${bad:-removed} fails" [ "$status" != 0 ]
        expect render_size_missing "$key ${bad:-removed} is named" grep -q "no render size in the manifest (points, scale): iphone/alpha" "$T/check.log"
        flag previews/data/manifest.json alpha points '[6,6]'; flag previews/data/manifest.json alpha scale 2
    done
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect render_size_missing "restored, the check is green" grep -q "CHECK OK \[en\]: 3 cards" "$T/check.log"
    cd "$ROOT" || return; rm -rf "$T"
}

mac_fraction() {   # the Mac window is not whole points: 45.25 x 2 = 90.5 px rounds half away from zero, to 91 (not Python's 90)
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "doc:mac"
    flag "$T/run/manifest.json" doc points '[45.25,38]'
    png "$T/run/doc.png" 240 "" 91 76; png "$T/run/doc.dark.png" 20 "" 91 76
    export PREVIEW_GALLERY_OUT=previews/mac
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect mac_fraction "45.25 x 2 pt at 91 px passes" [ "$status" = 0 ]
    png previews/mac/mac/doc.png 240 "" 90 76; png previews/mac/mac/doc.dark.png 20 "" 90 76
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect mac_fraction "at 90 px it fails" [ "$status" != 0 ]
    expect mac_fraction "and names the expected 91" grep -q "wrong render scale: mac/doc.png is 90x76 px, not 45.25x38 pt at 2x (91x76)" "$T/check.log"
    flag previews/mac/data/manifest.json doc points '[45.5,38]'
    png previews/mac/mac/doc.png 240 "" 91 76; png previews/mac/mac/doc.dark.png 20 "" 91 76
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect mac_fraction "45.5 x 2 pt at 91 px passes" [ "$status" = 0 ]
    # 0.49999999999999994 x 1 is just under half: Swift's .rounded() gives 0, floor(v + 0.5) would give 1
    flag previews/mac/data/manifest.json doc points '[0.49999999999999994,38]'; flag previews/mac/data/manifest.json doc scale 1
    png previews/mac/mac/doc.png 240 "" 1 38; png previews/mac/mac/doc.dark.png 20 "" 1 38
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect mac_fraction "a hair under half a pixel rounds down: 1 px fails" [ "$status" != 0 ]
    expect mac_fraction "and names the expected 0" grep -q "(0x38)" "$T/check.log"
    unset PREVIEW_GALLERY_OUT
    cd "$ROOT" || return; rm -rf "$T"
}

coverage_views() {   # --coverage-views lists the view types no scenario names, prints only; --coverage needs a bundle
    page_setup
    mkdir -p "$TREE/Shared"
    printf 'import SwiftUI\nstruct Lonely: View {\n}\n' > "$TREE/Shared/Lonely.swift"
    cd "$TREE" || return
    fake_run "$T/run" "alpha:"
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --coverage-views > "$T/cov.log" 2>&1; local status=$?
    expect coverage_views "--coverage-views exits zero" [ "$status" = 0 ]
    expect coverage_views "it names the view no scenario shows" grep -q "^  Lonely$" "$T/cov.log"
    expect coverage_views "it writes no coverage.json" test ! -e previews/data/coverage.json
    $PAGE --coverage > "$T/cov.log" 2>&1; status=$?
    expect coverage_views "--coverage without a bundle exits 2" [ "$status" = 2 ]
    cd "$ROOT" || return; rm -rf "$T"
}

coverage_stub() {   # a stub xcrun first on PATH: `xccov view --report --json <bundle>` answers per $STUB_XCCOV (ok | nobundle | fail)
    mkdir -p "$T/bin"
    cat > "$T/bin/xcrun" <<STUB
#!/bin/bash
[ "\$1 \$2 \$3 \$4 \$5" = "xccov view --report --json $T/app.xcresult" ] || exit 99
case "\${STUB_XCCOV:-ok}" in
    fail) echo "Error: not a result bundle" >&2; exit 1 ;;
    nobundle) echo '{"targets":[{"name":"BChessTests.xctest","coveredLines":5,"executableLines":10,"files":[]}]}' ;;
    *) cat <<JSON
{"targets":[
 {"name":"BChessTests.xctest","coveredLines":5,"executableLines":10,"files":[]},
 {"name":"BChess.app","coveredLines":60,"executableLines":90,"files":[
  {"path":"$TREE/Shared/Board.swift","coveredLines":40,"executableLines":50},
  {"path":"$TREE/Shared/Empty.swift","coveredLines":0,"executableLines":0},
  {"path":"$TREE/Shared/Game.swift","coveredLines":20,"executableLines":40}]}]}
JSON
    ;;
esac
STUB
    chmod +x "$T/bin/xcrun"
    export PATH="$T/bin:$ORIG_PATH"
}

coverage_app() {   # --coverage XCRESULT: the app target's totals and files in data/coverage.json and on the page
    page_setup
    coverage_stub
    cd "$TREE" || return
    fake_run "$T/run" "alpha:"
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    mkdir "$T/app.xcresult"; touch -t 202611131015 "$T/app.xcresult"
    $PAGE --coverage "$T/app.xcresult" > "$T/cov.log" 2>&1; local status=$?
    local json=previews/data/coverage.json
    expect coverage_app "exits zero" [ "$status" = 0 ]
    expect coverage_app "totals are the app target's" python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(not (d["covered"], d["executable"]) == (60, 90))' "$json"
    expect coverage_app "files least covered first, paths relative" python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(not [f["path"] for f in d["files"]] == ["Shared/Game.swift", "Shared/Board.swift", "Shared/Empty.swift"])' "$json"
    expect coverage_app "measured is the bundle date" python3 -c 'import json,sys; sys.exit(not json.load(open(sys.argv[1]))["measured"] == "2026-11-13 10:15")' "$json"
    expect coverage_app "the page has the section" grep -q 'id="coverage"' previews/index.html
    expect coverage_app "the page shows the percent" grep -q "66.7%" previews/index.html
    expect coverage_app "the page has a nav link" grep -q 'href="#coverage"' previews/index.html
    expect coverage_app "the page shows the bundle date" grep -q "2026-11-13 10:15" previews/index.html
    expect coverage_app "file rows: path, count, percent, least covered first" python3 -c 'import re,sys
h=open(sys.argv[1]).read()
rows=["Shared/Game.swift</td><td>20/40</td><td>50.0%", "Shared/Board.swift</td><td>40/50</td><td>80.0%", "Shared/Empty.swift</td><td>0/0</td>"]
pos=[h.find(r) for r in rows]
sys.exit(not (min(pos) >= 0 and pos == sorted(pos)))' previews/index.html
    expect coverage_app "no scratch path leaks into the page" bash -c '! grep -q "$0" previews/index.html' "$TREE"
    cp "$json" "$T/before.json"
    STUB_XCCOV=nobundle $PAGE --coverage "$T/app.xcresult" > "$T/cov.log" 2>&1; status=$?
    expect coverage_app "no BChess.app target: exit 2" [ "$status" = 2 ]
    expect coverage_app "a message on stderr" grep -q "BChess.app" "$T/cov.log"
    expect coverage_app "coverage.json unchanged (no target)" cmp -s "$json" "$T/before.json"
    STUB_XCCOV=fail $PAGE --coverage "$T/app.xcresult" > "$T/cov.log" 2>&1; status=$?
    expect coverage_app "xccov failing: exit 2" [ "$status" = 2 ]
    expect coverage_app "the message names the bundle" grep -q "app.xcresult" "$T/cov.log"
    expect coverage_app "coverage.json unchanged (xccov failed)" cmp -s "$json" "$T/before.json"
    echo '{"views": 3, "notRendered": []}' > "$json"
    $PAGE --check > "$T/check.log" 2>&1
    expect coverage_app "an old-shape file adds no section" bash -c '! grep -q "id=\"coverage\"" previews/index.html'
    expect coverage_app "and no nav link" bash -c '! grep -q "href=\"#coverage\"" previews/index.html'
    cp "$T/before.json" "$json"
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1
    expect coverage_app "a later full import keeps the section" grep -q 'id="coverage"' previews/index.html
    cd "$ROOT" || return; rm -rf "$T"
}

draws_nothing() {   # a blank image (one colour everywhere) fails unless the scenario draws nothing by design
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:" "empty:"
    png "$T/run/empty.png" 240 blank; png "$T/run/empty.dark.png" 20 blank
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect draws_nothing "a blank render fails" [ "$status" != 0 ]
    expect draws_nothing "both blank images are named" grep -q "blank render (one colour everywhere): iphone/empty.png" "$T/check.log"
    expect draws_nothing "the dark one too" grep -q "blank render (one colour everywhere): iphone/empty.dark.png" "$T/check.log"
    expect draws_nothing "a rendered card is not" bash -c '! grep -q "blank render.*alpha" "$0"' "$T/check.log"
    flag previews/data/manifest.json empty drawsNothing true
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect draws_nothing "with the flag the blank pair passes" [ "$status" = 0 ]
    expect draws_nothing "it counts every card" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    cd "$ROOT" || return; rm -rf "$T"
}

forced_appearance() {   # .preferredColorScheme or \.locale in the scenario file fails the check; a // comment does not
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:"
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    local file=BChessGalleryTests/GalleryScenarios.swift lines
    lines=$(wc -l < "$file" | tr -d ' ')
    printf '%s\n' '// never .preferredColorScheme(.dark) nor .environment(\.locale, Locale(identifier: "fr")) here' >> "$file"
    $PAGE --check > "$T/check.log" 2>&1; local status=$?
    expect forced_appearance "a comment naming them passes" [ "$status" = 0 ]
    printf '%s\n' '    AnyView(Text("x").preferredColorScheme(.dark))' >> "$file"
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect forced_appearance "a forced appearance fails" [ "$status" != 0 ]
    expect forced_appearance "with its line" grep -q "forced appearance or locale: GalleryScenarios.swift:$((lines + 2))" "$T/check.log"
    printf '%s\n' '    AnyView(Text("x").environment(\.locale, Locale(identifier: "fr")))' >> "$file"
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect forced_appearance "a forced locale fails too" grep -q "forced appearance or locale: GalleryScenarios.swift:$((lines + 3))" "$T/check.log"
    printf '%s\n' '    AnyView(Text("x").environment(\.locale, Locale(identifier: "en_US")))   // gallery: allowed, a 12-hour clock' >> "$file"
    printf '%s\n' '    AnyView(Text("x").preferredColorScheme(.dark))   // gallery: allowed, never for an appearance' >> "$file"
    $PAGE --check > "$T/check.log" 2>&1
    expect forced_appearance "a locale on a gallery: allowed line passes" bash -c '! grep -q "GalleryScenarios.swift:$1\$" "$0"' "$T/check.log" "$((lines + 4))"
    expect forced_appearance "an appearance on such a line still fails" grep -q "forced appearance or locale: GalleryScenarios.swift:$((lines + 5))" "$T/check.log"
    cd "$ROOT" || return; rm -rf "$T"
}

coexist() {   # iPhone import, Duo import under previews/duo, iPhone import again: both galleries intact
    page_setup
    cd "$TREE" || return
    fake_run "$T/phone" "alpha:" "beta:duo-inner"
    FAKE_DUO_PASS=1 fake_run "$T/duo" "alpha:" "gamma:duo-inner"
    $PAGE --import "$T/phone" > "$T/out.log" 2>&1
    PREVIEW_GALLERY_OUT=previews/duo $PAGE --import "$T/duo" >> "$T/out.log" 2>&1
    expect coexist "both pages exist" test -f previews/index.html -a -f previews/duo/index.html
    $PAGE --import "$T/phone" >> "$T/out.log" 2>&1; local status=$?
    expect coexist "a second full iPhone import exits zero" [ "$status" = 0 ]
    expect coexist "both pages still exist" test -f previews/index.html -a -f previews/duo/index.html
    expect coexist "the Duo images are intact" test -f previews/duo/duo-inner/gamma.png -a -f previews/duo/iphone/alpha.dark.png
    expect coexist "the Duo manifest is intact" grep -q gamma previews/duo/data/manifest.json
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect coexist "the iPhone check does not count the Duo images as stray" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    PREVIEW_GALLERY_OUT=previews/duo $PAGE --check > "$T/check.log" 2>&1
    expect coexist "the Duo check passes on its own" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    cd "$ROOT" || return; rm -rf "$T"
}

# --- the Mac pass: scripts/snapshot-mac.sh, the hosted test's files as base64 lines on stdout ---

MAC_SELECTOR="-only-testing:BChessMacGalleryTests/MacGallerySuites/MacSnapshotGalleryTests"

lang_import() {   # --import DIR --lang fr: the run's PNGs into <platform>/fr/, nothing else touched
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "alpha:" "beta:duo-inner"
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    cp previews/data/manifest.json "$T/manifest.before"; cp previews/index.html "$T/index.before"
    fake_run "$T/fr" "alpha:" "beta:duo-inner"
    # Distinct bytes per language: an import that overwrote the English images (or wrote French over them) would show
    png "$T/fr/alpha.png" 200; png "$T/fr/alpha.dark.png" 60; png "$T/fr/beta.png" 210; png "$T/fr/beta.dark.png" 50
    cp previews/iphone/alpha.png "$T/alpha.en.png"; cp previews/iphone/alpha.dark.png "$T/alpha.en.dark.png"; cp previews/duo-inner/beta.png "$T/beta.en.png"
    echo '[{"name":"alpha","group":"G","slug":"alpha","size":"402x874","points":[402,874],"scale":2},{"name":"beta","group":"G","slug":"beta","size":"402x874","points":[402,874],"scale":3,"platform":"duo-inner"}]' > "$T/fr/manifest.json"
    $PAGE --import "$T/fr" --lang fr > "$T/lang.log" 2>&1; local status=$?
    expect lang_import "exits zero" [ "$status" = 0 ]
    expect lang_import "the images are in <platform>/fr/" test -f previews/iphone/fr/alpha.png -a -f previews/iphone/fr/alpha.dark.png -a -f previews/duo-inner/fr/beta.png -a -f previews/duo-inner/fr/beta.dark.png
    expect lang_import "says what it imported, per folder" grep -q "imported 2 image(s) \[fr\] into previews/iphone/fr/" "$T/lang.log"
    expect lang_import "says it for the other platform too" grep -q "imported 2 image(s) \[fr\] into previews/duo-inner/fr/" "$T/lang.log"
    expect lang_import "the manifest is untouched" cmp -s previews/data/manifest.json "$T/manifest.before"
    expect lang_import "the page is untouched" cmp -s previews/index.html "$T/index.before"
    expect lang_import "the English images are byte-identical to before" bash -c 'cmp -s previews/iphone/alpha.png "$0" && cmp -s previews/iphone/alpha.dark.png "$1" && cmp -s previews/duo-inner/beta.png "$2"' "$T/alpha.en.png" "$T/alpha.en.dark.png" "$T/beta.en.png"
    expect lang_import "the French images are the French bytes, not the English ones" bash -c 'cmp -s previews/iphone/fr/alpha.png "$0" && ! cmp -s previews/iphone/fr/alpha.png previews/iphone/alpha.png' "$T/fr/alpha.png"
    expect lang_import "no manifest in the language folder" test ! -e previews/iphone/fr/manifest.json
    $PAGE --check > "$T/check.log" 2>&1
    expect lang_import "the English check ignores the language folder" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    # A full English import keeps the language folders; a second language lands beside the first
    $PAGE --import "$T/run" > "$T/out.log" 2>&1
    expect lang_import "a full English import keeps fr/" test -f previews/iphone/fr/alpha.png -a -f previews/duo-inner/fr/beta.dark.png
    $PAGE --import "$T/fr" --lang de > "$T/lang.log" 2>&1
    expect lang_import "a second language beside the first" test -f previews/iphone/de/alpha.png -a -f previews/iphone/fr/alpha.png
    # A language import needs no gallery of its own: it works before any English import
    rm -rf previews
    $PAGE --import "$T/fr" --lang it > "$T/lang.log" 2>&1; status=$?
    expect lang_import "works without an English gallery" [ "$status" = 0 ]
    expect lang_import "and writes no manifest or page" bash -c '! test -e previews/data/manifest.json && ! test -e previews/index.html'
    # --lang alone, or with a name that is not a code, is refused
    $PAGE --lang fr > "$T/lang.log" 2>&1; status=$?
    expect lang_import "--lang without --import exits 2" [ "$status" = 2 ]
    $PAGE --import "$T/fr" --lang "../x" > "$T/lang.log" 2>&1; status=$?
    expect lang_import "a language that is not a code exits 2" [ "$status" = 2 ]
    cd "$ROOT" || return; rm -rf "$T"
}

mac_setup() {   # the pool stubs (buildlock), a stub xcodebuild that prints files only for the exact selector, the script
    pool_setup
    cat > "$T/bin/xcodebuild" <<'STUB'
#!/bin/bash
echo "xcodebuild $* snapshot=${TEST_RUNNER_BCHESS_MAC_SNAPSHOT:-} only=${TEST_RUNNER_BCHESS_SNAPSHOT_ONLY:-}" >> "$STUB_LOG"
. "$TMPDIR/probe.sh"; probe "xcodebuild $1"
case " $* " in
    *" -only-testing:BChessMacGalleryTests/MacGallerySuites/MacSnapshotGalleryTests "*) ;;
    *) exit 0 ;;
esac
[ -n "${STUB_TEST_BLOCK:-}" ] && { echo $$ > "$TMPDIR/xcb.pid"; exec sleep 60; }
[ "${STUB_TEST_MODE:-ok}" = fail ] && exit 1
if [ "${STUB_MAC_FILES:-}" != none ]; then
    echo "mac-gallery-file alpha.png $(cat "$STUB_PNG_LIGHT")"
    echo "mac-gallery-file alpha.dark.png $(cat "$STUB_PNG_DARK")"
    echo "mac-gallery-file manifest.json $(echo '[{"name":"alpha","group":"G","slug":"alpha","size":"6x6","points":[6,6],"scale":2,"platform":"mac"},{"name":"beta","group":"G","slug":"beta","size":"6x6","points":[6,6],"scale":2,"platform":"mac"}]' | base64 | tr -d '\n')"
fi
echo "gallery: 1 scenario(s)"
[ -n "${STUB_BOUNDARY-x}" ] && printf '%s\n' "${STUB_BOUNDARY-gallery: boundaries settings=0 library=0 network=0}"
exit 0
STUB
    chmod +x "$T/bin/xcodebuild"
    png "$T/light.png" 240; png "$T/dark.png" 20
    base64 < "$T/light.png" | tr -d '\n' > "$T/light.b64"; base64 < "$T/dark.png" | tr -d '\n' > "$T/dark.b64"
    export STUB_PNG_LIGHT="$T/light.b64" STUB_PNG_DARK="$T/dark.b64"
    unset STUB_MAC_FILES
    cp "$SCRIPT_MAC" "$TREE/scripts/snapshot-mac.sh"
    cp "$ROOT/scripts/languages.sh" "$ROOT/scripts/gallery-common.sh" "$TREE/scripts/"
    # The page script records what it was given and where it was told to write
    cat > "$TREE/scripts/preview-gallery.py" <<'STUB'
import os, sys
with open(os.environ['TMPDIR'] + '/pg.log', 'a') as handle:
    handle.write(' '.join(sys.argv[1:]) + '\n')
if '--import' in sys.argv:
    source = sys.argv[sys.argv.index('--import') + 1]
    with open(os.environ['TMPDIR'] + '/imported.txt', 'w') as handle:
        handle.write(os.environ.get('PREVIEW_GALLERY_OUT', '') + ' ' + ' '.join(sorted(os.listdir(source))) + '\n')
    out = os.environ.get('PREVIEW_GALLERY_OUT', 'previews')
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, 'index.html'), 'w').close()
    sys.exit(0)
print('CHECK OK [en]: 2 cards')
STUB
}
mac() { "$TREE/scripts/snapshot-mac.sh" "$@" > "$T/out.log" 2>&1; }

mac_run() {
    mac_setup
    mac --no-open; local status=$?
    expect mac_run "exits zero" [ "$status" = 0 ]
    expect mac_run "reached CHECK OK" grep -q "CHECK OK" "$T/out.log"
    expect mac_run "ran the snapshot test of the nested suite" called "xcodebuild test .*-scheme BChess (macOS) .*$MAC_SELECTOR "
    expect mac_run "on the Mac, no parallel testing" called "-destination platform=macOS .*-parallel-testing-enabled NO"
    expect mac_run "with the render switch on" called "snapshot=1"
    expect mac_run "locked the app's container (no slot) around the DerivedData lock" called "buildlock --folder .*/Library/Containers/ch.arizona-software.BChess --no-slot -- buildlock --folder $T/dd -- xcodebuild test"
    expect mac_run "decoded both images and the manifest, imported under previews/mac" grep -q "^previews/mac alpha.dark.png alpha.png manifest.json$" "$T/imported.txt"
    expect mac_run "the page lands in previews/mac/" test -f "$TREE/previews/mac/index.html"
    expect mac_run "no page in previews/" bash -c '! test -e "$0/previews/index.html"' "$TREE"
    expect mac_run "forwarded the zero boundary line" grep -q -x "  gallery: boundaries settings=0 library=0 network=0" "$T/out.log"
    expect mac_run "no fixed network echo" bash -c '! grep -q "network: none" "$0"' "$T/out.log"
    expect mac_run "prints its timings" grep -q "^timings: build+test .* total " "$T/out.log"
    expect mac_run "kept the Mac awake for its own lifetime" called "caffeinate -dims -w [0-9]"
    expect mac_run "no simulator, no pool" not_called "simctl\|simpool"
}

mac_only() {   # --only reaches the test's environment and the importer as --partial; the cards outside it survive
    mac_setup
    # The real page script over a gallery that already holds beta: the run renders alpha only
    cp "$ROOT/scripts/preview-gallery.py" "$ROOT/scripts/preview-luminance.swift" "$TREE/scripts/"
    mkdir -p "$TREE/BChessGalleryTests"; cp "$ROOT/BChessGalleryTests/GalleryScenarios.swift" "$TREE/BChessGalleryTests/"
    export PATH="$T/bin:$ORIG_PATH"
    mkdir -p "$TREE/previews/mac/mac" "$TREE/previews/mac/data"
    png "$TREE/previews/mac/mac/beta.png" 240; png "$TREE/previews/mac/mac/beta.dark.png" 20
    cp "$T/seed-manifest.json" "$TREE/previews/mac/data/manifest.json" 2> /dev/null || echo '[]' > "$TREE/previews/mac/data/manifest.json"
    mac --only alpha --no-open; local status=$?
    expect mac_only "exits zero" [ "$status" = 0 ]
    expect mac_only "the filter reached the test runner's environment" called "xcodebuild test .*only=alpha$"
    expect mac_only "the card outside the filter survived (partial import)" test -f "$TREE/previews/mac/mac/beta.png" -a -f "$TREE/previews/mac/mac/beta.dark.png"
    expect mac_only "the rendered card is in place" test -f "$TREE/previews/mac/mac/alpha.png" -a -f "$TREE/previews/mac/mac/alpha.dark.png"
    expect mac_only "the manifest lists both" bash -c 'grep -q alpha "$0" && grep -q beta "$0"' "$TREE/previews/mac/data/manifest.json"
    expect mac_only "the partial check judges the rendered card only" grep -q "CHECK OK \\[en\\] (partial): 1 cards" "$T/out.log"
    expect mac_only "the import says one rendered, one kept" grep -q "1 card(s) rendered, 1 kept from earlier imports" "$T/out.log"
    # Without --only the filter is empty and the import is whole: the card that was not rendered is gone
    mac --no-open
    expect mac_only "no --only: an empty filter" called "xcodebuild test .*only=$"
    expect mac_only "no --only: the full check judges every card (beta, not rendered, is missing)" grep -q "missing: mac/beta.png" "$T/out.log"
    expect mac_only "unknown option exits 2" bash -c '"$0/scripts/snapshot-mac.sh" --bogus > /dev/null 2>&1; [ $? = 2 ]' "$TREE"
}

mac_test_fails() {
    mac_setup
    STUB_TEST_MODE=fail mac --no-open; local status=$?
    expect mac_test_fails "exits 1" [ "$status" = 1 ]
    expect mac_test_fails "says the snapshot test failed" grep -q "FAILED: the snapshot test" "$T/out.log"
    expect mac_test_fails "imported nothing" test ! -e "$T/imported.txt"
}

mac_no_file() {   # the test passed but printed no file (a wrong selector would do the same): not a success
    mac_setup
    STUB_MAC_FILES=none mac --no-open; local status=$?
    expect mac_no_file "exits 1" [ "$status" = 1 ]
    expect mac_no_file "says the test printed no file" grep -q "the test printed no file" "$T/out.log"
    expect mac_no_file "imported nothing" test ! -e "$T/imported.txt"
}

layout_mac() {   # the Mac gallery: images in mac/, the page says Mac, each card sized by the recorded window size
    page_setup
    cd "$TREE" || return
    fake_run "$T/run" "doc:mac" "settings:mac"
    python3 - "$T/run/manifest.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
for entry in manifest:
    entry["size"] = "144x90" if entry["slug"] == "doc" else "46x38"   # a tenth of the windows: the same ratios
    entry["points"] = [144, 90] if entry["slug"] == "doc" else [46, 38]
    entry["scale"] = 2
json.dump(manifest, open(path, "w"))
PY
    png "$T/run/doc.png" 240 "" 288 180; png "$T/run/doc.dark.png" 20 "" 288 180   # at 2x
    png "$T/run/settings.png" 240 "" 92 76; png "$T/run/settings.dark.png" 20 "" 92 76
    export PREVIEW_GALLERY_OUT=previews/mac
    $PAGE --import "$T/run" > "$T/out.log" 2>&1; local status=$?
    expect layout_mac "the import exits zero" [ "$status" = 0 ]
    expect layout_mac "the images are in mac/" test -f previews/mac/mac/doc.png -a -f previews/mac/mac/settings.dark.png
    expect layout_mac "the manifest is in data/" test -f previews/mac/data/manifest.json
    expect layout_mac "the page says Mac" grep -q "(Mac)" previews/mac/index.html
    expect layout_mac "the window card is 3.48 times the phone's width" grep -q 'style="--r:3.48"' previews/mac/index.html
    expect layout_mac "the Settings card is 2.63 times" grep -q 'style="--r:2.63"' previews/mac/index.html
    $PAGE --check > "$T/check.log" 2>&1; status=$?
    expect layout_mac "the check passes" grep -q "CHECK OK \[en\]: 2 cards" "$T/check.log"
    unset PREVIEW_GALLERY_OUT
    cd "$ROOT" || return; rm -rf "$T"
}

# --- the gallery lock: one run per repo, held by a holder process that outlives the script's cleanup, never by a child ---

lock_free() { /usr/bin/lockf -k -s -t 0 "$BCHESS_SNAPSHOT_LOCK" true 2> /dev/null; }
lock_held() { ! lock_free; }
wait_for() {   # $1 = seconds, rest = condition: retried every 0.1 s
    local n="$1" i; shift
    for i in $(seq 1 $(( n * 10 ))); do "$@" && return 0; sleep 0.1; done
    "$@"
}
dead_pid() { sh -c 'echo $$'; }
# A process's start time as the script records it (`LC_ALL=C ps -o lstart=`, whitespace normalised)
proc_start() { LC_ALL=C ps -o lstart= -p "$1" 2> /dev/null | tr -s ' \t' ' ' | sed 's/^ //; s/ $//'; }
HOLDER_LINE=""
hold_lock() {   # $1 = seconds, $2 = the recorded note (default: this test's own pid with its real start time, a live
    # holder the script must name); holds the lock like another run
    HOLDER_LINE="${2-pid $$ · /somewhere/else · since $(proc_start $$)}"
    printf '%s\n' "$HOLDER_LINE" > "$BCHESS_SNAPSHOT_LOCK"
    /usr/bin/lockf -k "$BCHESS_SNAPSHOT_LOCK" sleep "$1" > /dev/null 2>&1 &
    HOLDER=$!
    wait_for 5 lock_held
}
drop_lock() { pkill -P "$HOLDER" 2> /dev/null; kill "$HOLDER" 2> /dev/null; wait "$HOLDER" 2> /dev/null; }
probed() { grep -q -- "$1" "$T/probe.log"; }
not_probed() { ! probed "$1"; }
run_script() {   # $1 = gallery|mac, rest = arguments: the script in the background (its pid in $PID), output in out.log
    local which="$1"; shift
    if [ "$which" = mac ]; then "$TREE/scripts/snapshot-mac.sh" "$@" > "$T/out.log" 2>&1 &
    else "$TREE/scripts/snapshot-gallery.sh" "$@" > "$T/out.log" 2>&1 & fi
    PID=$!
}
first_line_is_holder() {   # $1 = the script's pid
    [ "$(head -n 1 "$BCHESS_SNAPSHOT_LOCK")" = "pid $1 · $TREE · since $(sed -n '1s/.* since //p' "$BCHESS_SNAPSHOT_LOCK")" ] \
        && head -n 1 "$BCHESS_SNAPSHOT_LOCK" | grep -q "since [A-Z][a-z][a-z] [A-Z][a-z][a-z] [0-9]\{1,2\} [0-9][0-9]:[0-9][0-9]:[0-9][0-9] [0-9]\{4\}$"
}

lock_times_out() {
    pool_setup
    hold_lock 30
    BCHESS_SNAPSHOT_LOCK_WAIT=1 gallery --no-open; local status=$?
    drop_lock
    expect lock_times_out "exits 75" [ "$status" = 75 ]
    expect lock_times_out "says it waits, quoting the holder" grep -q -F "waiting for another gallery run (up to 1 s): $HOLDER_LINE" "$T/out.log"
    expect lock_times_out "says it gave up, quoting the holder" grep -q -F "another gallery run still holds the lock after 1 s: $HOLDER_LINE" "$T/out.log"
    expect lock_times_out "no simulator leased" not_called "simpool acquire"
    expect lock_times_out "no xcodebuild" not_called xcodebuild
}

lock_holder_unknown() {   # a note that no longer names the holder is never quoted: `holder unknown`
    local dead note n status
    dead="$(dead_pid)"
    for note in "pid $dead · /somewhere/else · since $(proc_start $$)" \
                "pid $$ · /somewhere/else · since Mon Jan 1 00:00:00 2001" \
                "pid $$ junk · /somewhere/else · since $(proc_start $$)" \
                "this is not a note" ""; do
        case "$note" in
            "pid $dead "*) n="ended pid" ;; *2001) n="reused pid, another start time" ;; *junk*) n="malformed pid field" ;;
            "this is"*) n="malformed note" ;; *) n="no note" ;;
        esac
        pool_setup
        hold_lock 30 "$note"
        BCHESS_SNAPSHOT_LOCK_WAIT=1 gallery --no-open; status=$?
        drop_lock
        expect "lock_holder_unknown[$n]" "exits 75" [ "$status" = 75 ]
        expect "lock_holder_unknown[$n]" "waits for an unknown holder" grep -q -F "waiting for another gallery run (up to 1 s): holder unknown" "$T/out.log"
        expect "lock_holder_unknown[$n]" "gives up on an unknown holder" grep -q -F "still holds the lock after 1 s: holder unknown" "$T/out.log"
        if [ -n "$note" ]; then
            expect "lock_holder_unknown[$n]" "the note is never quoted" bash -c '! grep -q -F "$1" "$0"' "$T/out.log" "$note"
        fi
        rm -rf "$T"
    done
}

lock_names_running_holder() {   # a running script's own note validates: a second run names it
    pool_setup
    STUB_TEST_BLOCK=1 run_script gallery --no-open
    local pid=$PID status
    wait_for 10 test -s "$T/xcb.pid"
    BCHESS_SNAPSHOT_LOCK_WAIT=1 "$TREE/scripts/snapshot-gallery.sh" --no-open > "$T/second.log" 2>&1; status=$?
    kill -TERM "$pid"; wait "$pid" 2> /dev/null
    expect lock_names_running_holder "the second run exits 75" [ "$status" = 75 ]
    expect lock_names_running_holder "it names the first run's pid, checkout and start time" \
        grep -q -F "still holds the lock after 1 s: pid $pid · $TREE · since " "$T/second.log"
}

lock_times_out_fallback() {
    setup Shutdown
    hold_lock 30
    BCHESS_SNAPSHOT_LOCK_WAIT=1 gallery --no-open; local status=$?
    drop_lock
    expect lock_times_out_fallback "exits 75" [ "$status" = 75 ]
    expect lock_times_out_fallback "no simctl call at all (no listing, no create, no boot)" not_called simctl
    expect lock_times_out_fallback "no xcodebuild" not_called xcodebuild
    expect lock_times_out_fallback "no marker written" bash -c '! ls "$0"/bchess-snapshot-gallery.*.booted >/dev/null 2>&1' "$T"
}

lock_times_out_caller_simulator() {   # a caller that holds a simulator never waits
    pool_setup
    hold_lock 30
    SECONDS=0
    SIMULATOR_UDID="99999999-0000-0000-0000-000000000000" BCHESS_SNAPSHOT_LOCK_WAIT=30 gallery --no-open; local status=$?
    local took=$SECONDS
    drop_lock
    expect lock_times_out_caller_simulator "exits 75" [ "$status" = 75 ]
    expect lock_times_out_caller_simulator "within 2 s" [ "$took" -le 2 ]
    expect lock_times_out_caller_simulator "says it is not waiting" grep -q "(not waiting: the caller holds a simulator)" "$T/out.log"
    expect lock_times_out_caller_simulator "no xcodebuild" not_called xcodebuild
}

lock_times_out_mac() {
    mac_setup
    hold_lock 30
    BCHESS_SNAPSHOT_LOCK_WAIT=1 mac --no-open; local status=$?
    drop_lock
    expect lock_times_out_mac "exits 75" [ "$status" = 75 ]
    expect lock_times_out_mac "quotes the holder" grep -q -F "another gallery run still holds the lock after 1 s: $HOLDER_LINE" "$T/out.log"
    expect lock_times_out_mac "no xcodebuild" not_called xcodebuild
    expect lock_times_out_mac "nothing imported" test ! -e "$T/imported.txt"
}

lock_waits_then_runs() {
    pool_setup
    hold_lock 1
    BCHESS_SNAPSHOT_LOCK_WAIT=10 gallery --no-open; local status=$?
    drop_lock
    expect lock_waits_then_runs "exits zero" [ "$status" = 0 ]
    expect lock_waits_then_runs "said it waits" grep -q "waiting for another gallery run (up to 10 s)" "$T/out.log"
    expect lock_waits_then_runs "reached CHECK OK" grep -q "CHECK OK" "$T/out.log"
    mac_setup
    hold_lock 1
    BCHESS_SNAPSHOT_LOCK_WAIT=10 mac --no-open; status=$?
    drop_lock
    expect lock_waits_then_runs "the Mac script waits too" [ "$status" = 0 ]
    expect lock_waits_then_runs "the Mac script reached CHECK OK" grep -q "CHECK OK" "$T/out.log"
}

lock_held_and_released() {
    local mode status pid
    for mode in pool fallback test_fails mac mac_test_fails; do
        case "$mode" in
            pool) pool_setup ;;
            fallback) setup Shutdown ;;
            test_fails) pool_setup; export STUB_TEST_MODE=fail ;;
            mac) mac_setup ;;
            mac_test_fails) mac_setup; export STUB_TEST_MODE=fail ;;
        esac
        case "$mode" in mac*) run_script mac --no-open ;; *) run_script gallery --no-open ;; esac
        pid=$PID; wait "$pid"; status=$?
        expect "lock_held_and_released[$mode]" "the build and test (or the Mac test) found the lock held" bash -c \
            'grep "^xcodebuild " "$0" | grep -v "lock=held" | grep -q . && exit 1; grep -q "^xcodebuild " "$0"' "$T/probe.log"
        wait_for 2 lock_free
        expect "lock_held_and_released[$mode]" "the lock is free within a second of the script's end" lock_free
        expect "lock_held_and_released[$mode]" "the file's first line names the script, the tree and the time" first_line_is_holder "$pid"
        case "$mode" in *fails) expect "lock_held_and_released[$mode]" "the run failed" [ "$status" != 0 ] ;; *) expect "lock_held_and_released[$mode]" "the run passed" [ "$status" = 0 ] ;; esac
        rm -rf "$T"
    done
    pool_setup
    run_script gallery --no-open; wait "$PID"
    expect lock_held_and_released "build and test both probed" bash -c '[ "$(grep -c "^xcodebuild .* lock=held" "$0")" = 2 ]' "$T/probe.log"
}

lock_not_inherited() {   # no child of the script holds the lock: the holder process alone does
    local mode
    for mode in pool fallback mac; do
        case "$mode" in pool) pool_setup ;; fallback) setup Shutdown ;; mac) mac_setup ;; esac
        # No --no-open: the stub `open` is probed too
        if [ "$mode" = mac ]; then mac; else gallery; fi
        local n="lock_not_inherited[$mode]"
        expect "$n" "the stub xcodebuild ran for the build and the test (or the Mac test)" probed "^xcodebuild "
        expect "$n" "xcodebuild found the lock held" not_probed "^xcodebuild [a-z-]* .*lock=free$"
        expect "$n" "no child has descriptor 9 open" not_probed "fd9=open"
        expect "$n" "no child has the lock file open" not_probed "lockfile=open"
        if [ "$mode" != fallback ]; then expect "$n" "buildlock was probed" probed "^buildlock fd9=closed lockfile=closed"; fi
        if [ "$mode" = pool ]; then expect "$n" "simpool was probed" probed "^simpool release fd9=closed lockfile=closed"; fi
        if [ "$mode" = fallback ]; then expect "$n" "simctl was probed" probed "^xcrun fd9=closed lockfile=closed"; fi
        expect "$n" "open was probed" probed "^open fd9=closed lockfile=closed"
        rm -rf "$T"
    done
}

holder_has_no_output() {   # a caller reading the script's output through a pipe is never held up by the holder
    pool_setup
    STUB_TEST_BLOCK=1 run_script gallery --no-open
    local pid=$PID holder
    wait_for 10 test -s "$T/xcb.pid"
    holder="$(/usr/sbin/lsof -t "$BCHESS_SNAPSHOT_LOCK" 2> /dev/null | head -n 1)"
    expect holder_has_no_output "a holder process has the lock file open" [ -n "$holder" ]
    expect holder_has_no_output "the holder is not the script" [ "$holder" != "$pid" ]
    expect holder_has_no_output "its stdout and stderr are /dev/null" bash -c \
        '[ "$(/usr/sbin/lsof -a -p "$0" -d 1,2 -Fn | grep "^n" | sort -u)" = "n/dev/null" ]' "$holder"
    kill -TERM "$pid"; wait "$pid" 2> /dev/null
}

holder_survives_group_signal() {   # Ctrl-C reaches the whole process group: the holder is outside it and keeps the lock through the cleanup
    pool_setup
    # Its own session and process group, as a terminal's foreground job, with SIGINT restored
    STUB_TEST_BLOCK=1 python3 -c 'import os, signal, sys; os.setsid(); signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])' \
        "$TREE/scripts/snapshot-gallery.sh" --no-open > "$T/out.log" 2>&1 &
    local pid=$!
    wait_for 10 test -s "$T/xcb.pid"
    kill -INT -- "-$pid"
    wait "$pid"; local status=$?
    expect holder_survives_group_signal "exits 130" [ "$status" = 130 ]
    expect holder_survives_group_signal "released the lease" called "simpool release $POOL_UDID"
    expect holder_survives_group_signal "the lock was held while the cleanup released the lease" probed "^simpool release fd9=closed lockfile=closed lock=held"
    wait_for 2 lock_free
    expect holder_survives_group_signal "the lock is free after the cleanup" lock_free
}

# --- the cleanup always finishes: once it has started it ignores every INT, TERM and HUP; a give-back that hangs is stopped after the grace ---

end_status() {   # $1 = pid: waits for it, within 15 s (then kills it and fails the case), and sets $STATUS
    wait_for 15 bash -c '! kill -0 "$0" 2>/dev/null' "$1" || { echo "FAIL ${CASE:-?}: the script did not end within 15 s"; FAILED=1; kill -KILL "$1" 2>/dev/null; }
    wait "$1"; STATUS=$?
}
# await WHAT SECONDS CONDITION...: a readiness poll that fails the case when the state never shows up
await() {
    local what="$1" n="$2"; shift 2
    wait_for "$n" "$@" || { echo "FAIL ${CASE:-?}: never reached: $what"; FAILED=1; }
}
# send SIGNAL TARGET: a delivery that must reach a live process (a group is "-pid")
send() {
    kill -"$1" -- "$2" 2>/dev/null || { echo "FAIL ${CASE:-?}: could not send $1 to $2"; FAILED=1; }
}
not_running() { [ -s "$1" ] && ! kill -0 "$(cat "$1")" 2>/dev/null; }
out_has() { grep -q -- "$1" "$T/out.log"; }

cleanup_ignores_repeated_signal() {   # a copy of the first TERM during the cleanup's grace loop: the lease is still given back
    CASE=cleanup_ignores_repeated_signal
    pool_setup
    start_signalled shared STUB_TEST_BLOCK=slow STUB_RELEASE_SLOW=1 BCHESS_SNAPSHOT_KILL_GRACE=3
    local pid=$PID
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send TERM "$pid"
    await "dying" 5 test -e "$T/dying"
    send TERM "$pid"
    await "releasing" 5 test -e "$T/releasing"
    expect cleanup_ignores_repeated_signal "the lock is held during the release" lock_held
    end_status "$pid"
    expect cleanup_ignores_repeated_signal "exits 143" [ "$STATUS" = 143 ]
    expect cleanup_ignores_repeated_signal "the lease was given back (the release completed)" called "simpool released $POOL_UDID"
    expect cleanup_ignores_repeated_signal "no \"cleanup stopped\" message" bash -c '! grep -q "cleanup stopped" "$0"' "$T/out.log"
    wait_for 2 lock_free
    expect cleanup_ignores_repeated_signal "the lock is free after the cleanup" lock_free
    no_simctl_lifecycle cleanup_ignores_repeated_signal
}

cleanup_first_signal_wins() {   # INT, then TERM during the cleanup: the run ends with the first one's status
    CASE=cleanup_first_signal_wins
    pool_setup
    start_signalled shared STUB_TEST_BLOCK=slow STUB_RELEASE_SLOW=1 BCHESS_SNAPSHOT_KILL_GRACE=3
    local pid=$PID
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send INT "$pid"
    await "dying" 5 test -e "$T/dying"
    send TERM "$pid"
    end_status "$pid"
    expect cleanup_first_signal_wins "exits 130 (the first signal's), not 143" [ "$STATUS" = 130 ]
    expect cleanup_first_signal_wins "the lease was given back" called "simpool released $POOL_UDID"
}

cleanup_ignores_group_signal() {   # a signal sent to the process group is ignored by the cleanup's own shell and its grace sleeps; the release runs in its own group, out of reach, and completes
    CASE=cleanup_ignores_group_signal
    pool_setup
    start_signalled own STUB_TEST_BLOCK=1 STUB_RELEASE_SLOW=2 BCHESS_SNAPSHOT_KILL_GRACE=5
    local pid=$PID
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send TERM "$pid"
    await "releasing" 5 test -e "$T/releasing"
    send TERM "-$pid"
    end_status "$pid"
    expect cleanup_ignores_group_signal "exits 143" [ "$STATUS" = 143 ]
    expect cleanup_ignores_group_signal "the lease was given back (the release completed)" called "simpool released $POOL_UDID"
    expect cleanup_ignores_group_signal "no \"Could not give simulator\"" bash -c '! grep -q "Could not give simulator" "$0"' "$T/out.log"
}

cleanup_group_signal_in_grace_loop() {   # group signals during the grace loop kill its `sleep 0.1`: the cleanup goes on
    CASE=cleanup_group_signal_in_grace_loop
    pool_setup
    start_signalled own STUB_TEST_BLOCK=slow STUB_RELEASE_SLOW=1 BCHESS_SNAPSHOT_KILL_GRACE=3
    local pid=$PID n
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send HUP "$pid"
    await "dying" 5 test -e "$T/dying"
    for n in 1 2 3; do send HUP "-$pid"; sleep 0.15; done
    end_status "$pid"
    expect cleanup_group_signal_in_grace_loop "exits 129" [ "$STATUS" = 129 ]
    expect cleanup_group_signal_in_grace_loop "the lease was given back (the release completed)" called "simpool released $POOL_UDID"
    expect cleanup_group_signal_in_grace_loop "the stub xcodebuild is gone" not_running "$T/xcb.pid"
}

cleanup_signal_while_lease_is_granted() {   # the lease a signalled `simpool acquire` granted is read and given back
    CASE=cleanup_signal_while_lease_is_granted
    pool_setup
    start_signalled own STUB_ACQUIRE_BLOCK=grant STUB_RELEASE_SLOW=1 BCHESS_SNAPSHOT_KILL_GRACE=3
    local pid=$PID
    await "acquire.pid" 10 test -s "$T/acquire.pid"
    send TERM "$pid"
    await "dying" 5 test -e "$T/dying"
    send TERM "$pid"
    end_status "$pid"
    expect cleanup_signal_while_lease_is_granted "exits 143" [ "$STATUS" = 143 ]
    expect cleanup_signal_while_lease_is_granted "the granted lease was given back" called "simpool released $POOL_UDID"
    expect cleanup_signal_while_lease_is_granted "no build started" not_called xcodebuild
}

cleanup_after_normal_end() {   # a signal during a normal end's cleanup is ignored: the run still ends well
    CASE=cleanup_after_normal_end
    pool_setup
    start_signalled own STUB_RELEASE_SLOW=2 BCHESS_SNAPSHOT_KILL_GRACE=5
    local pid=$PID
    await "releasing" 15 test -e "$T/releasing"
    send TERM "-$pid"
    end_status "$pid"
    expect cleanup_after_normal_end "exits 0" [ "$STATUS" = 0 ]
    expect cleanup_after_normal_end "the lease was given back (the release completed)" called "simpool released $POOL_UDID"
    expect cleanup_after_normal_end "reached CHECK OK" out_has "CHECK OK"
}

# reap PID: ends what a failed case may leave behind (the script's own session, and every process a stub recorded)
reap() {
    local f
    kill -KILL -- "-$1" 2>/dev/null || true
    for f in release.pid shutdown.pid list.pid xcb.pid; do
        [ -s "$T/$f" ] && kill -KILL "$(cat "$T/$f")" 2>/dev/null || true
    done
}

# later_signal CASE FIRST TARGET STATUS: a pool run whose give-back takes 4.5 s; FIRST (a signal, or empty for a run that
# ends by itself) starts the cleanup; 3.2 s into the give-back TERM goes to the pid (TARGET pid) or, right after it, INT to
# the whole process group (TARGET both). The give-back must still complete and the run end with STATUS.
later_signal() {
    local name="$1" first="$2" target="$3" want="$4" pid block=""
    CASE="$name"
    pool_setup
    [ -n "$first" ] && block=STUB_TEST_BLOCK=1
    start_signalled own $block STUB_RELEASE_SLOW=4.5 BCHESS_SNAPSHOT_KILL_GRACE=8
    pid=$PID
    if [ -n "$first" ]; then await "xcb.pid" 10 test -s "$T/xcb.pid"; send "$first" "$pid"; fi
    await "releasing" 15 test -e "$T/releasing"
    sleep 3.2
    send TERM "$pid"
    [ "$target" = both ] && send INT "-$pid"
    end_status "$pid"
    expect "$name" "exits $want" [ "$STATUS" = "$want" ]
    expect "$name" "the lease was given back (the release completed)" called "simpool released $POOL_UDID"
    expect "$name" "no \"cleanup stopped\" message" bash -c '! grep -q "cleanup stopped" "$0"' "$T/out.log"
    expect "$name" "no \"Could not give simulator\"" bash -c '! grep -q "Could not give simulator" "$0"' "$T/out.log"
    wait_for 2 lock_free
    expect "$name" "the lock is free after the cleanup" lock_free
    reap "$pid"
}

cleanup_survives_later_signal() {   # a second TERM 3.2 s into a slow release: the release completes, the run ends 143
    later_signal cleanup_survives_later_signal TERM pid 143
}

cleanup_survives_back_to_back_signals() {   # the later TERM to the pid and an INT to the group at once: the release completes
    later_signal cleanup_survives_back_to_back_signals TERM both 143
}

cleanup_after_normal_end_later_signal() {   # a run that ends by itself, then a TERM 3.2 s into its release: exit 0, the release completes
    later_signal cleanup_after_normal_end_later_signal "" pid 0
    expect cleanup_after_normal_end_later_signal "reached CHECK OK" out_has "CHECK OK"
}

fallback_cleanup_survives_later_signal() {   # INT, then a TERM to the group 3.2 s into a slow shutdown: the shutdown completes
    CASE=fallback_cleanup_survives_later_signal
    setup Shutdown
    start_signalled own STUB_TEST_BLOCK=1 STUB_SHUTDOWN_SLOW=4.5 BCHESS_SNAPSHOT_KILL_GRACE=8
    local pid=$PID
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send INT "$pid"
    await "shutting-down" 10 test -e "$T/shutting-down"
    sleep 3.2
    send TERM "-$pid"
    end_status "$pid"
    expect fallback_cleanup_survives_later_signal "exits 130" [ "$STATUS" = 130 ]
    expect fallback_cleanup_survives_later_signal "the shutdown completed" state_is Shutdown
    expect fallback_cleanup_survives_later_signal "the marker is removed" test ! -e "$MARKER"
    reap "$pid"
}

# hung_release CASE SIGNAL STATUS: a pool run whose release never ends, grace 2. SIGNAL starts the cleanup (empty: the run
# ends by itself). 0.5 s into the release a TERM to the pid, which the cleanup ignores. The grace, not a signal, ends it.
hung_release() {
    local name="$1" sig="$2" want="$3" pid block="" t0
    CASE="$name"
    pool_setup
    [ -n "$sig" ] && block=STUB_TEST_BLOCK=1
    start_signalled own $block STUB_RELEASE_SLOW=hang BCHESS_SNAPSHOT_KILL_GRACE=2
    pid=$PID
    if [ -n "$sig" ]; then await "xcb.pid" 10 test -s "$T/xcb.pid"; send "$sig" "$pid"; fi
    await "releasing" 15 test -e "$T/releasing"
    t0=$SECONDS
    sleep 0.5
    send TERM "$pid"
    end_status "$pid"
    expect "$name" "ended 2 to 5 s after the release began (the grace ended it)" [ $(( SECONDS - t0 )) -ge 2 -a $(( SECONDS - t0 )) -le 5 ]
    expect "$name" "exits $want" [ "$STATUS" = "$want" ]
    expect "$name" "says the give-back took more than 2 s" out_has "giving the simulator back took more than 2 s"
    expect "$name" "says the simulator could not be given back" out_has "Could not give simulator"
    expect "$name" "the stub release is gone" not_running "$T/release.pid"
    wait_for 2 lock_free
    expect "$name" "the lock is free" lock_free
    [ -z "$sig" ] && expect "$name" "reached CHECK OK" out_has "CHECK OK"
    reap "$pid"
}

cleanup_hung_release_killed_after_grace() {   # TERM, then a hung release: ended by the grace, exit 143
    hung_release cleanup_hung_release_killed_after_grace TERM 143
}

cleanup_hung_release_after_normal_end() {   # no signal, a hung release: ended by the grace, exit 1
    hung_release cleanup_hung_release_after_normal_end "" 1
}

cleanup_hung_release_gets_term_first() {   # a give-back with a TERM handler is told to stop before any KILL
    CASE=cleanup_hung_release_gets_term_first
    pool_setup
    start_signalled own STUB_TEST_BLOCK=1 STUB_RELEASE_SLOW=hang-term BCHESS_SNAPSHOT_KILL_GRACE=2
    local pid=$PID t0
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send TERM "$pid"
    await "releasing" 15 test -e "$T/releasing"
    t0=$SECONDS
    end_status "$pid"
    expect cleanup_hung_release_gets_term_first "ended 2 to 4 s after the release began" [ $(( SECONDS - t0 )) -ge 2 -a $(( SECONDS - t0 )) -le 4 ]
    expect cleanup_hung_release_gets_term_first "the give-back received the TERM before any KILL (release.term)" test -e "$T/release.term"
    expect cleanup_hung_release_gets_term_first "exits 143" [ "$STATUS" = 143 ]
    expect cleanup_hung_release_gets_term_first "says the give-back took more than 2 s" out_has "giving the simulator back took more than 2 s"
    expect cleanup_hung_release_gets_term_first "says the simulator could not be given back" out_has "Could not give simulator"
    reap "$pid"
}

fallback_hung_shutdown_killed_after_grace() {   # HUP, then a hung shutdown: ended by the grace, exit 129, marker kept
    CASE=fallback_hung_shutdown_killed_after_grace
    setup Shutdown
    start_signalled own STUB_TEST_BLOCK=1 STUB_SHUTDOWN_SLOW=hang BCHESS_SNAPSHOT_KILL_GRACE=2
    local pid=$PID t0
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send HUP "$pid"
    await "shutting-down" 15 test -e "$T/shutting-down"
    t0=$SECONDS
    end_status "$pid"
    expect fallback_hung_shutdown_killed_after_grace "ended 2 to 5 s after the shutdown began" [ $(( SECONDS - t0 )) -ge 2 -a $(( SECONDS - t0 )) -le 5 ]
    expect fallback_hung_shutdown_killed_after_grace "exits 129" [ "$STATUS" = 129 ]
    expect fallback_hung_shutdown_killed_after_grace "says it could not shut down, keeping the marker" out_has "Could not shut down $UDID; keeping $MARKER"
    expect fallback_hung_shutdown_killed_after_grace "the marker is kept" test -e "$MARKER"
    expect fallback_hung_shutdown_killed_after_grace "the stub shutdown is gone" not_running "$T/shutdown.pid"
    expect fallback_hung_shutdown_killed_after_grace "no simctl call after the stop (the booted listing ran twice, as without the hang)" bash -c \
        '[ "$(grep -c "simctl list devices booted" "$0")" = 2 ]' "$STUB_LOG"
    reap "$pid"
}

fallback_late_child_killed() {   # a shutdown that fails on TERM, then a listing that hangs: both are gone, nothing is left running
    CASE=fallback_late_child_killed
    setup Shutdown
    start_signalled own STUB_TEST_BLOCK=1 STUB_SHUTDOWN_SLOW=term-fail STUB_LIST_HANG=1 BCHESS_SNAPSHOT_KILL_GRACE=2
    local pid=$PID t0
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send TERM "$pid"
    await "shutting-down" 15 test -e "$T/shutting-down"
    t0=$SECONDS
    end_status "$pid"
    expect fallback_late_child_killed "ended 3 to 6 s after the shutdown began" [ $(( SECONDS - t0 )) -ge 3 -a $(( SECONDS - t0 )) -le 6 ]
    expect fallback_late_child_killed "exits 143" [ "$STATUS" = 143 ]
    expect fallback_late_child_killed "the listing started after the TERM (list.pid)" test -s "$T/list.pid"
    expect fallback_late_child_killed "the late listing is gone" not_running "$T/list.pid"
    expect fallback_late_child_killed "the stub shutdown is gone" not_running "$T/shutdown.pid"
    expect fallback_late_child_killed "says it could not shut down, keeping the marker" out_has "Could not shut down $UDID; keeping $MARKER"
    expect fallback_late_child_killed "the marker is kept" test -e "$MARKER"
    reap "$pid"
}

cleanup_failed_release_keeps_signal_status() {   # a failed give-back never hides the signal: 130, 143, 129; 1 without a signal
    local sig want n pid
    for sig in INT:130 TERM:143 HUP:129 NONE:1; do
        n="cleanup_failed_release_keeps_signal_status[${sig%%:*}]"; CASE="$n"
        want="${sig##*:}"
        pool_setup
        if [ "${sig%%:*}" = NONE ]; then
            start_signalled own STUB_RELEASE_FAIL=1
        else
            start_signalled own STUB_TEST_BLOCK=1 STUB_RELEASE_FAIL=1
            await "xcb.pid" 10 test -s "$T/xcb.pid"
            send "${sig%%:*}" "$PID"
        fi
        pid=$PID
        end_status "$pid"
        expect "$n" "exits $want" [ "$STATUS" = "$want" ]
        expect "$n" "says so" out_has "Could not give simulator"
        reap "$pid"
        rm -rf "$T"
    done
    pool_setup   # the loop over the cases removes the last folder
}

fallback_failed_shutdown_keeps_signal_status() {   # a failed shutdown never hides the signal: 143; 1 without a signal
    local sig want n pid
    for sig in TERM:143 NONE:1; do
        n="fallback_failed_shutdown_keeps_signal_status[${sig%%:*}]"; CASE="$n"
        want="${sig##*:}"
        setup Shutdown
        if [ "${sig%%:*}" = NONE ]; then
            start_signalled own STUB_SHUTDOWN_FAIL=1
        else
            start_signalled own STUB_TEST_BLOCK=1 STUB_SHUTDOWN_FAIL=1
            await "xcb.pid" 10 test -s "$T/xcb.pid"
            send "${sig%%:*}" "$PID"
        fi
        pid=$PID
        end_status "$pid"
        expect "$n" "exits $want" [ "$STATUS" = "$want" ]
        expect "$n" "says it could not shut down" out_has "Could not shut down"
        expect "$n" "the marker is kept" test -e "$MARKER"
        reap "$pid"
        rm -rf "$T"
    done
    setup Shutdown   # the loop over the cases removes the last folder
}

fallback_boot_signalled() {   # TERM during a hung `simctl bootstatus`: the run ends, nothing of ours is left booted
    CASE=fallback_boot_signalled
    setup Shutdown
    start_signalled shared STUB_BOOT_BLOCK=1 BCHESS_SNAPSHOT_KILL_GRACE=3
    local pid=$PID
    await "boot.pid" 10 test -s "$T/boot.pid"
    SECONDS=0
    send TERM "$pid"
    end_status "$pid"
    expect fallback_boot_signalled "ended within 3 s of the signal" [ "$SECONDS" -le 3 ]
    expect fallback_boot_signalled "exits 143" [ "$STATUS" = 143 ]
    expect fallback_boot_signalled "the stub bootstatus is gone" not_running "$T/boot.pid"
    expect fallback_boot_signalled "the simulator is shut down" state_is Shutdown
    expect fallback_boot_signalled "the marker is removed" test ! -e "$MARKER"
}

fallback_cleanup_ignores_repeated_signal() {   # a group TERM during the fallback's slow shutdown: the shutdown completes
    CASE=fallback_cleanup_ignores_repeated_signal
    setup Shutdown
    start_signalled own STUB_TEST_BLOCK=slow STUB_SHUTDOWN_SLOW=1 BCHESS_SNAPSHOT_KILL_GRACE=3
    local pid=$PID
    await "xcb.pid" 10 test -s "$T/xcb.pid"
    send INT "$pid"
    await "shutting-down" 10 test -e "$T/shutting-down"
    send TERM "-$pid"
    end_status "$pid"
    expect fallback_cleanup_ignores_repeated_signal "exits 130" [ "$STATUS" = 130 ]
    expect fallback_cleanup_ignores_repeated_signal "the shutdown completed" state_is Shutdown
    expect fallback_cleanup_ignores_repeated_signal "the marker is removed" test ! -e "$MARKER"
}

lock_wait_signalled() {   # TERM during the wait: exit 143 at once, nothing leased
    pool_setup
    hold_lock 30
    BCHESS_SNAPSHOT_LOCK_WAIT=30 run_script gallery --no-open
    local pid=$PID i
    wait_for 5 grep -q "waiting for another gallery run" "$T/out.log"
    SECONDS=0
    kill -TERM "$pid"
    wait "$pid"; local status=$?
    expect lock_wait_signalled "exits 143" [ "$status" = 143 ]
    expect lock_wait_signalled "within 3 s" [ "$SECONDS" -le 3 ]
    expect lock_wait_signalled "nothing leased" not_called "simpool"
    expect lock_wait_signalled "no xcodebuild" not_called xcodebuild
    drop_lock
}

orphan_frees_lock() {   # $1 = gallery|mac, $2 = signal that ends the script: its orphaned xcodebuild never keeps the lock
    local which="${1:-gallery}" sig="${2:-KILL}" n
    n="orphan_frees_lock[$which,$sig]"
    if [ "$which" = mac ]; then mac_setup; else pool_setup; fi
    STUB_TEST_BLOCK=1 run_script "$which" --no-open
    local pid=$PID
    wait_for 10 test -s "$T/xcb.pid"
    local stub; stub="$(cat "$T/xcb.pid")"
    kill -"$sig" "$pid"
    wait "$pid" 2> /dev/null
    expect "$n" "the script is gone" bash -c '! kill -0 "$0" 2>/dev/null' "$pid"
    expect "$n" "the stub xcodebuild lives" kill -0 "$stub"
    wait_for 1 lock_free
    expect "$n" "the lock is free within a second, the orphan still running" lock_free
    local status
    if [ "$which" = mac ]; then BCHESS_SNAPSHOT_LOCK_WAIT=1 mac --no-open; status=$?
    else BCHESS_SNAPSHOT_LOCK_WAIT=1 gallery --no-open; status=$?; fi
    expect "$n" "a second run is not refused by the gallery lock" [ "$status" = 0 ]
    kill "$stub" 2> /dev/null
}
orphan_frees_lock_gallery() { orphan_frees_lock gallery KILL; }
orphan_frees_lock_mac() { orphan_frees_lock mac TERM; orphan_frees_lock mac KILL; }

lingering_child_frees_lock() {   # a process an xcodebuild leaves behind does not keep the lock
    pool_setup
    STUB_TEST_LINGER=1 gallery --no-open; local status=$?
    expect lingering_child_frees_lock "the run ends CHECK OK" grep -q "CHECK OK" "$T/out.log"
    expect lingering_child_frees_lock "exits zero" [ "$status" = 0 ]
    wait_for 1 lock_free
    expect lingering_child_frees_lock "the lock is free within a second" lock_free
    expect lingering_child_frees_lock "while the sleeper still runs" kill -0 "$(cat "$T/linger.pid")"
}

lock_bad_wait() {
    pool_setup
    BCHESS_SNAPSHOT_LOCK_WAIT=soon gallery --no-open; local status=$?
    expect lock_bad_wait "exits 2" [ "$status" = 2 ]
    expect lock_bad_wait "says what is wrong" grep -q "BCHESS_SNAPSHOT_LOCK_WAIT must be a number" "$T/out.log"
    expect lock_bad_wait "nothing leased" not_called "simpool"
    expect lock_bad_wait "no xcodebuild" not_called xcodebuild
}

shutdown_takes_no_lock() {
    setup Booted
    hold_lock 30
    SECONDS=0
    gallery --shutdown; local status=$?
    local took=$SECONDS
    drop_lock
    expect shutdown_takes_no_lock "exits zero" [ "$status" = 0 ]
    expect shutdown_takes_no_lock "at once" [ "$took" -le 2 ]
    expect shutdown_takes_no_lock "did not wait" bash -c '! grep -q "waiting for another" "$0"' "$T/out.log"
}

# --- the boundary gate: the render test's `gallery: boundaries …` line must be there and exactly zero ---

BOUNDARY_ZERO="gallery: boundaries settings=0 library=0 network=0"
BOUNDARY_MESSAGE="the boundary line '$BOUNDARY_ZERO' is missing or a counter is not zero"

boundary_refused() {   # $1 = case, $2 = gallery|mac, $3 = exit status, $4 = what the message quotes after the language; the run's state is the caller's
    local n="$1" which="$2" status="$3" quoted="$4"
    expect "$n" "exits 1" [ "$status" = 1 ]
    expect "$n" "says the boundary line is missing or not zero, quoting it" grep -q -F "$BOUNDARY_MESSAGE [en]: $quoted" "$T/out.log"
    expect "$n" "nothing imported" bash -c '! grep -q -e "--import" "$0" 2> /dev/null' "$T/pg.log"
    expect "$n" "no CHECK OK" bash -c '! grep -q "CHECK OK" "$0"' "$T/out.log"
    if [ "$which" = gallery ]; then
        expect "$n" "released the lease once" bash -c '[ "$(grep -c "simpool release" "$0")" = 1 ]' "$STUB_LOG"
    fi
}

missing_boundary() {
    pool_setup
    STUB_BOUNDARY= gallery --no-open; local status=$?
    boundary_refused missing_boundary gallery "$status" "no line"
}
missing_boundary_mac() {
    mac_setup
    STUB_BOUNDARY= mac --no-open; local status=$?
    boundary_refused missing_boundary_mac mac "$status" "no line"
    expect missing_boundary_mac "imported nothing" test ! -e "$T/imported.txt"
}

nonzero_boundary() {
    local line
    for line in "gallery: boundaries settings=2 library=0 network=0" "gallery: boundaries settings=0 library=1 network=0" "gallery: boundaries settings=0 library=0 network=1"; do
        pool_setup
        STUB_BOUNDARY="$line" gallery --no-open; local status=$?
        boundary_refused "nonzero_boundary[$line]" gallery "$status" "$line"
    done
}
nonzero_boundary_mac() {
    local line
    for line in "gallery: boundaries settings=2 library=0 network=0" "gallery: boundaries settings=0 library=1 network=0" "gallery: boundaries settings=0 library=0 network=1"; do
        mac_setup
        STUB_BOUNDARY="$line" mac --no-open; local status=$?
        boundary_refused "nonzero_boundary_mac[$line]" mac "$status" "$line"
        expect "nonzero_boundary_mac[$line]" "imported nothing" test ! -e "$T/imported.txt"
    done
}

malformed_boundary() {
    local line
    for line in "gallery: boundaries settings=0 library=0" "gallery: boundaries settings=00 library=0 network=0" "$BOUNDARY_ZERO and more" "gallery: boundaries"; do
        pool_setup
        STUB_BOUNDARY="$line" gallery --no-open; local status=$?
        boundary_refused "malformed_boundary[$line]" gallery "$status" "$line"
    done
    mac_setup
    STUB_BOUNDARY="gallery: boundaries settings=00 library=0 network=0" mac --no-open; local status=$?
    boundary_refused "malformed_boundary[mac]" mac "$status" "gallery: boundaries settings=00 library=0 network=0"
}

boundary_twice() {   # $1 = case, $2 = gallery|mac, $3 = the two lines (newline-separated), $4 = what the message quotes
    local n="$1" which="$2" status
    if [ "$which" = mac ]; then mac_setup; STUB_BOUNDARY="$3" mac --no-open; status=$?
    else pool_setup; STUB_BOUNDARY="$3" gallery --no-open; status=$?; fi
    expect "$n" "exits 1" [ "$status" = 1 ]
    expect "$n" "says the line must appear exactly once, quoting both" grep -q -F "the boundary line '$BOUNDARY_ZERO' must appear exactly once, found 2 lines [en]: $4" "$T/out.log"
    expect "$n" "nothing imported" bash -c '! grep -q -e "--import" "$0" 2> /dev/null' "$T/pg.log"
    expect "$n" "no CHECK OK" bash -c '! grep -q "CHECK OK" "$0"' "$T/out.log"
}

mixed_boundary() {   # a zero line and a non-zero one, or two zero ones, in one log: never green
    local nonzero="gallery: boundaries settings=0 library=0 network=3"
    boundary_twice mixed_boundary gallery "$BOUNDARY_ZERO"$'\n'"$nonzero" "$BOUNDARY_ZERO | $nonzero"
    boundary_twice mixed_boundary_mac mac "$BOUNDARY_ZERO"$'\n'"$nonzero" "$BOUNDARY_ZERO | $nonzero"
}

two_zero_boundaries() {   # another test or process printing a zero line must not stand in for the run's own
    boundary_twice two_zero_boundaries gallery "$BOUNDARY_ZERO"$'\n'"$BOUNDARY_ZERO" "$BOUNDARY_ZERO | $BOUNDARY_ZERO"
    boundary_twice two_zero_boundaries_mac mac "$BOUNDARY_ZERO"$'\n'"$BOUNDARY_ZERO" "$BOUNDARY_ZERO | $BOUNDARY_ZERO"
}

stale_log_boundary() {   # a previous language's zero line cannot satisfy the next run: the log is truncated per run
    pool_setup
    cat > "$T/bin/xcodebuild.real" < "$T/bin/xcodebuild"
    cat > "$T/bin/xcodebuild" <<'STUB'
#!/bin/bash
case " $* " in *" -testLanguage fr "*) export STUB_BOUNDARY= ;; esac
exec "$(dirname "$0")/xcodebuild.real" "$@"
STUB
    chmod +x "$T/bin/xcodebuild" "$T/bin/xcodebuild.real"
    gallery --lang en,fr --only x --no-open; local status=$?
    expect stale_log_boundary "the French run's missing line is not covered by English's" grep -q -F "$BOUNDARY_MESSAGE [fr]: no line" "$T/out.log"
    expect stale_log_boundary "exits 1" [ "$status" = 1 ]
    mac_setup
    cat > "$T/bin/xcodebuild.real" < "$T/bin/xcodebuild"
    cat > "$T/bin/xcodebuild" <<'STUB'
#!/bin/bash
case " $* " in *" -testLanguage fr "*) export STUB_BOUNDARY= ;; esac
exec "$(dirname "$0")/xcodebuild.real" "$@"
STUB
    chmod +x "$T/bin/xcodebuild" "$T/bin/xcodebuild.real"
    mac --lang en,fr --only x --no-open; status=$?
    expect stale_log_boundary "Mac: the French run's missing line is not covered by English's" grep -q -F "$BOUNDARY_MESSAGE [fr]: no line" "$T/out.log"
    expect stale_log_boundary "Mac: exits 1" [ "$status" = 1 ]
}

language_boundary() {   # the line is missing in the French run only: English is imported, French is not
    pool_setup
    # A stub xcodebuild that drops the line when the run is the French one
    cat > "$T/bin/xcodebuild.real" < "$T/bin/xcodebuild"
    cat > "$T/bin/xcodebuild" <<'STUB'
#!/bin/bash
case " $* " in *" -testLanguage fr "*) export STUB_BOUNDARY= ;; esac
exec "$(dirname "$0")/xcodebuild.real" "$@"
STUB
    chmod +x "$T/bin/xcodebuild" "$T/bin/xcodebuild.real"
    gallery --lang en,fr --only x --no-open; local status=$?
    expect language_boundary "exits 1" [ "$status" = 1 ]
    expect language_boundary "names the French run" grep -q -F "$BOUNDARY_MESSAGE [fr]: no line" "$T/out.log"
    expect language_boundary "English was imported" grep -q -- "--import [^ ]* --partial$" "$T/pg.log"
    expect language_boundary "French was not" bash -c '! grep -q -e "--lang fr" "$0" 2> /dev/null' "$T/pg.log"
    expect language_boundary "no check ran" bash -c '! grep -q -e "--check" "$0" 2> /dev/null' "$T/pg.log"
    expect language_boundary "released the lease once" bash -c '[ "$(grep -c "simpool release" "$0")" = 1 ]' "$STUB_LOG"
}

language_boundary_mac() {   # the line is missing in the French run only: English is imported, French is not
    mac_setup
    cat > "$T/bin/xcodebuild.real" < "$T/bin/xcodebuild"
    cat > "$T/bin/xcodebuild" <<'STUB'
#!/bin/bash
case " $* " in *" -testLanguage fr "*) export STUB_BOUNDARY= ;; esac
exec "$(dirname "$0")/xcodebuild.real" "$@"
STUB
    chmod +x "$T/bin/xcodebuild" "$T/bin/xcodebuild.real"
    mac --lang en,fr --only x --no-open; local status=$?
    expect language_boundary_mac "exits 1" [ "$status" = 1 ]
    expect language_boundary_mac "names the French run" grep -q -F "$BOUNDARY_MESSAGE [fr]: no line" "$T/out.log"
    expect language_boundary_mac "English was imported" grep -q -- "--import [^ ]* --partial$" "$T/pg.log"
    expect language_boundary_mac "French was not" bash -c '! grep -q -e "--lang fr" "$0" 2> /dev/null' "$T/pg.log"
    expect language_boundary_mac "no check ran" bash -c '! grep -q -e "--check" "$0" 2> /dev/null' "$T/pg.log"
}

ALL="fallback_run fallback_keep_booted fallback_borrowed fallback_test_fails
pool_run pool_options pool_acquire_fails pool_build_fails pool_test_fails buildlock_gives_up pool_check_fails
pool_signalled_int_acquire pool_signalled_int_build pool_signalled_int_test pool_signalled_term_test pool_signalled_hup_build
pool_languages pool_duo pool_ipad unknown_device simulator_udid fallback_udid layout preserve skipped partial_counts partial_drops_deleted partial_check document_canvas imagery render_scale render_size_missing mac_fraction coverage_views coverage_app draws_nothing forced_appearance coexist lang_import
mac_run mac_only mac_languages mac_test_fails mac_no_file layout_mac
lock_times_out lock_holder_unknown lock_names_running_holder lock_times_out_fallback lock_times_out_caller_simulator lock_times_out_mac lock_waits_then_runs lock_held_and_released lock_not_inherited holder_has_no_output holder_survives_group_signal cleanup_ignores_repeated_signal cleanup_first_signal_wins cleanup_ignores_group_signal cleanup_group_signal_in_grace_loop cleanup_signal_while_lease_is_granted cleanup_after_normal_end cleanup_survives_later_signal cleanup_survives_back_to_back_signals fallback_cleanup_survives_later_signal cleanup_hung_release_killed_after_grace cleanup_hung_release_after_normal_end cleanup_hung_release_gets_term_first cleanup_after_normal_end_later_signal fallback_hung_shutdown_killed_after_grace fallback_late_child_killed cleanup_failed_release_keeps_signal_status fallback_failed_shutdown_keeps_signal_status fallback_boot_signalled fallback_cleanup_ignores_repeated_signal lock_wait_signalled orphan_frees_lock_gallery orphan_frees_lock_mac lingering_child_frees_lock lock_bad_wait shutdown_takes_no_lock
missing_boundary missing_boundary_mac nonzero_boundary nonzero_boundary_mac malformed_boundary mixed_boundary two_zero_boundaries stale_log_boundary language_boundary language_boundary_mac"
for c in ${@:-$ALL}; do
    if declare -F "$c" > /dev/null; then "$c"; else echo "FAIL unknown case: $c"; FAILED=1; fi
    rm -rf "$T"
done
[ "$FAILED" = 0 ] && echo "all lifecycle checks passed"
exit "$FAILED"
