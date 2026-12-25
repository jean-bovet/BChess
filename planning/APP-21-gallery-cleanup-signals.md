# APP-21 — Gallery script: the cleanup survives a repeated stop signal

Revision 2 (2026-12-25; r2, review round 1: the first signal only sets a flag and the run exits from its own flow, so no `exit` can run inside the EXIT trap; the signals are ignored before the release is forked, not inside it; the cleanup reads the lease with `read`, counts with an arithmetic loop; the first signal's status wins; test cases for mixed signals, the `sleep` guard alone and a group signal during the fallback's shutdown, the back-to-back case dropped; r1 the first draft). Issue #100 ("Preview gallery: bring the scripts in line with the skill"),
its one box. Tooling only: `scripts/snapshot-gallery.sh`, its script tests and the `/preview-gallery` skill. No app
source, no string, no screen changes.

## 1. Problem, with evidence

The `/preview-gallery` skill carries a shared rule the script does not implement, and says so
(`.claude/skills/preview-gallery/SKILL.md:190–195`, "**Not yet in BChess's script** (issue #100)"): a stop signal can
reach a script twice, so the cleanup takes an INT, TERM or HUP within 2 s of its start for a copy of the first and
ignores it; a later one stops the cleanup.

Today (`scripts/snapshot-gallery.sh`):

- `cleanup()` starts with `trap - EXIT INT TERM HUP` (`:180–182`). From then on a second INT, TERM or HUP has its
  default action: the script dies where it stands.
- The cleanup first stops the running `xcodebuild` and waits for it to die, up to `BCHESS_SNAPSHOT_KILL_GRACE`
  seconds, 10 by default (`:183–192`). Only then does it give the lease back (`simpool release`, `:193–199`) or shut
  the fallback's simulator down (`release`, `:202`). A copy of the first signal that arrives during that wait ends the
  script **before `simpool release` has run**: the lease stays held until the pool notices the dead pid, and in the
  fallback the simulator stays booted with its marker.
- There is a second window before the cleanup: the traps of the main run are `trap 'exit 130' INT` and so on
  (`:86–88`). A copy that arrives after the first trap has called `exit` but before `cleanup` has run its first line
  runs `exit` again, inside the EXIT trap, and ends the shell without the cleanup's work.
- A copy sent to the script's **process group** (the case the issue names: a caller that signals both the group and
  the script's pid) also reaches the cleanup's own children, whatever the script's traps are: a trapped signal is reset
  to its default in a child. It kills a running `simpool release` (or `simctl shutdown`), and it kills one
  `sleep 0.1` of the wait loop (`:188`), which under `set -e` ends the cleanup there.

BChess's lock holder sits outside the script's process group and passes nothing on
(`scripts/gallery-common.sh:7–10`), so a plain Ctrl-C arrives once. The duplicate comes from a wrapper or a task
runner. `scripts/snapshot-mac.sh` leases nothing: its only cleanup is `rm -rf "$WORK"` (`:52`).

## 2. Design

All in `scripts/snapshot-gallery.sh`; the shape follows xFractal's script (`cleanup_signal`, `CLEANUP_T0=$SECONDS`),
with two additions its holder design does not need (the shield and the single handler). A prototype of exactly this
shape (r2) was run under `/bin/bash` 3.2 (the script's interpreter) before this revision was written: a copy to the pid
in the grace loop, a copy to the group during the release, group then pid at once, twenty group signals 50 ms apart
through the whole cleanup, INT then TERM, a later signal, a signal in a widened window before the cleanup's first
line, and a signal during a foreground command.

### 2.1 One signal handler for the whole run

The three `trap 'exit N'` lines (`:86–88`) become one handler, installed once and never replaced:

```sh
ARMED=0          # 1 from the line before `trap cleanup EXIT`: from then on a signal never exits by itself
CLEANUP_T0=""    # $SECONDS when the cleanup started (or when the first signal asked for it); empty before
SIGNALLED=""     # the first signal's exit status (130 INT, 143 TERM, 129 HUP)
FINISHER=""      # the running shielded release (§2.2), for the handler to stop
on_signal() {    # $1 = the signal's exit status
  [[ $ARMED == 1 ]] || exit "$1"                                      # the lock wait, the fallback's wait: as today
  if [[ -z $CLEANUP_T0 ]]; then CLEANUP_T0=$SECONDS; SIGNALLED=$1; return 0; fi   # the first signal: a flag, no exit
  (( SECONDS - CLEANUP_T0 > 2 )) || return 0                          # a copy of the first signal: ignored
  echo "snapshot-gallery: cleanup stopped by a second signal (simpool status shows any lease left)" >&2
  if [[ -n $FINISHER ]]; then pkill -KILL -P "$FINISHER" 2>/dev/null || true; kill -KILL "$FINISHER" 2>/dev/null || true; fi
  exit "${SIGNALLED:-$1}"
}
set_signal_traps() { trap 'on_signal 130' INT; trap 'on_signal 143' TERM; trap 'on_signal 129' HUP; }
stop_if_signalled() { [[ -z $SIGNALLED ]] || exit "$SIGNALLED"; }
```

- **The first signal never calls `exit` from the handler** (r2, review blocker 3). An `exit` that runs inside the EXIT
  trap ends the shell without the rest of the cleanup (measured: re-arming the EXIT trap first does not help), and a
  handler cannot know whether the EXIT trap has already begun (a normal end or a failure whose cleanup has not run
  its first line yet). So the handler only records the signal and returns; the run then ends from its own flow:
  - every long step already waits on a background child (`wait "$CHILD"` in `run_xcodebuild` `:222` and for
    `simpool acquire` `:243`): a trapped signal ends that `wait` at once, and `stop_if_signalled` right after it,
    **before** `CHILD=""`, exits with the signal's status; the EXIT trap then cleans up and stops the child, as today;
  - `stop_if_signalled` also runs at the top of `run_xcodebuild`, at the top of each language's loop turn, after the
    fallback's `simctl bootstatus` and before the final check, so a signal that arrived during a short foreground
    command (an import, a `grep`) starts nothing new. A foreground command that a group signal killed fails, and
    `set -e` (or the step's own `|| fail`) ends the run;
  - `cleanup()` ends with `[[ -z $SIGNALLED ]] || status=$SIGNALLED` before `exit "$status"`, so a signalled run exits
    130, 143 or 129 whichever way it reached the cleanup. When two different signals arrive, the first one's status
    wins (r2, review should-fix 1).
- With the flag set by the handler itself, no window is left between the first signal and the cleanup's first line:
  a copy in that window finds `CLEANUP_T0` set and is ignored.
- `cleanup()` starts with `local status=$?`, then `[[ -n $CLEANUP_T0 ]] || CLEANUP_T0=$SECONDS` (a cleanup that a
  normal end or a failure started), then `trap - EXIT` only: the signal traps stay. As the skill's rule reads, the 2 s
  count from the cleanup's start whatever started it: a first signal in the first 2 s of a normal cleanup is ignored
  as a copy, and the run ends a moment later (with the signal's status when the signal won the race to the flag).
- Before `ARMED=1` nothing changes: during the lock wait (`gallery-common.sh`) and the fallback's 10-minute wait the
  first signal exits at once with 130, 143 or 129 (`lock_wait_signalled` keeps passing). `ARMED=1` is the line before
  `trap cleanup EXIT` (`:206`).
- **The 2 s, measured with `$SECONDS`.** `/bin/bash` 3.2 has whole seconds only. `SECONDS - CLEANUP_T0 > 2` ignores
  every signal less than 2 s after the cleanup's start (the rule's promise) and stops the cleanup for every signal 3 s
  or more after it; between 2 and 3 s either may happen. (xFractal's `-ge 2` can stop the cleanup after 1.1 s.)

### 2.2 What must not be cut short runs shielded and is waited for

One helper, used by both branches of the cleanup (the pool's `simpool release` and the fallback's `release`):

```sh
finish() {   # runs "$@" with INT, TERM and HUP ignored (its children inherit that); returns its status
  local rc=""
  rm -f "$WORK/finish.rc" || true
  trap '' INT TERM HUP            # ignored BEFORE the fork: the child is never born with a default action
  ( rc=0; "$@" || rc=$?; echo "$rc" > "$WORK/finish.rc" ) &
  FINISHER=$!
  set_signal_traps
  while kill -0 "$FINISHER" 2>/dev/null; do wait "$FINISHER" 2>/dev/null || true; done
  FINISHER=""
  IFS= read -r rc < "$WORK/finish.rc" 2>/dev/null || true
  return "${rc:-1}"
}
```

- **Shielded from its first instruction** (r2, review blocker 1): the script itself ignores the three signals for the
  one statement that forks the subshell, then sets its traps again, as `take_gallery_lock`'s holder ignores them
  before its fork (`scripts/gallery-common.sh:44–46`). A subshell that set `trap ''` itself could be killed by a group
  signal before it got there. A signal that reaches the script in that one statement is dropped: a copy would have
  been ignored anyway, and a later "stop" is sent again. An ignored signal stays ignored across `exec`, so a copy sent
  to the process group no longer kills `simpool release` or `simctl shutdown`; `simpool release` installs no handler
  of its own (only `acquire` does).
- **Waited for, in the background**: bash runs a trap only between foreground commands, so with the release in the
  foreground a later signal could not stop a hung release at all. `wait` returns at once on a trapped signal; the
  handler then ignores it (the loop waits again) or stops the cleanup: it kills the shielded command (KILL: it ignores
  the rest) and its direct children, and exits with the signal's status. The status goes through a file because a
  `wait` a signal interrupted does not return the command's own.
- **No other child process in the cleanup that a group signal could kill to a wrong result** (r2, review blocker 2
  and the simpler finding): the lease is read with the builtin `IFS= read -r LEASED < "$LEASE_OUT" || true` (`:195`
  today runs `cat`, which a group signal kills: a granted lease would be silently lost); the grace loop counts with
  `for (( i = 0; i < grace * 10; i++ ))`, not `$(seq …)` (`:186`); its `sleep 0.1` becomes `sleep 0.1 || true` (`:188`)
  and `rm -rf "$WORK"` gets `|| true` (`:203`), so neither ends the cleanup under `set -e`. Stopping `$CHILD` is
  unchanged (TERM, the grace, KILL); a later signal during the grace loop stops the cleanup between two `sleep 0.1`.
- In `cleanup()`: `finish simpool release "$LEASED" --app "$APP_BUNDLE_ID" || { echo "Could not give …"; status=1; }`
  and `elif [[ $KEEP == 0 ]] && ! finish release; then status=1; fi`. Messages, statuses and the order (lease back,
  then `rm -rf "$WORK"`, the gallery lock last through its holder) are unchanged.
- The header comment (`:30–34`) gains the rule in two lines.

### 2.3 What does not change

- `scripts/snapshot-mac.sh`: untouched. It leases nothing and its cleanup has nothing that must not be cut short (the
  issue's own condition).
- `scripts/gallery-common.sh`: untouched. The lock holder already outlives the cleanup and frees the lock when the
  script exits, also when a later signal stops the cleanup.
- Exit statuses: 130, 143, 129 for a signalled run, with or without copies; a failed give-back is still 1.

### 2.4 The skill

`.claude/skills/preview-gallery/SKILL.md:193–195`: the "**Not yet in BChess's script** (issue #100): …" sentence goes.
In its place one sentence of what BChess does beyond the shared rule: the release runs with the three signals ignored,
so a copy sent to the process group does not kill it either. The lifecycle-tests list (`:232–236`) names the new
cases. `AGENTS.md` needs no change.

## 3. Alternatives rejected

- **xFractal's shape as is** (new traps set inside `cleanup`, the release in the foreground). It leaves the window
  before the cleanup's first line, a group copy still kills `simpool release`, and "a later one stops the cleanup"
  only takes effect once the foreground release has ended by itself. xFractal's holder passes a signal on to the script
  alone, so it does not meet the group case; BChess's stated source of copies is a caller signalling the group.
- **The first signal exits from the handler** (`exit N` in the trap, r1 of this plan and today's script). An `exit`
  inside the EXIT trap skips the cleanup, so a signal at the very start of a normal end's cleanup would lose the lease.
  Calling `cleanup` from the handler instead closes that, but bash 3.2 does not run a signal's trap again while its
  own handler runs, so a second Ctrl-C could never stop a hung cleanup (both measured in the prototype).
- **Ignore every signal during the cleanup** (`trap '' INT TERM HUP`). Simplest, and children inherit it, but a hung
  `simpool release` or `simctl shutdown` could then only be stopped with KILL. The rule asks that a later one stops it.
- **A precise clock** (`python3` in the handler, or `EPOCHREALTIME`): a child process inside a signal handler that a
  group signal can kill, or bash 5 only. `$SECONDS` with `> 2` keeps the promise (§2.1).
- **`wait "$FINISHER"` for the status, no file**: an interrupted `wait` returns 128+n, and a second `wait` on a child
  bash already reaped is not reliable on 3.2.
- **The same guard in `snapshot-mac.sh`**: nothing to protect (§2.3).

## 4. Test plan

Script tests only, in `scripts/test_snapshot_gallery.sh`, with its stubs (no simulator, no build). No new entity,
field or screen.

Stub changes (`setup`, `pool_setup`):

- `xcodebuild`: `STUB_TEST_BLOCK=slow` blocks like `STUB_TEST_BLOCK=1` but takes 1 s to die on TERM (a `trap` that
  sleeps, then exits 143), as a real `xcodebuild` under `buildlock` does: the cleanup is then still in its grace loop
  when the copy arrives. `BCHESS_SNAPSHOT_KILL_GRACE` is raised to 3 in these cases.
- `simpool acquire`: `STUB_ACQUIRE_BLOCK=grant` prints the UDID, records its pid and sleeps 1 s more (a lease granted
  while the script is being signalled; the script's `LEASE_OUT` path).
- `simpool release`: `STUB_RELEASE_SLOW=<seconds>` touches `$TMPDIR/releasing`, writes its pid, sleeps, then appends
  `simpool released <udid>` to the call log. "The lease was given back" is that **completed** line, not the call.
- `xcrun simctl shutdown`: with `STUB_SHUTDOWN_SLOW=<seconds>`, the same (a `shutting-down` file, then the state).
- New variables join `setup`'s `unset` list.

| Case | Signals | Proves | Red |
|---|---|---|---|
| `cleanup_ignores_repeated_signal` | TERM to the pid; 0.3 s later (the stub `xcodebuild` is still dying) TERM to the pid again | exit 143, `simpool released`, no "cleanup stopped" message, the lock held during the release and free after | old script: it dies in the grace loop, `simpool release` never called |
| `cleanup_first_signal_wins` | INT to the pid; 0.3 s later TERM to the pid | exit 130 (not 143), `simpool released` | old script: killed by TERM, no release |
| `cleanup_ignores_group_signal` | the script in its own session (as `holder_survives_group_signal`); TERM to the pid; once `releasing` exists, TERM to the group | exit 143, `simpool released`, no "Could not give simulator" | old script: no `simpool released`. Mutation: `finish` without `trap '' INT TERM HUP` fails it (the shield) |
| `cleanup_group_signal_in_grace_loop` | own session, `STUB_TEST_BLOCK=slow`; HUP to the pid; 0.3 s later HUP to the group | exit 129, `simpool released`, the stub `xcodebuild` gone | old script: no release. Mutation: the new script with `|| true` removed from the loop's `sleep 0.1` fails it (r2: the guard proven alone) |
| `cleanup_signal_while_lease_is_granted` | own session, `STUB_ACQUIRE_BLOCK=grant` (the stub prints the UDID, then keeps running 1 s); TERM to the pid while it runs, 0.3 s later TERM to the group | `simpool released <udid>`: the lease a signalled `acquire` granted is read and given back (pins the `LEASE_OUT` path; `read` for `cat` removes a child a signal could kill, a window too short to hit on purpose) | old script: no release |
| `cleanup_stopped_by_later_signal` | `STUB_RELEASE_SLOW=30`; TERM; once `releasing` exists, TERM again at once (ignored: the script still runs 1 s later); 3.2 s after `releasing`, TERM | the script ends within 1 s of the last signal, exit 143, the message "cleanup stopped by a second signal", no `simpool released`, the stub release's pid gone, the lock free within 2 s | old script: the second TERM already kills it, no message |
| `cleanup_after_normal_end` | a run that ends by itself with `STUB_RELEASE_SLOW=2`; once `releasing` exists, TERM to the group | exit 0, `simpool released`, `CHECK OK` in the output | old script: killed with the release, no `simpool released` |
| `fallback_cleanup_ignores_repeated_signal` | no pool, own session, `STUB_TEST_BLOCK=slow`, `STUB_SHUTDOWN_SLOW=1`; INT to the pid; once `shutting-down` exists, INT to the group | exit 130, the shutdown **completed**: the state `Shutdown`, the marker removed (r2: group delivery during the shutdown itself) | old script: the simulator stays `Booted`, the marker stays |

Signals are sent as the existing cases do (`python3 … signal.SIG_DFL … os.execv` for INT, `os.setsid()` for a group).
Every wait in the cases is a bounded poll (`wait_for`), the two fixed pauses are the 0.3 s and the 3.2 s above. The
cases join `ALL` after `holder_survives_group_signal`. The suite grows by about 20 s. Two signals sent with nothing
between them can merge into one delivery, so no case relies on that (r2: r1's back-to-back case is dropped); every
copy is sent after a visible state (`xcb.pid`, `releasing`, `shutting-down`) plus a fixed 0.3 s where needed.

Existing cases that pin what must not change: `pool_signalled_*` (one signal: status, lease, lock),
`holder_survives_group_signal`, `lock_wait_signalled`, `fallback_run`, `pool_run`, `pool_build_fails`,
`pool_test_fails`, `pool_acquire_fails`, `pool_languages` (the new `stop_if_signalled` calls change nothing in an
unsignalled run).

**Red proof** (as APP-18's): the step's change is committed first; then the new cases run against the old script
through the harness's hook, the tree never touched:
`git show origin/main:scripts/snapshot-gallery.sh > "$TMPDIR/old.sh" && chmod +x "$TMPDIR/old.sh" && SNAPSHOT_GALLERY_SCRIPT="$TMPDIR/old.sh" scripts/test_snapshot_gallery.sh cleanup_ignores_repeated_signal cleanup_first_signal_wins cleanup_ignores_group_signal cleanup_group_signal_in_grace_loop cleanup_signal_while_lease_is_granted cleanup_stopped_by_later_signal cleanup_after_normal_end fallback_cleanup_ignores_repeated_signal`
— each case's first `FAIL` line is recorded. Then the two mutations of the table, each a scratch copy of the **new**
script run through the same hook: `finish` without its `trap '' INT TERM HUP` line must fail
`cleanup_ignores_group_signal`; the grace loop's `sleep 0.1` without `|| true` must fail
`cleanup_group_signal_in_grace_loop`.

**Gates** (`.claude/skills/develop/gates.md`). No compiled source changes, so no `xcodebuild` line runs.

- Step 1 gate: the eight new cases by name plus `pool_signalled_int_acquire pool_signalled_int_test
  pool_signalled_hup_build holder_survives_group_signal lock_wait_signalled fallback_run pool_run`,
  `bash -n scripts/snapshot-gallery.sh`, `bash -n scripts/test_snapshot_gallery.sh` (one file per call: `bash -n`
  parses only its first argument), `git diff --check`.
- Step 2 is docs-only: `git diff --check`, the skill's citations still resolve.
- One real interrupted run, by hand, because the stubs cannot show how the real `xcodebuild`, `buildlock` and
  `simpool` behave under a double signal: `BCHESS_SNAPSHOT_DD=<dd>/snapshots scripts/snapshot-gallery.sh --no-open
  --only settings &`, and once the log shows the test running, `kill -TERM <pid>; sleep 0.5; kill -TERM <pid>`. Expect
  exit 143, no "Could not give simulator" line, and `simpool status` showing no lease held by that pid.
- **Landing command:** `scripts/test_snapshot_gallery.sh && bash -n scripts/snapshot-gallery.sh && bash -n scripts/test_snapshot_gallery.sh && git diff --check`
  (every case, ending with `all lifecycle checks passed`; no device: the cases run on stubs), plus the real interrupted
  run above, once.

## 5. Invariants

- **I1 — Files keep opening.** Not applicable: no game file is read or written.
- **I2 — A search result only lands on its position.** Not applicable: no app code.
- **I3 — The engine stays portable.** Not applicable.
- **I4 — The UCI tool keeps working.** Not applicable.
- **I5 — Private and offline.** Holds: no network, no new API use.

## 6. Risks and rollout

- **File-format compatibility:** none. **A real device:** not needed; the one by-hand check is on the pool's simulator.
- **Bash 3.2 trap behaviour** is the real risk: a handler that returns while `wait` is interrupted, a trap running
  inside the EXIT trap, `set -e` in a trap. The prototype (§2) covered the orders listed there; the eight cases pin
  them.
- **The main run no longer exits inside the handler**: a signal during a short foreground command lets that command
  end, then the next `stop_if_signalled` exits. A missed call site only delays the exit to the next one (at the
  latest the script's end, still with the signal's status); `pool_signalled_*` pin the three long steps (within 3 s).
- **One residual, accepted:** a signal that reaches the script inside `finish`'s one ignoring statement is dropped.
- **A later signal leaves grandchildren**: stopping the cleanup kills the shielded subshell and its direct child
  (`simpool`, or `xcrun`); a `simctl` that one had started may finish by itself. Accepted: it is the user's explicit
  second stop, and the message points at `simpool status`.
- **Cosmetic:** when a group signal kills a `sleep 0.1` of the grace loop, bash may print one "Terminated: 15" line
  on stderr, and "Killed: 9" for the release a later signal stopped. Left as is.
- **Timing in the tests:** the pauses sit well inside their windows (0.3 s against a 1 s death and a 2 s rule; 3.2 s
  against the 3 s certainty), so a loaded Mac does not flip them; if `cleanup_stopped_by_later_signal` proves
  sensitive, lengthen its pause, never the script's rule.
- Rollout: scripts and a skill; nothing ships in the apps. Pull request risk: Low.

## 7. Decisions taken

- **The shield (`trap ''` around the release) on top of the shared rule**: the issue names a caller that signals the
  process group as the source of copies, and a group signal reaches the release itself.
- **`> 2` on `$SECONDS`**: every signal under 2 s is ignored for certain; one after 3 s stops for certain.
- **The 2 s count from the cleanup's start whatever started it** (the rule's wording, xFractal's behaviour).
- **The first signal's status is the run's** when two different signals arrive.
- **A later signal kills the shielded release with KILL and exits with the first signal's status**: nothing immune to TERM is
  left running behind the user's second stop.
- **`snapshot-mac.sh` untouched** (the issue's condition is not met).
- **Plan id APP-21**: the gallery-script plans are APP-12 and APP-18.
- **Two steps**: the script with its tests, then the skill.

## 8. Decision left open for Jean

None.

## 9. Review rounds

Plan review, round 1 (reviewer: codex), substantive: yes. All findings accepted, none rejected:

- Blocker — a group signal between the fork and the subshell's `trap ''` kills the release: the script ignores the
  signals before the fork (§2.2).
- Blocker — a group signal kills the cleanup's `cat "$LEASE_OUT"`, losing a granted lease: builtin `read` (§2.2),
  case `cleanup_signal_while_lease_is_granted`.
- Blocker — on a normal end or a failure, a signal before the cleanup's first line `exit`s inside the EXIT trap:
  the first signal sets a flag and returns, the run exits from its own flow (§2.1), case `cleanup_after_normal_end`.
- Should-fix — mixed signals could change the status: the first wins, case `cleanup_first_signal_wins`.
- Should-fix — the back-to-back case proves nothing (deliveries merge): dropped.
- Should-fix — the grace-loop case did not prove `sleep || true` alone: a mutation of the new script (§4).
- Should-fix — the fallback case signalled before the shutdown: now a group signal during `STUB_SHUTDOWN_SLOW`.
- Should-fix — `bash -n` reads one file: one call per file.
- Simpler — arithmetic loop and `read` instead of `seq` and `cat`: taken.
- Already exists — ignoring before the fork, as `take_gallery_lock`: taken.

## Steps

1. **The cleanup guard** — `scripts/snapshot-gallery.sh`: the single `on_signal` handler (a flag, never an `exit`, for the first signal), `stop_if_signalled` after each wait and before each new step, `CLEANUP_T0`, `finish` around `simpool release` and the fallback's `release`, `read` and an arithmetic loop in the cleanup, `|| true` on its `sleep` and `rm`, the header comment; the stub changes and the eight cases in `scripts/test_snapshot_gallery.sh`, with their red proof.
2. **The skill and the index** — `.claude/skills/preview-gallery/SKILL.md`: the "Not yet in BChess's script" note replaced by what the script does, the new cases in the lifecycle-tests list; the plan's row in `planning/README.md` updated at landing.
