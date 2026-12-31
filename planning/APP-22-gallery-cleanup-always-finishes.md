# APP-22 — Gallery script: the cleanup always finishes

Revision 4 (2026-12-31; r1 the first draft; r2 after Codex plan round 1: the KILL freezes the give-back first so no
late child escapes, a TERM-observing stub case, a later signal after a normal end, §2.6 worded to match the residual,
the landing command names the cases; r3 after Codex plan round 2: the give-back runs in its own process group and the
group is killed, which replaces r2's STOP and child list; a fallback case with a child started after the TERM; the
`hang-term` stub signals readiness itself; r4 after Codex plan round 3, no blocker: the mutation proof names the case
that still fails without `trap ''`, and §2.4 no longer claims a test for a leader that has gone). Status: Proposed 2026-12-31. Issue #103 ("Gallery script: the cleanup
always finishes"). Tooling only: `scripts/snapshot-gallery.sh`, its script tests and the `/preview-gallery` skill. No
app source, no string, no screen changes.

## 1. Problem, with evidence

The shared rule (`.claude/skills/preview-gallery/SKILL.md:192–196`): "**the cleanup always finishes**. Once it has
started it ignores every INT, TERM and HUP, so no later signal cuts the lease release short; a child that does not
stop is killed after a short grace (`BCHESS_SNAPSHOT_KILL_GRACE` seconds, default 10: TERM first, then KILL), so the
cleanup still ends. The first signal decides the exit status". The skill says what BChess's script does not do yet
(`:197–200`, "**Not yet in BChess's script** (issue #103)"). In `scripts/snapshot-gallery.sh` today (APP-21's shape):

1. **A later signal cuts the give-back short** (`:94–101`). `on_signal` ignores a signal within 2 s of the cleanup's
   start and, after that:

   ```sh
   (( SECONDS - CLEANUP_T0 > 2 )) || return 0
   echo "snapshot-gallery: cleanup stopped by a second signal (simpool status shows any lease left)" >&2
   if [[ -n $FINISHER ]]; then pkill -KILL -P "$FINISHER" 2>/dev/null || true; kill -KILL "$FINISHER" 2>/dev/null || true; fi
   exit "${SIGNALLED:-$1}"
   ```

   The running `simpool release` (or the fallback's `simctl shutdown`) is killed and the script exits, the lease still
   held or the simulator still booted with its marker.
2. **A give-back that hangs has no end of its own** (`:205–216`). `finish` waits for it for ever:
   `while kill -0 "$FINISHER" 2>/dev/null; do wait "$FINISHER" 2>/dev/null || true; done`. Only that second signal
   ends it.
3. **A failed give-back hides the signal's status** (`:221`, `:236–241`). `status=$SIGNALLED` is set at the top of
   `cleanup`, then a failed release or shutdown overwrites it with `status=1`: a run stopped with TERM exits 1, not 143.
4. **Measured while writing this plan** (twice, `/bin/bash` 3.2, the stubs): a TERM to the pid followed at once by an
   INT to the process group, 3.2 s into a slow release, leaves today's script **spinning for ever**: no "cleanup
   stopped" line, the release's subshell a zombie, `finish`'s loop turning on `kill -0` of it. One more reason to take
   the handler out of the cleanup.

What already holds and stays: no child holds a descriptor on the lock file; a running `xcodebuild`, `simpool acquire`
or boot gets TERM, then KILL after `BCHESS_SNAPSHOT_KILL_GRACE` s (`:222–231`); a signalled run whose give-back
succeeds ends with 130, 143 or 129; a signal during the lock's wait exits at once (`:95`).

`scripts/snapshot-mac.sh` leases nothing: its whole cleanup is `trap 'rm -rf "$WORK"' EXIT` (`:52`).

## 2. Design

All in `scripts/snapshot-gallery.sh`, about 35 lines changed, fewer lines after than before. A prototype of exactly
this shape was run under `/bin/bash` 3.2 against the lifecycle suite before this plan was written (§4, "Measured").

**What is different from APP-21.** APP-21 rejected "ignore every signal during the cleanup (`trap '' INT TERM HUP`)"
because the rule then asked that a later signal stops a hung release (`planning/APP-21-gallery-cleanup-signals.md:188–189`).
The rule now says the opposite: every signal is ignored and a grace ends a hang. So the design APP-21 called the
simplest is now the right one, and the 2 s clock, `FINISHER`, the status file and `finish`'s trap dance all go.

### 2.1 The handler: a flag before the cleanup, nothing after

`:85–101` become (`CLEANUP_T0` and `FINISHER` are deleted; `set_signal_traps`, `stop_if_signalled` and `wait_child`
stay as they are):

```sh
ARMED=0          # 1 from the line before `trap cleanup EXIT`
SIGNALLED=""     # the first signal's exit status (130 INT, 143 TERM, 129 HUP)
CHILD=""         # the running xcodebuild (or simpool acquire, simctl bootstatus), stopped by the cleanup
on_signal() {    # $1 = the signal's exit status
  [[ $ARMED == 1 ]] || exit "$1"          # the lock's wait, the fallback's wait: as today
  [[ -n $SIGNALLED ]] || SIGNALLED=$1     # the first signal: a flag, never an exit; any other one: nothing
}
```

Before the cleanup nothing changes for the first signal: the flag, then the run exits from its own flow
(`stop_if_signalled`, `wait_child`), so no `exit` runs inside the EXIT trap. A second signal between the first one and
the cleanup's start is ignored whenever it comes (today: only within 2 s).

### 2.2 The cleanup ignores the three signals for good

`cleanup`'s first statement after `local` is `trap '' INT TERM HUP` (it replaces `[[ -n $CLEANUP_T0 ]] || …`, `:219`).
From there the shell and **every child it starts** (the give-back, each `sleep 0.1`, `rm`, `pgrep`) ignore the three
signals: a signal to the pid or to the process group can cut nothing short, and no `wait` is interrupted. This is the
shield `finish` builds today around one command (`:208`, `:211`), moved to where it covers the whole cleanup. The
`CHILD` that was started before the cleanup (`xcodebuild` under `buildlock`, `simpool acquire`, `bootstatus`) keeps its
own default actions, so the cleanup's TERM still stops it.

### 2.3 One wait helper, used three times

```sh
gone_within() {  # $1 = pid, $2 = tenths of a second: 0 once the process is gone, 1 when it still runs after that long
  local i
  for (( i = 0; i < $2; i++ )); do
    kill -0 "$1" 2>/dev/null || return 0
    sleep 0.1 || true
  done
  ! kill -0 "$1" 2>/dev/null
}
```

It is today's grace loop (`:225–228`) with a name. Callers: the `CHILD` stop (`kill "$CHILD"`, then
`gone_within "$CHILD" $(( grace * 10 )) || kill -KILL "$CHILD"`, then `wait`: same behaviour as `:224–230`), the
give-back's grace, and the give-back's second between TERM and KILL (the group's leader is what is polled). The timer is this loop in the script's own shell:
no helper process a signal could kill, and its `sleep 0.1` children ignore the signals (§2.2), so a burst of group
signals cannot shorten the grace.

### 2.4 `finish`: the give-back gets the grace, then TERM, then KILL

`:202–216` become:

```sh
# Runs the give-back "$@" in the background, in its own process group (it inherits the cleanup's ignored INT, TERM and
# HUP), and gives it BCHESS_SNAPSHOT_KILL_GRACE seconds (10). One still running then gets TERM, and KILL a second
# later: the whole group, so whatever it started goes with it. Returns its status; 124 when it was stopped.
finish() {
  local pid rc=0 grace="${BCHESS_SNAPSHOT_KILL_GRACE:-10}"
  set -m                       # job control for this one start: the background job leads its own process group
  "$@" < /dev/null &
  pid=$!
  set +m
  if ! gone_within "$pid" $(( grace * 10 )); then
    echo "snapshot-gallery: giving the simulator back took more than $grace s; stopped" >&2
    kill -TERM -- "-$pid" 2>/dev/null || true
    gone_within "$pid" 10 || true
    kill -KILL -- "-$pid" 2>/dev/null || true     # always: the leader may be gone while a child of it still runs
    wait "$pid" 2>/dev/null || true
    return 124
  fi
  wait "$pid" || rc=$?
  return "$rc"
}
```

- The status comes from `wait` after the poll, as `wait_child` already does (`:106–108`); the `finish.rc` file existed
  only because a trapped signal interrupted `wait`, which cannot happen any more.
- **Its own process group** (r3; Codex round 2's two blockers). The fallback's give-back is a subshell running
  `release` (`:147–154`): `simctl shutdown`, then, when that fails, `STATE="$(simctl list devices booted)"`, an `xcrun`
  under a command-substitution shell. A list of direct children, read before or after a STOP, misses a child started
  late or one level down. A process group has neither problem: every process the give-back starts, at any depth and at
  any time, is in the group, and `kill -- -<pgid>` reaches them in one call. `set -m` around the one `&` makes the job
  its own group leader (pgid = `$pid`); `set +m` right after, so nothing else in the script runs under job control.
  **Checked for this revision** under `/bin/bash` 3.2.57 with `trap '' INT TERM HUP` set: the job's pgid is its pid and
  differs from the script's; TERM to the group is ignored by it (three processes still alive, one inside `$(…)`); KILL
  to the group leaves none; `wait` returns 137; a later plain `&` job is back in the script's group.
- A second gain: a signal sent to the script's process group (Ctrl-C, a caller's `kill -- -pgid`) no longer reaches
  the give-back at all. The inherited ignore stays as the second shield (a signal sent to the pid of the give-back).
- **TERM is sent first, as the rule says, but an ordinary give-back ignores it**: it was born with the three signals
  ignored, and neither `simpool release` nor `simctl` sets a TERM handler (`simpool` sets one in `acquire` only). So
  the stop relies on KILL, one second later. The TERM costs one second in the rare hung case and serves a tool that
  installs its own handler (the `hang-term` stub stands for one).
- The KILL is sent to the group even when the leader has gone during that second: a child it started may still run
  (no case pins that order: in `fallback_late_child_killed` the leader is still alive, waiting for its listing; the
  unconditional KILL is one line and costs nothing). A group with no member left makes `kill` fail, which is ignored.
- Out of reach, as for any group kill: a process that moves itself to another group or session. Neither `simpool`
  nor `simctl` does.

### 2.5 `cleanup`: the messages and the status

```sh
cleanup() {
  local status=$? rc=0
  trap '' INT TERM HUP
  trap - EXIT
  … the CHILD stop (§2.3) …
  if [[ $POOL == 1 ]]; then
    … read LEASED as today …
    if [[ -n "$LEASED" ]]; then
      finish simpool release "$LEASED" --app "$APP_BUNDLE_ID" \
        || { echo "Could not give simulator $LEASED back to the pool (simpool status)." >&2; status=1; }
    fi
  elif [[ $KEEP == 0 ]]; then
    finish release || rc=$?
    if [[ $rc != 0 ]]; then
      status=1
      # release prints this itself when the shutdown fails; a stopped one could not
      [[ $rc != 124 ]] || echo "Could not shut down $UDID; keeping $MARKER so a later --shutdown can retry." >&2
    fi
  fi
  [[ -z $SIGNALLED ]] || status=$SIGNALLED     # moved here from :221: the first signal decides, also after a failed give-back
  rm -rf "$WORK" || true
  exit "$status"
}
```

- A hung give-back that was stopped reads as a failed one: the same "Could not give simulator … back" (pool) or "Could
  not shut down …" (fallback) line as today, after the one line `finish` prints. An unsignalled run then exits 1, a
  signalled one 130/143/129.
- **State after a stopped give-back.** Pool: the lease is still recorded for the script's pid; the script exits right
  after, and the pool ends a lease whose process has exited (`simpool`'s own rule), so the simulator is free at the
  pool's next operation. Fallback: the marker stays, so `--shutdown` can retry, as the message says.
- **The lock** is released last and at once: the holder watches the script's pid (`scripts/gallery-common.sh:56–71`),
  not its children, so a grandchild a stopped give-back left behind cannot delay it.

### 2.6 What does not change

- A signal while the script waits for the lock, or in the fallback's wait for another simulator (`ARMED=0`): exit at
  once with the signal's status. A signal during `simpool acquire`, the boot, a build or a test: the flag, the child
  stopped with TERM then KILL, the lease given back, the signal's status.
- A signal that arrives once the cleanup of a run that **ended by itself** has run its `trap ''` (its second
  statement; the one-statement gap before it is §6's residual) is ignored and the run keeps its own status (0 after a
  good run). Today that holds for 2 s (`cleanup_after_normal_end`); now for the whole cleanup.
- `--shutdown` (`:156–161`) runs before `ARMED=1` and outside the cleanup: untouched.
- `scripts/snapshot-mac.sh`: untouched. Its cleanup removes a scratch folder and nothing else; the issue asks for the
  guard only if that cleanup gains something that must not be cut short, and it does not.
- `scripts/gallery-common.sh`, `BCHESS_SNAPSHOT_KILL_GRACE` (no new variable), `AGENTS.md` (no sentence there
  describes the 2 s rule).

### 2.7 Comments and the skill

- `scripts/snapshot-gallery.sh`: the block comment `:85–88` (its last sentence, "A copy within 2 s of the cleanup's
  start is ignored; a later one stops the cleanup.", becomes: once the cleanup has started every INT, TERM and HUP is
  ignored; a give-back that hangs is stopped after `BCHESS_SNAPSHOT_KILL_GRACE` s; the first signal decides the exit
  status), `finish`'s comment (§2.4), and one sentence in the header's pool paragraph (`:30–34`): a give-back that
  takes more than `BCHESS_SNAPSHOT_KILL_GRACE` seconds (10) is stopped and the run fails.
- `scripts/test_snapshot_gallery.sh`: the section comment `:1357` and `cleanup_after_normal_end`'s comment (`:1478`).
- `.claude/skills/preview-gallery/SKILL.md:195–200`: the sentence "In BChess's script the give-back … does not kill it
  either." stays; the "**Not yet in BChess's script** (issue #103) … not with the signal's status." note is replaced
  by: the give-back gets `BCHESS_SNAPSHOT_KILL_GRACE` seconds too, then TERM and, a second later, KILL; the run then
  says the simulator could not be given back and exits 1, or with the signal's status after a signal. `:238–240`: "a
  later signal stops a hung release" becomes "a later signal that still releases, a hung release stopped after the
  grace, the signal's status after a failed release", and the fallback list gains "a hung shutdown stopped after the
  grace".

## 3. Alternatives rejected

- **Keep the handler and make it return for every signal** (the smallest edit of `on_signal`). Children of a shell
  with a *trapped* signal are born with the default action: `finish` keeps its trap dance and its status file, every
  `sleep 0.1` of the grace can be killed by a group signal (a burst would shorten the grace), and `wait` is still
  interrupted. `trap ''` in the cleanup removes all four.
- **Kill the give-back and a list of its children** (r1: read before the TERM; r2: read after a STOP). Both miss a
  process: one started late, one under a command substitution, one forked while the STOP lands (Codex rounds 1 and 2).
  The process group (§2.4) has no list to get wrong. r1 rejected a process group because job control "changes how
  every background child is signalled"; scoped to the one start with `set -m` … `set +m` it changes nothing else
  (checked, §2.4).
- **Reset the give-back's signals so a real TERM stops it**: a signal sent to its pid would then kill it, and TERM
  first is already honoured for a tool that handles it.
- **KILL at once, no TERM**: honest about what works, but the rule says TERM first; it costs one second (§2.4).
- **A second variable for the give-back's grace**: no knob nobody will set; the issue names
  `BCHESS_SNAPSHOT_KILL_GRACE`.
- **The same guard in `snapshot-mac.sh`**: nothing to protect (§2.6).

- **Bound the fallback's `simctl shutdown` inside `release` instead of bounding `release` as a whole** (Codex round 1,
  "simpler"): `release` is also what `--shutdown` runs outside the cleanup, and its recovery listing would need its own
  bound; one bound around the whole give-back, with the freeze before the KILL (§2.4), covers every call `release`
  makes, the pool's release too, in one place.

## 4. Test plan

Script tests only, in `scripts/test_snapshot_gallery.sh`, on its stubs (no simulator, no build). No new entity, field
or screen.

**Stub changes** (`setup` `:19–123`, `pool_setup` `:125–161`; the new variable joins `setup`'s `unset` list, `:24`):

- `simpool release`: `STUB_RELEASE_SLOW=hang` writes `release.pid`, touches `releasing`, then
  `exec sleep 60 < /dev/null > /dev/null 2>&1` (the recorded pid is the hanging process itself).
- `xcrun simctl shutdown`: `STUB_SHUTDOWN_SLOW=hang` writes `shutdown.pid`, touches `shutting-down`, then
  `exec sleep 60`; `STUB_SHUTDOWN_FAIL=1` exits 1 with the state left `Booted` (so `release`'s listing still shows
  the simulator and it prints "Could not shut down").
- `simpool release`: `STUB_RELEASE_SLOW=hang-term` writes `release.pid`, then `exec /usr/bin/python3 -c …`: a process
  that installs its own TERM handler (Python can, although TERM was ignored when it started; a shell stub cannot trap
  a signal ignored at its start) and **only then** touches `releasing` itself, so the test never signals before the
  handler exists (Codex round 2). On TERM it writes the file `release.term` and exits 3; without one it sleeps 60 s.
- `xcrun simctl shutdown`: `STUB_SHUTDOWN_SLOW=term-fail` is the same Python process (readiness `shutting-down`
  touched after the handler): on TERM it touches `shutdown.termed` and exits 1, the state left `Booted`. And
  `xcrun simctl list devices booted`: when `shutdown.termed` exists and `STUB_LIST_HANG=1`, it writes `list.pid` and
  `exec sleep 60`. Together they are the late child: `release` goes on to its listing, inside `$(…)`, during the
  second after the TERM.
- Each hang case ends with `kill -KILL` of the recorded pid, so nothing is left if the script under test did not stop it.

**New cases** (each was run red on today's script and green on the prototype, §"Measured"):

| Case | What it does | Proves | Red today |
|---|---|---|---|
| `cleanup_survives_later_signal` | pool, own session, `STUB_TEST_BLOCK=1 STUB_RELEASE_SLOW=4.5 BCHESS_SNAPSHOT_KILL_GRACE=8`; TERM to the pid; once `releasing` exists, 3.2 s later, TERM to the pid | exit 143, `simpool released` (the release **completed**), no "cleanup stopped", no "Could not give simulator", the lock free after | `on_signal` `:97–100`: past 2 s it prints "cleanup stopped", kills the release and exits: no `simpool released` |
| `cleanup_survives_back_to_back_signals` | the same, but the later TERM to the pid is followed at once by INT to the group | the same | today's script never ends (§1.4): "did not end within 15 s" |
| `fallback_cleanup_survives_later_signal` | no pool, own session, `STUB_TEST_BLOCK=1 STUB_SHUTDOWN_SLOW=4.5 BCHESS_SNAPSHOT_KILL_GRACE=8`; INT to the pid; once `shutting-down` exists, 3.2 s later, TERM to the **group** | exit 130, the state `Shutdown`, the marker removed | the same lines kill the shutdown: the state stays `Booted`, the marker stays |
| `cleanup_hung_release_killed_after_grace` | pool, `STUB_TEST_BLOCK=1 STUB_RELEASE_SLOW=hang BCHESS_SNAPSHOT_KILL_GRACE=2`; TERM to the pid; once `releasing` exists, a TERM 0.5 s later (ignored) | the script ends 2 to 5 s after `releasing` (the grace, not the signal, ends it), exit 143, "giving the simulator back took more than 2 s", "Could not give simulator", the stub release gone, the lock free | `finish` `:212` waits for ever (and the extra TERM is "a copy"): "did not end within 15 s" |
| `cleanup_hung_release_after_normal_end` | the same helper with no signal: a run that ends by itself, then a hung release (and the ignored TERM) | the same, with **exit 1** and `CHECK OK` reached | the same hang |
| `cleanup_hung_release_gets_term_first` | pool, `STUB_TEST_BLOCK=1 STUB_RELEASE_SLOW=hang-term BCHESS_SNAPSHOT_KILL_GRACE=2`; TERM to the pid | the file `release.term` exists (TERM reached the give-back before any KILL), the script ends within 2 to 4 s of `releasing`, exit 143, "giving the simulator back took more than 2 s", "Could not give simulator" | `finish` `:212` waits for ever; and an implementation that only KILLs leaves no `release.term` |
| `cleanup_after_normal_end_later_signal` | the `later_signal` helper with no first signal: the run ends by itself (`CHECK OK`), then TERM to the pid 3.2 s into the 4.5 s release | exit **0**, `simpool released`, no "cleanup stopped" | `on_signal` `:97–100`: past 2 s the release is killed and the script exits 143; it also fails an implementation that keeps the 2 s cutoff for unsignalled runs |
| `fallback_late_child_killed` | no pool, own session, `STUB_TEST_BLOCK=1 STUB_SHUTDOWN_SLOW=term-fail STUB_LIST_HANG=1 BCHESS_SNAPSHOT_KILL_GRACE=2`; TERM to the pid | the script ends 3 to 6 s after `shutting-down`, exit 143, `list.pid` exists (the listing did start after the TERM) and that process is **gone**, "Could not shut down … keeping <marker>", the marker kept | `finish` `:212` waits for ever (no grace, so no TERM, so the shutdown never ends); and an implementation that kills the give-back and a list of its children leaves the listing alive (it is a grandchild, started after the TERM) |
| `fallback_hung_shutdown_killed_after_grace` | no pool, own session, `STUB_TEST_BLOCK=1 STUB_SHUTDOWN_SLOW=hang BCHESS_SNAPSHOT_KILL_GRACE=2`; HUP to the pid | ends 2 to 5 s after `shutting-down`, exit 129, "Could not shut down … keeping <marker>", the marker kept, the stub shutdown gone, no `simctl` call after the stop (`simctl list devices booted` is in the call log twice, as in a run without the hang) | the same hang |
| `cleanup_failed_release_keeps_signal_status` (replaces `cleanup_failed_release_after_signal`) | pool, `STUB_RELEASE_FAIL=1`; one run each for INT, TERM and HUP to the pid; then one run with no signal | 130, 143, 129, each with "Could not give simulator"; without a signal exit 1 and the same line | `:237` sets `status=1` after `:221`: all three exit 1 (the unsignalled part is a pin, green today) |
| `fallback_failed_shutdown_keeps_signal_status` | no pool, `STUB_SHUTDOWN_FAIL=1`; TERM to the pid; then one run with no signal | 143, "Could not shut down", the marker kept; without a signal exit 1 | `:241`: exit 1 (the unsignalled part is a pin) |

The hanging `sleep` stubs cannot tell TERM-then-KILL from KILL alone (both end inside the window); the `hang-term`
case is what pins "TERM first" (Codex round 1). The three later-signal pool cases share one helper (`later_signal <case> <first signal or empty> pid|both <status>`), the two hung-release cases another
(`hung_release <case> <signal or empty> <status>`). They use the existing helpers (`start_signalled`, `await`, `send`,
`end_status`, `not_running`, `out_has`, `wait_for`, `lock_free`). The 3.2 s pause is APP-21's (past today's 3 s
certainty); the grace of 8 leaves the 4.5 s release room on a loaded Mac; the hang cases use a grace of 2 so the 2 s
lower bound is not within `$SECONDS`' rounding.

**Existing cases that change:**

- `cleanup_stopped_by_later_signal` (`:1454–1476`) is **deleted**: it pins the behaviour the issue removes.
- `cleanup_failed_release_after_signal` (`:1491–1501`) is **replaced** (table): it pinned exit 1 after a signal.
- `cleanup_ignores_group_signal` (`:1412`) and `cleanup_after_normal_end` (`:1481`) run a 2 s release under the
  suite's default grace of 1 (`:22`): the grace would now stop that release. Each gets `BCHESS_SNAPSHOT_KILL_GRACE=5`
  on its `start_signalled` line, nothing else. (Measured: they are the only two existing cases the prototype breaks.)
- `ALL` (`:1744–1750`): the two names out, the eleven in.

**Existing cases that must stay green unchanged**: every other one, in particular `pool_signalled_*`,
`holder_survives_group_signal`, `cleanup_ignores_repeated_signal`, `cleanup_first_signal_wins`,
`cleanup_group_signal_in_grace_loop`, `cleanup_signal_while_lease_is_granted`, `fallback_boot_signalled`,
`fallback_cleanup_ignores_repeated_signal`, `lock_wait_signalled`, `lock_held_and_released`, `lock_not_inherited`,
`orphan_frees_lock_gallery`, `fallback_run`, `pool_run`.

**Red proof** (tests first; the hook keeps the tree untouched): write the stub changes and the eleven cases, then run
them against today's script and record each case's first `FAIL` line:
`git show origin/main:scripts/snapshot-gallery.sh > "$TMPDIR/old.sh" && chmod +x "$TMPDIR/old.sh" && SNAPSHOT_GALLERY_SCRIPT="$TMPDIR/old.sh" scripts/test_snapshot_gallery.sh cleanup_survives_later_signal cleanup_survives_back_to_back_signals fallback_cleanup_survives_later_signal cleanup_hung_release_killed_after_grace cleanup_hung_release_after_normal_end fallback_hung_shutdown_killed_after_grace cleanup_failed_release_keeps_signal_status fallback_failed_shutdown_keeps_signal_status cleanup_hung_release_gets_term_first cleanup_after_normal_end_later_signal fallback_late_child_killed`
(about two minutes: six of them wait out `end_status`'s 15 s). Then one mutation of the **new** script through the same
hook: `cleanup` without its `trap '' INT TERM HUP` line must fail `cleanup_after_normal_end_later_signal` (the handler
then takes the late TERM for a first signal and a good run exits 143, not 0). It no longer fails
`cleanup_ignores_group_signal`: the give-back is in another process group, so a group signal cannot reach it either
way (Codex round 3). What that one line still buys: the status of a run that ended by itself, grace `sleep`s a burst
of group signals cannot cut, and a `wait` no signal interrupts.

**Measured for this plan** (2026-12-31, a scratch copy of `scripts/`, nothing in the tree): the eight cases red on
today's script with the reasons of the table, green on the prototype (31 s for the eight); the repo's unchanged suite
against the prototype fails only the four existing cases named above; the two slow-release cases pass again with the grace of 5, and the
mutation fails `cleanup_ignores_group_signal` as said. The three cases r2 and r3 added were not in that measurement, and the prototype killed a list of children, not a
process group: the implementer records the three red runs with the others, and one more mutation proof, `finish`
with `kill -KILL "$pid"` instead of the group kill must fail `fallback_late_child_killed`.

**Gates** (`.claude/skills/develop/gates.md`). No compiled source changes, so no `xcodebuild` line runs.

- Step 1 gate: the eleven new cases by name plus `cleanup_ignores_repeated_signal cleanup_first_signal_wins
  cleanup_ignores_group_signal cleanup_group_signal_in_grace_loop cleanup_signal_while_lease_is_granted
  cleanup_after_normal_end fallback_boot_signalled fallback_cleanup_ignores_repeated_signal pool_signalled_int_acquire
  pool_signalled_int_test pool_signalled_hup_build holder_survives_group_signal lock_wait_signalled fallback_run
  pool_run`, then `bash -n` on each of the two scripts (one file per call) and `git diff --check`.
- Step 2 is docs-only: `git diff --check`, the skill's citations still resolve.
- No by-hand run is required: the change is in the script's own shell, and the stubs stand in for the tools exactly
  where the behaviour differs (a slow, a hung and a failing give-back). §6 names what only a real pool could show.
- **Landing command:** `scripts/test_snapshot_gallery.sh cleanup_survives_later_signal cleanup_survives_back_to_back_signals fallback_cleanup_survives_later_signal cleanup_hung_release_killed_after_grace cleanup_hung_release_after_normal_end cleanup_hung_release_gets_term_first cleanup_after_normal_end_later_signal fallback_hung_shutdown_killed_after_grace fallback_late_child_killed cleanup_failed_release_keeps_signal_status fallback_failed_shutdown_keeps_signal_status && scripts/test_snapshot_gallery.sh && bash -n scripts/snapshot-gallery.sh && bash -n scripts/test_snapshot_gallery.sh && git diff --check`
  (the eleven cases by name, so a name missing from the script fails the line rather than being skipped with `ALL`; then
  every case, ending with `all lifecycle checks passed`; no device: the cases run on stubs).

## 5. Invariants

- **I1 — Files keep opening.** Not applicable: no game file is read or written.
- **I2 — A search result only lands on its position.** Not applicable: no app code.
- **I3 — The engine stays portable.** Not applicable.
- **I4 — The UCI tool keeps working.** Not applicable.
- **I5 — Private and offline.** Holds: no network, no new API use.

## 6. Risks and rollout

- **File-format compatibility:** none. **A real device:** not needed.
- **A slow but healthy give-back is stopped at 10 s.** A plain `simpool` call takes about 0.2 s on this Mac (`simpool status`, timed), but `release` also takes the
  pool's lock and reaps (shutting down idle simulators, retiring one whose spec moved),
  and it writes its state only at the end; a fallback `simctl shutdown` can take several seconds on a loaded Mac. A
  give-back stopped at the grace makes a good run exit 1 with "Could not give simulator … back"; the pool then frees
  the lease by itself (the script's pid is gone), and the fallback's marker lets `--shutdown` retry. This is the
  rule's and the issue's choice ("a short grace"); `BCHESS_SNAPSHOT_KILL_GRACE` raises it for one run.
- **The worst-case cleanup** is now bounded: the grace for the running child, the grace plus one second for the
  give-back (21 s by default). Before, it had no bound.
- **Ctrl-C can no longer end a cleanup.** That is the rule. Only KILL does; the lock holder then frees the lock within
  a second and the pool frees the lease, as today.
- **Everything a stopped give-back started is killed with it** (its process group), so nothing of it holds the
  script's output after the exit. Only a process that left the group would survive (§2.4).
- **Job control for one start** (`set -m` … `set +m`): the give-back reads `/dev/null`, so being a background group
  cannot stop it on terminal input; a terminal with `tostop` set would stop a background group that writes to it, and
  the grace then ends it like any hang. Bash may print a job line for it ("[1]+ Killed: 9"): cosmetic.
- **Bash 3.2**: `trap ''` inside the EXIT trap, `wait` for the status after a `kill -0` poll, a function run with
  `&`, and `set -m` around it. The first three are in the prototype the suite ran against (`wait_child` already relies
  on the second); the fourth was checked by itself (§2.4) and is pinned by `fallback_late_child_killed`.
- **One residual, as in APP-21:** a signal between the EXIT trap's start and `trap ''` (one statement) sets the flag
  on a run that ended by itself, which then exits with the signal's status after a complete cleanup. Harmless.
- **Timing in the tests:** every signal is sent after a visible state; the fixed pauses are the 3.2 s of the later
  signal and the 0.5 s before the ignored TERM. The suite grows by about 25 s (the deleted case took 4 s).
- Rollout: scripts and a skill; nothing ships in the apps. Pull request risk: Low.

## 7. Decisions taken

- **`trap '' INT TERM HUP` at the cleanup's start**, instead of a handler that returns: the rule's own words ("it
  ignores every INT, TERM and HUP"), and children inherit it (§3).
- **The give-back's grace is `BCHESS_SNAPSHOT_KILL_GRACE`**, counted from its start; then TERM, and KILL one second
  later (a fixed second, no knob). The issue names the variable; the rule says TERM first.
- **The give-back keeps its shield, so TERM is in practice a formality and KILL does the work** (§2.4).
- **A stopped give-back reports like a failed one**: today's two messages, plus one line saying it was stopped after
  the grace. `finish` returns 124 for it.
- **A signal during the cleanup of a run that ended by itself is ignored and does not change the status** (the rule is
  silent on the status; today's behaviour within 2 s, kept).
- **A second signal before the cleanup starts is ignored whenever it comes**; the first one's status stays.
- **The give-back runs in its own process group and the group is killed** (r3), not a list of its children.
- **Implementation review round 1 (Codex):** the unused `i` and the stale comment fixed; the finding that KILL can follow a leader's early exit within the second is rejected: the TERM second is for a tool that handles TERM itself, the group KILL is unconditional by design (§2.4), and a descendant of an exited leader is not promised a grace.
- **Review round 3 (Codex), no blocker, `substantive: no`, both accepted:** the mutation proof's case, §2.4's claim.
- **Review round 2 (Codex), all accepted:** the STOP that may land after a fork and the listing under a command
  substitution (both blockers, answered by the process group), a fallback case whose late child must be gone, the
  `hang-term` readiness.
- **Review round 1 (Codex), all accepted but one:** the late-child race (blocker), the TERM-observing case, the later
  signal after a normal end, §2.6's wording, the landing command's names. Rejected: bounding the shutdown inside
  `release` (§3). `gone_within` and `wait_child` are the existing code the reviewer names; §2.3 and §2.4 already say so.
- **`snapshot-mac.sh` untouched** (the issue's condition is not met).
- **No by-hand interrupted run** this time (§4, Gates).
- **Plan id APP-22**, the next free number; two steps: the script with its tests, then the skill and the index.
- **The APP-21 row of the index is brought up to date in step 2** (it still says Proposed; it landed with PR #102).

## 8. Decision left open for Jean

None.

## Steps

1. **The cleanup always finishes** — `scripts/test_snapshot_gallery.sh` first: the `hang`, `hang-term`, `term-fail`, `STUB_LIST_HANG` and `STUB_SHUTDOWN_FAIL` stub modes, the eleven new cases, `cleanup_stopped_by_later_signal` deleted, `cleanup_failed_release_after_signal` replaced, the grace of 5 on the two slow-release cases, `ALL`, the two comments; the red proof on today's script. Then `scripts/snapshot-gallery.sh`: `on_signal` as a flag only, `gone_within`, `trap '' INT TERM HUP` at the cleanup's start, `finish` with the give-back in its own process group and the grace (TERM, then KILL, to the group), the status line moved after the give-back, the fallback's message for a stopped shutdown, the three comments; the mutation proof and the step gate.
2. **The skill and the index** — `.claude/skills/preview-gallery/SKILL.md`: the "Not yet in BChess's script (issue #103)" note replaced by what the script does, the lifecycle-tests sentence; `planning/README.md`: this plan's row updated at landing, the APP-21 row marked implemented (PR #102) with its 2 s rule superseded by APP-22.
