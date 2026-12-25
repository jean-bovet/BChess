# APP-21 — Gallery script: the cleanup survives a repeated stop signal

Revision 1 (2026-12-25; the first draft). Issue #100 ("Preview gallery: bring the scripts in line with the skill"),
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
shape was run under `/bin/bash` 3.2 (the script's interpreter) for the five orders in §4 before this plan was written.

### 2.1 One signal handler for the whole run

The three `trap 'exit N'` lines (`:86–88`) become one handler, installed once and never replaced:

```sh
CLEANUP_T0=""    # $SECONDS when the cleanup started (or when the first signal asked for it); empty before
FINISHER=""      # the running shielded release (§2.2), for the handler to stop
on_signal() {    # $1 = the signal's exit status (130 INT, 143 TERM, 129 HUP)
  if [[ -z $CLEANUP_T0 ]]; then CLEANUP_T0=$SECONDS; exit "$1"; fi   # the first signal: the EXIT trap cleans up
  (( SECONDS - CLEANUP_T0 > 2 )) || return 0                          # a copy of the first signal: ignored
  echo "snapshot-gallery: cleanup stopped by a second signal (simpool status shows any lease left)" >&2
  if [[ -n $FINISHER ]]; then pkill -KILL -P "$FINISHER" 2>/dev/null || true; kill -KILL "$FINISHER" 2>/dev/null || true; fi
  exit "$1"
}
trap 'on_signal 130' INT; trap 'on_signal 143' TERM; trap 'on_signal 129' HUP
```

- The handler sets `CLEANUP_T0` itself before `exit`, so there is no moment between the first signal and the
  cleanup's first line in which a copy would still `exit` (the second window of §1).
- `cleanup()` starts with `trap - EXIT` only (the signal traps stay), then `[[ -n $CLEANUP_T0 ]] || CLEANUP_T0=$SECONDS`
  for a cleanup that a normal end or a failure started. As the skill's rule reads, the 2 s count from the cleanup's
  start whatever started it: a first signal in the first 2 s of a normal cleanup is ignored too, and the run ends with
  its own status a moment later.
- During the lock wait and before `trap cleanup EXIT` (`:206`) nothing changes: the first signal exits at once with
  130, 143 or 129 (`lock_wait_signalled` keeps passing).
- **The 2 s, measured with `$SECONDS`.** `/bin/bash` 3.2 has whole seconds only. `SECONDS - CLEANUP_T0 > 2` ignores
  every signal less than 2 s after the cleanup's start (the rule's promise) and stops the cleanup for every signal 3 s
  or more after it; between 2 and 3 s either may happen. (xFractal's `-ge 2` can stop the cleanup after 1.1 s.)

### 2.2 What must not be cut short runs shielded and is waited for

One helper, used by both branches of the cleanup (the pool's `simpool release` and the fallback's `release`):

```sh
finish() {   # runs "$@" with INT, TERM and HUP ignored (its children inherit that); returns its status
  local rc
  rm -f "$WORK/finish.rc"
  ( trap '' INT TERM HUP; rc=0; "$@" || rc=$?; echo "$rc" > "$WORK/finish.rc" ) &
  FINISHER=$!
  while kill -0 "$FINISHER" 2>/dev/null; do wait "$FINISHER" 2>/dev/null || true; done
  FINISHER=""
  rc="$(cat "$WORK/finish.rc" 2>/dev/null || true)"
  return "${rc:-1}"
}
```

- **Shielded**: an ignored signal stays ignored across `exec`, so a copy sent to the process group no longer kills
  `simpool release` or `simctl shutdown`. `simpool release` installs no handler of its own (only `acquire` does).
- **Waited for, in the background**: bash runs a trap only between foreground commands, so with the release in the
  foreground a later signal could not stop a hung release at all. `wait` returns at once on a trapped signal; the
  handler then ignores it (the loop waits again) or stops the cleanup: it kills the shielded command (KILL: it ignores
  the rest) and its direct children, and exits with the signal's status. The status goes through a file because a
  `wait` a signal interrupted does not return the command's own.
- In `cleanup()`: `finish simpool release "$LEASED" --app "$APP_BUNDLE_ID" || { echo "Could not give …"; status=1; }`
  and `elif [[ $KEEP == 0 ]] && ! finish release; then status=1; fi`. Messages, statuses and the order (lease back,
  then `rm -rf "$WORK"`, the gallery lock last through its holder) are unchanged.
- The cleanup's other foreground commands must not end it under `set -e` when a group signal kills them:
  `sleep 0.1 || true` in the wait loop (`:188`) and `rm -rf "$WORK" || true` (`:203`). Stopping `$CHILD` is unchanged
  (TERM, the grace, KILL); a later signal during the grace loop stops the cleanup between two `sleep 0.1`.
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
- `simpool release`: `STUB_RELEASE_SLOW=<seconds>` touches `$TMPDIR/releasing`, writes its pid, sleeps, then appends
  `simpool released <udid>` to the call log. "The lease was given back" is that **completed** line, not the call.
- `xcrun simctl shutdown`: with `STUB_SHUTDOWN_SLOW=<seconds>`, the same (a `shutting-down` file, then the state).
- New variables join `setup`'s `unset` list.

| Case | Signals | Proves | Red on today's script |
|---|---|---|---|
| `cleanup_ignores_repeated_signal` | TERM to the pid; 0.3 s later (the stub `xcodebuild` is still dying) TERM to the pid again | exit 143, `simpool released`, no "cleanup stopped" message, the lock held during the release and free after | the script dies in the grace loop: `simpool release` never called |
| `cleanup_ignores_back_to_back_signals` | `kill -INT` twice with nothing between | exit 130, `simpool released` (the window before the cleanup's first line; a regression pin, the old script may pass it by luck) | may pass |
| `cleanup_ignores_group_signal` | the script in its own session (as `holder_survives_group_signal`); TERM to the pid; once `releasing` exists, TERM to the group | exit 143, `simpool released`, no "Could not give simulator" | the stub release is killed: no `simpool released`; also proves the shield when run against a copy without `trap ''` |
| `cleanup_group_signal_in_grace_loop` | own session, `STUB_TEST_BLOCK=slow`; HUP to the pid; 0.3 s later HUP to the group | exit 129, `simpool released` (`sleep 0.1 || true`) | no release |
| `cleanup_stopped_by_later_signal` | `STUB_RELEASE_SLOW=30`; TERM; once `releasing` exists, TERM again at once (ignored: the script still runs 1 s later); 3.2 s after `releasing`, TERM | the script ends within 1 s of the last signal, exit 143, the message "cleanup stopped by a second signal", no `simpool released`, the stub release's pid gone, the lock free within 2 s | the second TERM already kills it: no message, wrong moment |
| `fallback_cleanup_ignores_repeated_signal` | no pool, `STUB_TEST_BLOCK=slow`; INT to the pid, 0.3 s later INT again | exit 130, the simulator's state `Shutdown`, the marker removed | the simulator stays `Booted`, the marker stays |

Signals are sent as the existing cases do (`python3 … signal.SIG_DFL … os.execv` for INT, `os.setsid()` for a group).
Every wait in the cases is a bounded poll (`wait_for`), the two fixed pauses are the 0.3 s and the 3.2 s above. The
cases join `ALL` after `holder_survives_group_signal`. The suite grows by about 12 s.

Existing cases that pin what must not change: `pool_signalled_*` (one signal: status, lease, lock),
`holder_survives_group_signal`, `lock_wait_signalled`, `fallback_run`, `pool_run`, `pool_build_fails`,
`pool_test_fails`.

**Red proof** (as APP-18's): the step's change is committed first; then the new cases run against the old script
through the harness's hook, the tree never touched:
`git show origin/main:scripts/snapshot-gallery.sh > "$TMPDIR/old.sh" && chmod +x "$TMPDIR/old.sh" && SNAPSHOT_GALLERY_SCRIPT="$TMPDIR/old.sh" scripts/test_snapshot_gallery.sh cleanup_ignores_repeated_signal cleanup_ignores_group_signal cleanup_group_signal_in_grace_loop cleanup_stopped_by_later_signal fallback_cleanup_ignores_repeated_signal`
— each case's first `FAIL` line is recorded. For the shield alone: a scratch copy of the new script with `trap '' INT
TERM HUP;` removed from `finish` must fail `cleanup_ignores_group_signal`.

**Gates** (`.claude/skills/develop/gates.md`). No compiled source changes, so no `xcodebuild` line runs.

- Step 1 gate: the six new cases by name plus `pool_signalled_int_test holder_survives_group_signal
  lock_wait_signalled fallback_run`, `bash -n scripts/snapshot-gallery.sh scripts/test_snapshot_gallery.sh`,
  `git diff --check`.
- Step 2 is docs-only: `git diff --check`, the skill's citations still resolve.
- One real interrupted run, by hand, because the stubs cannot show how the real `xcodebuild`, `buildlock` and
  `simpool` behave under a double signal: `BCHESS_SNAPSHOT_DD=<dd>/snapshots scripts/snapshot-gallery.sh --no-open
  --only settings &`, and once the log shows the test running, `kill -TERM <pid>; sleep 0.5; kill -TERM <pid>`. Expect
  exit 143, no "Could not give simulator" line, and `simpool status` showing no lease held by that pid.
- **Landing command:** `scripts/test_snapshot_gallery.sh && bash -n scripts/snapshot-gallery.sh scripts/test_snapshot_gallery.sh && git diff --check`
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
  inside the EXIT trap, `set -e` in a trap. The prototype covered pid twice, pid then group during the release, group
  then pid, a later signal, and a group signal in the grace loop; the six cases pin them.
- **A later signal leaves grandchildren**: stopping the cleanup kills the shielded subshell and its direct child
  (`simpool`, or `xcrun`); a `simctl` that one had started may finish by itself. Accepted: it is the user's explicit
  second stop, and the message points at `simpool status`.
- **Cosmetic:** when a group signal kills a `sleep 0.1` of the grace loop, bash may print one "Terminated: 15" line
  on stderr. Left as is.
- **Timing in the tests:** the pauses sit well inside their windows (0.3 s against a 1 s death and a 2 s rule; 3.2 s
  against the 3 s certainty), so a loaded Mac does not flip them; if `cleanup_stopped_by_later_signal` proves
  sensitive, lengthen its pause, never the script's rule.
- Rollout: scripts and a skill; nothing ships in the apps. Pull request risk: Low.

## 7. Decisions taken

- **The shield (`trap ''` around the release) on top of the shared rule**: the issue names a caller that signals the
  process group as the source of copies, and a group signal reaches the release itself.
- **`> 2` on `$SECONDS`**: every signal under 2 s is ignored for certain; one after 3 s stops for certain.
- **The 2 s count from the cleanup's start whatever started it** (the rule's wording, xFractal's behaviour).
- **A later signal kills the shielded release with KILL and exits with the signal's status**: nothing immune to TERM is
  left running behind the user's second stop.
- **`snapshot-mac.sh` untouched** (the issue's condition is not met).
- **Plan id APP-21**: the gallery-script plans are APP-12 and APP-18.
- **Two steps**: the script with its tests, then the skill.

## 8. Decision left open for Jean

None.

## 9. Review rounds

(filled in after the plan review)

## Steps

1. **The cleanup guard** — `scripts/snapshot-gallery.sh`: the single `on_signal` handler, `CLEANUP_T0`, `finish` around `simpool release` and the fallback's `release`, `|| true` on the cleanup's `sleep` and `rm`, the header comment; the stub changes and the six cases in `scripts/test_snapshot_gallery.sh`, with their red proof.
2. **The skill and the index** — `.claude/skills/preview-gallery/SKILL.md`: the "Not yet in BChess's script" note replaced by what the script does, the new cases in the lifecycle-tests list; the plan's row in `planning/README.md` updated at landing.
