#!/bin/bash
# Shared by scripts/snapshot-gallery.sh and scripts/snapshot-mac.sh (sourced from the repo root, as languages.sh is).
#
# take_gallery_lock: one gallery run per repo. The two scripts (an iPhone, iPad or Duo run and a Mac run alike) share
# one DerivedData folder, so they exclude each other, across every worktree of the repo.
#
# The lock is flock(2) on a file, held through descriptor 9 of the calling script. It belongs to the open file, so it lasts
# as long as any process holds descriptor 9: the script and every `xcodebuild` it started (they inherit it; the callers
# close it with `9>&-` only for tools that may outlive the run without touching the build folder). There is nothing to
# release by hand. `lockf -k -s -t 0 <file> true` contends with it, so it reads the lock from outside.
#
#   BCHESS_SNAPSHOT_LOCK        the lock file (default: snapshot-gallery.lock in the repo's shared git directory, else in $TMPDIR)
#   BCHESS_SNAPSHOT_LOCK_WAIT   seconds to wait for another run (default 600); exit 75 when it runs out
#
# A caller that holds a simulator (SIMULATOR_UDID set) never waits: a held lock is exit 75 at once.
take_gallery_lock() {
  local wait="${BCHESS_SNAPSHOT_LOCK_WAIT:-600}" lock="${BCHESS_SNAPSHOT_LOCK:-}" waited=0 rc holder pid common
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
  exec 9>> "$lock"
  while true; do
    rc=0
    python3 -c 'import fcntl, sys
try:
    fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit(75)' || rc=$?
    [[ $rc == 0 ]] && break
    if [[ $rc != 75 ]]; then
      echo "snapshot-gallery: could not try the gallery lock $lock" >&2
      exit 1
    fi
    holder="$(head -n 1 "$lock" 2> /dev/null || true)"
    if [[ -z $holder ]]; then
      holder="holder not recorded"
    else
      pid="$(printf '%s\n' "$holder" | sed -n 's/^pid \([0-9][0-9]*\) .*/\1/p')"
      if [[ -n $pid ]] && ! kill -0 "$pid" 2> /dev/null; then
        holder="$holder (that run has ended; a build it started still holds the lock: lsof $lock names it)"
      fi
    fi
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
    sleep 1 9>&- &
    wait $!
    waited=$(( waited + 1 ))
  done
  # The holder, for a waiting run's message (a separate open: truncating it does not touch the lock)
  printf 'pid %s · %s · since %s\n' "$$" "$PWD" "$(date '+%Y-%m-%d %H:%M:%S')" > "$lock"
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
