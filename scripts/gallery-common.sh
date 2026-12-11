#!/bin/bash
# Shared by scripts/snapshot-gallery.sh and scripts/snapshot-mac.sh (sourced from the repo root, as languages.sh is).
#
# take_gallery_lock: one gallery run per repo. The two scripts (an iPhone, iPad or Duo run and a Mac run alike) share
# one DerivedData folder, so they exclude each other, across every worktree of the repo.
#
# The lock is flock(2) on a file, held by a small holder process (Python), never by the script or its children: the holder
# takes the lock, detaches into its own session (a Ctrl-C to the script's process group does not reach it, and it ignores
# INT, TERM and HUP), and lets go the moment the script exits (kqueue's NOTE_EXIT on the script's pid, before it is even
# reaped), so the lock lasts through the script's whole cleanup (the lease given back, the simulator shut down) and no
# longer: a script killed outright frees it within a second, even while an orphaned `xcodebuild` still renders (that one
# still holds the DerivedData folder through `buildlock`). No descriptor on the lock file is ever inherited by a child, so
# a lingering process cannot keep it either. There is nothing to release by hand. `lockf -k -s -t 0 <file> true` contends
# with it, so it reads the lock from outside.
#
#   BCHESS_SNAPSHOT_LOCK        the lock file (default: snapshot-gallery.lock in the repo's shared git directory, else in $TMPDIR)
#   BCHESS_SNAPSHOT_LOCK_WAIT   seconds to wait for another run (default 600); exit 75 when it runs out
#
# A caller that holds a simulator (SIMULATOR_UDID set) never waits: a held lock is exit 75 at once. Exit 75 means this
# lock and nothing else: when the pool or a build slot gives up later in the run, the scripts exit 1.
#
# The holder writes one line into the lock file, `pid <n> · <checkout> · since <start time>` (`ps -o lstart=`); the
# waiting and the exit-75 messages quote it only while that pid is alive with that start time, else `holder unknown`.
take_gallery_lock() {
  local wait="${BCHESS_SNAPSHOT_LOCK_WAIT:-600}" lock="${BCHESS_SNAPSHOT_LOCK:-}" waited=0 rc holder common
  if ! [[ $wait =~ ^[0-9]+$ ]]; then
    echo "snapshot-gallery: BCHESS_SNAPSHOT_LOCK_WAIT must be a number of seconds, not '$wait'" >&2
    exit 2
  fi
  if [[ -z $lock ]]; then
    if common="$(git rev-parse --path-format=absolute --git-common-dir 2> /dev/null)"; then
      lock="$common/snapshot-gallery.lock"
    else
      lock="${TMPDIR:-/tmp}/bchess-snapshot-gallery.lock"
    fi
  fi
  while true; do
    rc=0
    # Exit 0: the lock is taken and the detached holder keeps it until this script ($$) exits. Exit 75: another run holds it.
    python3 -c 'import fcntl, os, select, signal, sys
lock, owner = sys.argv[1], int(sys.argv[2])
fd = os.open(lock, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o644)
try:
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit(75)
# Ignored before the fork, so a signal to the process group cannot kill the holder before it has detached
for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
    signal.signal(sig, signal.SIG_IGN)
ready, told = os.pipe()
if os.fork():
    # Success only once the holder has detached and watches the script: otherwise the lock may already be gone
    os.close(told)
    os._exit(0 if os.read(ready, 1) == b"1" else 1)
os.close(ready)
os.setsid()
queue = select.kqueue()
try:
    queue.control([select.kevent(owner, filter=select.KQ_FILTER_PROC, flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT,
                                 fflags=select.KQ_NOTE_EXIT)], 0)
except OSError:
    os._exit(1)   # cannot watch the script (already gone): no lock, and the parent says so
os.write(told, b"1")
os.close(told)
while not queue.control(None, 1, 1.0):
    try:
        os.kill(owner, 0)
    except ProcessLookupError:
        break
    except PermissionError:
        pass
os._exit(0)' "$lock" "$$" < /dev/null > /dev/null 2>&1 || rc=$?
    [[ $rc == 0 ]] && break
    if [[ $rc != 75 ]]; then
      echo "snapshot-gallery: could not try the gallery lock $lock" >&2
      exit 1
    fi
    holder="$(gallery_lock_holder "$lock")"
    if [[ -n "${SIMULATOR_UDID:-}" ]]; then
      echo "snapshot-gallery: another gallery run holds the lock: $holder (not waiting: the caller holds a simulator)" >&2
      exit 75
    fi
    if (( waited >= wait )); then
      echo "snapshot-gallery: another gallery run still holds the lock after $wait s: $holder" >&2
      exit 75
    fi
    (( waited > 0 )) || echo "snapshot-gallery: waiting for another gallery run (up to $wait s): $holder"
    # In the background and waited for, so a signal ends the pause at once
    sleep 1 &
    wait $!
    waited=$(( waited + 1 ))
  done
  # The holder, for a waiting run's message (a separate open: truncating it does not touch the lock). The start time is
  # the script's own, as `ps` prints it, so a waiting run can tell this run from a later process that reuses its pid.
  printf 'pid %s · %s · since %s\n' "$$" "$PWD" "$(proc_start "$$")" > "$lock"
}

# proc_start <pid>: the process's start time as `LC_ALL=C ps -o lstart= -p <pid>` prints it, whitespace normalised (the
# holder note is written and compared the same way); empty when no such process exists.
proc_start() { LC_ALL=C ps -o lstart= -p "$1" 2> /dev/null | tr -s ' \t' ' ' | sed 's/^ //; s/ $//' || true; }

# gallery_lock_holder <lock>: the holder note (the lock file's first line, `pid <n> · <checkout> · since <start time>`)
# when it still names the run that holds the lock: that pid alive and its start time the note's. Anything else (no
# note, a malformed one, a pid that has ended, a reused pid with another start time) is `holder unknown`, never a
# wrong name.
gallery_lock_holder() {
  local line pid since
  line="$(head -n 1 "$1" 2> /dev/null || true)"
  if [[ $line =~ ^pid\ ([0-9]+)\ ·\ .+\ ·\ since\ (.+)$ ]]; then
    pid="${BASH_REMATCH[1]}"; since="${BASH_REMATCH[2]}"
    if [[ -n $since && "$(proc_start "$pid")" == "$since" ]]; then
      printf '%s\n' "$line"
      return
    fi
  fi
  echo "holder unknown"
}

# require_boundary_line <log> <label>: the render test measures what a run touched outside its own scratch stores (the
# app's saved settings, its Documents folder, requests on the shared URL session) and prints one line for it. <log> is
# the output of that language's snapshot run alone (both scripts truncate it for every run, and only that one test is
# selected), so the line is bound to the run. The run is good only when the log holds EXACTLY ONE line starting
# `gallery: boundaries` and it is exactly the zero line: no line (an older test, a crash before the end), two or more
# (even two zero ones), a malformed line or a non-zero counter returns 1 with the message on stderr, and the caller
# fails the run before anything is imported. The line itself reaches the output through the caller's `^gallery: `
# forwarding.
require_boundary_line() {
  local log="$1" label="$2" zero='gallery: boundaries settings=0 library=0 network=0' lines count
  lines="$(grep '^gallery: boundaries' "$log" 2> /dev/null || true)"
  if [[ -z $lines ]]; then
    echo "the boundary line '$zero' is missing or a counter is not zero [$label]: no line" >&2
    return 1
  fi
  count="$(printf '%s\n' "$lines" | wc -l | tr -d ' ')"
  if [[ $count != 1 ]]; then
    echo "the boundary line '$zero' must appear exactly once, found $count lines [$label]: $(printf '%s\n' "$lines" | tr '\n' '|' | sed 's/|$//; s/|/ | /g')" >&2
    return 1
  fi
  if [[ $lines != "$zero" ]]; then
    echo "the boundary line '$zero' is missing or a counter is not zero [$label]: $lines" >&2
    return 1
  fi
  return 0
}
