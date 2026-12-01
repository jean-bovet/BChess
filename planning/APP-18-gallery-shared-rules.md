# APP-18 — Gallery scripts: one run per repo, an honest done line, a boundary line that gates

Revision 2 (2026-12-01; r2, review round 1: `xcodebuild` inherits the lock so it outlives a killed script, the counters' window and what zeros prove stated, library and per-key tests, lock tests for an active run, red proof per `gates.md`; r1 the first draft). Issue #54 ("Preview gallery scripts: bring them up to the shared rules"), its three boxes.
Tooling only: the two gallery scripts, the page script, their script tests, the two gallery test targets and the
`/preview-gallery` skill. No app source, no string, no screen changes.

## 1. Problem, with evidence

`.claude/skills/preview-gallery/SKILL.md` was synced with the shared rules on 2026-11-19 and now describes behaviour the
scripts do not have. It says so itself at lines 109–113 ("Not yet in this repo's scripts (owed; never claim them in a
report)"), 125–128, 131–135 and 285–287.

1. **No lock.** `scripts/snapshot-gallery.sh` goes from its options straight to the pool lease (`:219–240`) or to the
   fallback's own simulator (`:93–158`); `scripts/snapshot-mac.sh` goes straight to `xcodebuild` (`:56–67`). Nothing
   keeps two checkouts apart, and both default to the **same** DerivedData folder
   (`BChess-snapshots`, `snapshot-gallery.sh:82`, `snapshot-mac.sh:43`): `buildlock` serializes each `xcodebuild`
   command, not the build-then-test pair, so worktree B's build can land between worktree A's build and A's test, and A
   then renders B's tree.
2. **The done line says too little.** `scripts/preview-gallery.py:353` prints only `CHECK OK [en]: <n> cards, …`: a
   skipped card is visible only as the test's `gallery: skipped <slug>: <why>` line in the forwarded log
   (`BChessGalleryTests/SnapshotGalleryTests.swift:50`). A partial import prints `imported N image(s) into previews/`
   (`preview-gallery.py:144`) whether it replaced the gallery or two cards of it.
3. **The boundary line is a fixed echo.** `snapshot-gallery.sh:284` and `snapshot-mac.sh:92` print
   `network: none (I5)` whatever happened; the script test even pins that text (`scripts/test_snapshot_gallery.sh:896`).
   Neither snapshot test prints a `gallery: boundaries …` line (`SnapshotGalleryTests.swift:26–69`,
   `BChessMacGalleryTests/MacSnapshotGalleryTests.swift:17–43`), so the report's "network-call count" (skill, § Report)
   is a note nobody measured.

The sister repos closed the same issue (Folio #64, Makor #45, xFractal #12, Unit #45); this plan takes their answers
where BChess's scripts allow it and says where it differs.

## 2. Design

One new sourced file, `scripts/gallery-common.sh`, holds the two shell pieces both scripts need (the lock and the
boundary gate): two callers each, the same way `scripts/languages.sh` is shared (`snapshot-gallery.sh:64`,
`snapshot-mac.sh:40`). It is sourced, not merged into `languages.sh`, because that file's name and header are about
languages.

### 2.1 One gallery run per repo (box 1)

Folio's design (PR #64), not the `lockf` re-exec wrapper of Makor, xFractal and Unit: BChess has no wrapper today, and
Folio's plan review showed what the wrapper costs (a signal can end the lock holder before the run's cleanup gave the
lease back; a `SIMULATOR_UDID` caller's lease is held through the wait).

`take_gallery_lock` in `gallery-common.sh`:

- **Where.** `flock(2)` on `snapshot-gallery.lock` in the shared git directory,
  `git rev-parse --path-format=absolute --git-common-dir`, so every worktree of the repo (Orca's included) meets on one
  file. Not a git checkout (a zip of the public repo): `${TMPDIR:-/tmp}/bchess-snapshot-gallery.lock`, next to the
  fallback's marker (`snapshot-gallery.sh:108`). `BCHESS_SNAPSHOT_LOCK` overrides the path (the script tests set it; the
  name follows `BCHESS_SNAPSHOT_DD` and `BCHESS_SNAPSHOT_KILL_GRACE`).
- **One lock for both scripts.** An iPhone, iPad or Duo run and a Mac run exclude each other too: they share the
  DerivedData folder, and the issue asks for one gallery run per repo. `/testflight` already runs them one after the
  other.
- **How.** The script opens the file on its own descriptor 9 (`exec 9>>"$LOCK"`) and takes the lock with a one-line
  `python3` `fcntl.flock(9, LOCK_EX | LOCK_NB)` (exit 0 taken, 75 held, 1 could not try). `python3` is already required
  by both scripts (`now`, `elapsed`, the page script). The lock belongs to the open file, so it lasts as long as any process
  holds that descriptor: the script **and every `xcodebuild` it started** (they inherit descriptor 9, see "Who inherits
  it"). There is nothing to release by hand. What holds, exactly (r2):
  - a normal end, a failure, or INT/TERM/HUP of `snapshot-gallery.sh`: its cleanup stops the running `xcodebuild`
    (TERM, then KILL, then `wait`, `:168–177`) and gives the lease back, then the process ends: **released last**;
  - `KILL` of either script, or TERM/HUP of `snapshot-mac.sh` (no traps, `xcodebuild` in the foreground, `:63`): the
    script is gone at once, the orphaned `buildlock`/`xcodebuild` goes on using the DerivedData folder **and goes on
    holding the lock** until it ends. No cleanup runs in that case (as today: the lease is left to the pool, the Mac
    work folder stays); the lock is the one thing that still holds.
  A `lockf`
  command on the same file contends with it (same kernel lock), so the sister repos' check
  `lockf -k -s -t 0 <file> true` reads it.
- **Bounded wait.** Held: print `snapshot-gallery: waiting for another gallery run (up to <n> s): <holder>`, retry once
  a second for `BCHESS_SNAPSHOT_LOCK_WAIT` seconds (default 600; not a number: exit 2), then
  `snapshot-gallery: another gallery run still holds the lock after <n> s: <holder>` on stderr and **exit 75**. The
  pause is `sleep 1 9>&- & wait $!`, so a signal ends the wait at once.
- **The holder.** After taking the lock the script writes `pid <pid> · <checkout> · since <YYYY-MM-DD HH:MM:SS>` into
  the lock file (a separate open; truncating it does not touch the lock). A waiting run prints the file's first line,
  or `holder not recorded`; when the recorded pid is no longer alive (`kill -0`) it adds
  `(that run has ended; a build it started still holds the lock: lsof <lock file> names it)`. The file lives in `.git`, never in the tree, so the absolute path in it is not published.
- **A caller's simulator never waits.** With `SIMULATOR_UDID` set the caller already holds a lease the script cannot
  give back: a held lock is exit 75 at once, the message ending `(not waiting: the caller holds a simulator)`.
- **Who inherits it (r2, the review's blocker).** The lock must outlive the script exactly as long as something it
  started still uses the shared DerivedData folder. So `buildlock`/`xcodebuild` **inherit** descriptor 9
  (`run_xcodebuild`, `:205,207`; the Mac's `:63`: no redirection, which is also less code), and so do the short
  foreground tools (`python3`, the page script and its `swift` helper, `grep`, `awk`). Descriptor 9 is closed (`9>&-`)
  only for what may outlive the run **without** touching the build folder: `simpool acquire` and `release`
  (`:182,229`; a pool tool may leave a helper behind), the fallback's `xcrun simctl` calls (one
  `simctl() { xcrun simctl "$@" 9>&-; }` helper, all eight foreground: a simulator left booted by `--keep-booted` must
  not hold the lock), `open` (`:287`, mac `:94`) and the wait's `sleep`. `caffeinate` starts before the lock in both
  scripts (`:41`, mac `:26`) and stays there.
- **A process `xcodebuild` leaves behind.** Simulator and test services are started through launchd and inherit
  nothing. A process `xcodebuild` forks itself (its build service, the Mac test host) inherits the descriptor; if one
  outlived `xcodebuild`, the lock would stay held until it ends. That errs on the safe side (the next run waits, then
  exits 75 with the "that run has ended" note; it never interleaves), and it is **measured, not assumed**: the landing
  gate's runs check that the lock is free within 10 s of each real run's end, and `lsof <lock file>` names whatever
  holds it otherwise (§4). A process that keeps it for good is a finding for Jean before landing, not something to
  paper over by closing the descriptor for `xcodebuild`.

Placement:

- `snapshot-gallery.sh`: after the options, device and languages are validated (`:76`, so every exit 2 stays "before a
  lease" and before the lock) and **before** the pool detection, the fallback's simulator listing, its 10-minute wait
  for another simulator and the lease. `--shutdown` takes no lock (it renders nothing). The three signal traps
  (`:192–194`) move above the lock call, so INT, TERM and HUP during the wait exit 130, 143 and 129 with nothing to
  clean up; the `EXIT` trap stays where it is.
- `snapshot-mac.sh`: after `parse_languages` (`:41`), before the work folder and the first `xcodebuild`. Its signal
  handling is unchanged (none of its own; the default disposition ends the wait, and an `xcodebuild` it leaves running
  keeps the lock, above). Giving it `snapshot-gallery.sh`'s child supervision is rejected in §3.
- The comment at `snapshot-gallery.sh:236` ("Exit 1, not simpool's 75 …") gains the second reason: 75 now means the
  gallery lock's wait ran out.

### 2.2 The done line (box 2)

In `scripts/preview-gallery.py`, the one place that knows the manifest (xFractal's and Makor's wording):

- `do_check` (`:353`): after `CHECK OK [en]: …`, one line `<slug> skipped: <why>` per manifest entry with a `skipped`
  reason, in manifest order. Nothing more on `CHECK FAILED`.
- `do_import` (`:144`) with `--partial`: the line ends
  `: <r> card(s) rendered, <k> kept from earlier imports`. `r` = manifest entries with at least one PNG in the imported
  folder; `k` = entries not skipped on this pass, not among the `r`, with at least one image already in the gallery
  folder. A full import and a language import (`do_import_language`) print what they print today.

Both scripts already forward the page script's output, so they need no change for this box.

### 2.3 A boundary line that is measured, and gates (box 3)

**What is measured** — one shared file, `BChessGalleryTests/GalleryBoundaries.swift` (Foundation only; compiled by both
gallery targets like `GalleryFixtures.swift`), modelled on xFractal's `GalleryBoundaries`:

- `GalleryNetworkBoundary: URLProtocol` — while registered it counts and refuses (`URLError(.notConnectedToInternet)`)
  every `http`/`https` request that reaches `URLSession.shared`.
- `@MainActor final class GalleryBoundaries` — `init(defaults: UserDefaults = .standard, library: URL = .documentsDirectory)`
  reads the two real stores and registers the network boundary; `end() -> Counters` reads them again, unregisters and
  returns the counters; `cancel()` unregisters (for a `defer`, so a run that throws leaves nothing registered).
  `Counters.line` is `gallery: boundaries settings=<n> library=<n> network=<n>`.
  - `settings`: how many of the app's saved keys hold another value in `UserDefaults.standard` at the end than at the
    start. The keys (`GalleryBoundaries.savedKeys`): `AppSettings.showCoordinatesKey`, `.showLegalMovesKey`,
    `.highlightLastMoveKey`, `.themeKey`, `AppSettings.newGameKeys` (`Shared/Model/AppSettings.swift:39–50`), and the
    three the app names by literal: `"showEngine"`, `"showEngineStatistics"` (`Shared/Views/ContentView.swift:30–31`),
    `"lastOpenedGame"` (`Shared/Model/GameLibrary.swift:37`). Every scenario reads and writes the scratch suites
    (`GalleryScenarios.defaults`, `GalleryFixtures.swift:54`), so a change here means a scenario, or the host, wrote
    the real preferences.
  - `library`: how many top-level entries of the app's Documents folder (`URL.documentsDirectory`, the iPhone's real
    game library, `GameLibrary.documents`, `GameLibrary.swift:40`) were added, removed or modified (name, modification date and size). The scenarios' libraries live in scratch folders (`GalleryScenarios.swift:167,193,200`) and the
    host launches with `-uiTestingFreshLibrary` (`Shared/BChessUIApp.swift:20–23`).
  - `network`: the requests the boundary refused in between.
- **iOS pass** (iPhone, iPad, Duo; `SnapshotGalleryTests.renderEveryScenarioInLightAndDark`): the measurement starts
  before the first scenario and ends after the manifest is written; the test prints the line, then
  `#expect(counters == zero)`. Stores: the simulator app's preferences and its Documents folder.
- **Mac pass** (`MacSnapshotGalleryTests.renderEveryMacScenarioInLightAndDark`): the same code, started on the test's
  first line, **before** `closeTheHostsWindows()` (r2: the window never starts later than the test). Stores: the real, sandboxed Mac app's preferences in its container (the host is the real
  app) and the container's Documents folder. The Mac app is document-based and saves nothing there, so `library` is 0
  by construction; it is the same code, not a second meaning.
- BChess saves without a debounce (`@AppStorage`, `NewGame.remember(in:)`, `GameLibrary.save`), so `end()` does not
  wait (xFractal's drain is not needed).
- **What zeros prove, and what they do not (r2).** The window is the render test, first line to last, on both
  passes: the scenarios, and whatever the host app does while they render. The existing isolation is
  `GalleryScenarios.defaults` and the scratch libraries (`GalleryFixtures.swift:54–67`,
  `GalleryScenarios.swift:124–127,167–200`); the boundary adds **detection** around it, it isolates nothing itself.
  It does **not** cover the host's launch, which runs before any test can start: on iOS `BChessUIApp.init` removes
  `showEngine` and the five New Game keys from the simulator app's real preferences (`Shared/BChessUIApp.swift:25–29`,
  under `-uiTestingFreshLibrary`, which the scheme passes); on the Mac it only registers a default (`:38`, nothing
  saved). Those launch writes are known, deliberate and outside the count; no measurement window in a hosted test can
  include them, and the start is never moved later to hide a write. So the line says "the render changed none of the
  app's saved settings, no entry of its Documents folder, and sent no request on the shared session", not "the run
  never touched the real preferences".
- **Not seen**, said in the type's comment: a session with its own configuration (the app has no `URLSession` at all),
  a saved key added later and not added to `savedKeys`, a write that puts the same value back, a write after the test.
  The counters catch a leak, not an adversary.

**Where the line is read** — `require_boundary_line <log> <label>` in `gallery-common.sh`, called by both scripts per
language run, after the "no scenario was rendered" check (`snapshot-gallery.sh:274`, `snapshot-mac.sh:72`) and
**before** the import:

- the log must hold at least one line starting `gallery: boundaries`, and every such line must be exactly
  `gallery: boundaries settings=0 library=0 network=0`;
- **absent** (an older test, a crash before the end), **malformed** (a missing counter, `settings=00`, trailing text)
  or **non-zero**: the script prints
  `the boundary line 'gallery: boundaries settings=0 library=0 network=0' is missing or a counter is not zero [<lang>]: <the line | no line>`
  and exits 1 through its `fail` (the log is kept; nothing is imported, no check runs; the lease is released by the
  exit trap as on any failure);
- the line itself reaches the output through the existing `^gallery: ` forwarding (`snapshot-gallery.sh:272`,
  `snapshot-mac.sh:70`); the two fixed `echo "network: none (I5)"` lines are deleted.

The test's own `#expect` fails a crossed boundary too (the run then fails on the test status); the script's gate is
independent of it, as in the sister repos.

**Project.** `BChessGalleryTests` globs its folder (`project.yml:179–180`); `BChessMacGalleryTests` lists the shared
file by path (`project.yml:197–199`), so `project.yml` gains `- path: BChessGalleryTests/GalleryBoundaries.swift`
there, then `xcodegen generate`, both committed. `BChess.xcodeproj` is never edited by hand.

### 2.4 The skill and the working agreement

`.claude/skills/preview-gallery/SKILL.md`: the "Not yet in this repo's scripts" paragraph (109–113) is replaced by
what the scripts do (lock file, wait, exit 75, the two variables; the done lines; the boundary line and what each
counter measures on each pass); the parentheses at 125–128, 134–135 and 286–287 go; the lifecycle-test list (170–177)
names the new cases; "Hermetic by construction" (367–368) and § Report say the report quotes the
`gallery: boundaries …` line instead of `network: none (I5)`. `AGENTS.md` § Build and test, "Builds and simulators":
one sentence (one gallery run per repo at a time; a second one waits, then exits 75 naming the holder).

## 3. Alternatives rejected

- **The `lockf` re-exec wrapper** (Makor, xFractal, Unit): `lockf` does not pass signals on, so the wrapper needs
  signal forwarding, a guard variable and a marker; Folio's review found two blockers in that shape. Starting from no
  wrapper, the script holding the descriptor is less code and closes both.
- **`buildlock --folder <git dir>`** as the gallery lock: no pool in the fallback (the public repo must run without
  `buildlock`), its exit-75 message names no checkout, and a wrapper around the script is what
  `AGENTS.md` forbids ("never wrap them").
- **A `mkdir` lock directory with a pid file**: a `KILL` leaves it behind, and taking over a stale one races.
- **One lock per script** (iPhone and Mac side by side): they share DerivedData, and the issue says one run per repo.
- **Counting every changed key of the app's preferences domain** instead of a key list: UIKit and AppKit write their
  own keys there during a run (window frames, on the Mac in the real container), so the count would be red for reasons
  that are not leaks, differently per OS version and language. The list is deterministic; its limit is written down.
- **The boundary type inside `GalleryFixtures.swift`** (no `project.yml` line): that file is the fixtures; a
  measurement with its own `URLProtocol` is its own file, and one `project.yml` line is the repo's normal path.
- **A small Python lock holder that runs the script as its child and supervises it** (review round 1, SIMPLER):
  it is the `lockf` wrapper again in another language (a re-exec, a guard variable, signal forwarding), and a `KILL`
  of the holder frees the lock while the script and its `xcodebuild` go on: the blocker, unsolved. Letting
  `xcodebuild` inherit the descriptor makes the kernel do that supervision; what is left to maintain is four `9>&-`
  sites, pinned by one test.
- **Child supervision in `snapshot-mac.sh`** (traps that stop its `xcodebuild`, as `snapshot-gallery.sh:165–194`):
  not needed for the lock (an orphaned run keeps it until it ends, which is the correct answer while it still
  renders), and it would add a second signal path with its own tests to a script that has none. The cost of not
  doing it is unchanged from today: after TERM the hosted test finishes on its own and the work folder stays.
- **The lock file inside the DerivedData folder** (it would also cover independent clones, review round 1): two
  worktrees given their own `BCHESS_SNAPSHOT_DD` would then render side by side, against the shared rule (one run per
  repo, lock in the shared git directory). The clone case is documented instead (§6).
- **Recording the import in a file for `--check` to quote** (Unit's `import.json`): the import line can say it with no
  new state.
- **Keeping `network: none (I5)` beside the new line**: two lines for one fact, one of them not measured.

## 4. Test plan

Red proof, as `gates.md` § Red proof says (r2): **the step's fix is committed first.** Then only the fix's lines are
reverted, the new case is run and its first `FAIL` line recorded, and the file is restored with `git checkout -- <file>`
(never a hand-written inverse), `git status` clean. For the two shell scripts the reverted lines may instead go into a
scratch copy of the committed script, run through the harness's own hook (`SNAPSHOT_GALLERY_SCRIPT`,
`SNAPSHOT_MAC_SCRIPT`, `scripts/test_snapshot_gallery.sh:9–13`): the tree is then never touched. The page-script cases
read `$ROOT/scripts/preview-gallery.py` (`page_setup`, `:392–401`), so theirs is the in-tree revert after the commit.

The tests stay hermetic: `setup()` exports `BCHESS_SNAPSHOT_LOCK="$T/gallery.lock"` and copies `gallery-common.sh`
beside `languages.sh` (`:70–71`, mac `:865`); the lock is held in a test by a background
`/usr/bin/lockf -k "$BCHESS_SNAPSHOT_LOCK" sleep 30`, never by a real run.

**Step 1 — lock** (new cases in `scripts/test_snapshot_gallery.sh`, added to `ALL`):

| Case | Proves |
|---|---|
| `lock_times_out` | pool; lock held, `BCHESS_SNAPSHOT_LOCK_WAIT=1`: exit 75, both messages quote the holder line the test wrote, no `simpool acquire`, no `xcodebuild` |
| `lock_times_out_fallback` | no pool: exit 75, no `simctl create`/`bootstatus`, no marker |
| `lock_times_out_caller_simulator` | `SIMULATOR_UDID` set, wait 30: exit 75 within 2 s, the "not waiting" note |
| `lock_times_out_mac` | `snapshot-mac.sh`: exit 75, no `xcodebuild`, nothing imported |
| `lock_waits_then_runs` | the holder ends after 1 s, wait 10: says it waits, then exit 0 and `CHECK OK` |
| `lock_held_and_released` | the stub `xcodebuild` finds the lock held during build and test (`lockf -k -s -t 0` fails); after the script the lock is free and the file's first line is `pid <the script's pid> · <tree> · since …`; the same after a failed test and on the Mac script |
| `lock_inheritance` | every stub logs whether descriptor 9 is open: **open** in `buildlock` and `xcodebuild` (build and test, pool, fallback and Mac), **closed** in `simpool acquire`, `simpool release`, `xcrun` and a stub `open` (a run without `--no-open`, both scripts). Red: add `9>&-` to `run_xcodebuild`; remove one `9>&-` at a time |
| `lock_wait_signalled` | TERM during the wait: exit 143 within 3 s, nothing leased (the harness of `pool_signalled`, `:224–249`) |
| `pool_signalled_*`, extended | INT, TERM, HUP during the acquire, the build and the test (`:224–254`): once the script has exited, the blocking child is gone **and** the lock is free |
| `orphan_keeps_lock` | `KILL` of `snapshot-gallery.sh` while the stub `xcodebuild` blocks in the test: the script is gone, the stub lives, the lock is **held**; a second run with wait 1 exits 75 with the "that run has ended" note and leases nothing; the stub killed: the lock is free. Red: `9>&-` on `run_xcodebuild` |
| `orphan_keeps_lock_mac` | the same for `snapshot-mac.sh`, once with TERM and once with `KILL` |
| `lingering_child_keeps_lock` | the stub `xcodebuild` leaves a background `sleep 3` and exits 0: the run ends `CHECK OK`, the lock is held until the sleeper ends, then free (the behaviour §2.1 "A process `xcodebuild` leaves behind" describes) |
| `lock_bad_wait` | `BCHESS_SNAPSHOT_LOCK_WAIT=soon`: exit 2, nothing leased |
| `shutdown_takes_no_lock` | fallback `--shutdown` with the lock held: exit 0 at once |

Every existing case keeps passing unchanged (they now take the scratch lock).

**Step 2 — done line** (the real page script):

- `skipped` (`:474`), extended (it already proves `do_check` waives a skipped card's images and that the page
  says why; the terminal line is added to the same case): `CHECK OK` is followed by exactly `beta skipped: the Duo cannot mount it`; no such line
  once the flag is removed and the check fails.
- `partial_counts`, new: a gallery of `alpha`, `beta`, `gamma` and a skipped `delta`; `--import --partial` of `alpha`
  alone prints `imported 2 image(s) into previews/: 1 card(s) rendered, 2 kept from earlier imports`; a full import and
  a `--lang fr` import print no such suffix.
- `mac_only` (`:902`), extended: the Mac script's `--only alpha` run shows `1 card(s) rendered, 1 kept from earlier imports`.

**Step 3 — the measurement** (Swift Testing, `BChessMacGalleryTests/GalleryBoundariesTests.swift`, a suite nested in
the serialized `MacGallerySuites`, because it registers a process-wide `URLProtocol`; the Mac target, so the step gate's
second line runs it — the iOS gallery tests run only in `/testflight`'s full run):

- "a run that crosses nothing prints the zero line": a scratch suite and a scratch folder are measured; a
  `NewGame().remember(in:)` into **another** suite and a `GameLibrary(directory: another folder).create(…)` change
  neither; `end().line == "gallery: boundaries settings=0 library=0 network=0"`, and the boundary is unregistered.
- "each crossing reaches the line, through the production writers": `NewGame.remember(in: measured)` (five keys),
  `GameLibrary(directory: measured folder, defaults: scratch).create(…)` (one game file) and
  `URLSession.shared.data(from: https://gallery.invalid/)`, which must throw `URLError.notConnectedToInternet`
  (`#expect(throws:)` with the specific error, then its code); the line is
  `gallery: boundaries settings=5 library=1 network=1`.
- "every saved key is counted", parameterized over `GalleryBoundaries.savedKeys` (twelve cases): the key alone set
  in the measured suite gives `settings=1`; and `savedKeys` holds the four `AppSettings` keys and `newGameKeys`. The
  one key with a production writer outside a view goes through it:
  `GameLibrary(directory:defaults: measured).lastOpenedName = …` gives `settings=1`.
- "a changed and a removed library entry are counted", through `GameLibrary`'s own writers on the measured folder:
  a game created **before** the measurement, then `save(_:to:)` during it: `library=1`; in a second measurement
  `delete(_:)`: `library=1`; create, save and delete of **one** file inside one measurement: `library=0` (nothing
  differs at the end, the "same value put back" limit, pinned).
- "a run that throws leaves nothing registered": `isRegistered` is false after `cancel()` and after `end()`, and a
  second `cancel()` does nothing (no request is sent once the boundary is gone: it would reach the network).
- Red: the first two are written before `GalleryBoundaries` counts (a stub returning zeros fails the second); the
  wiring is proven by the real runs below (remove the `print`, the script's gate fails the run).

**Step 4 — the gate** (stubs: the stub `xcodebuild`s print `${STUB_BOUNDARY-<the zero line>}` after the scenario
count, `:57` and mac `:856`):

| Case | Proves |
|---|---|
| `missing_boundary`, `missing_boundary_mac` | `STUB_BOUNDARY=` (no line): exit 1, the message, nothing imported (`pg.log` has no `--import`), no `CHECK OK`, the lease released once |
| `nonzero_boundary`, `nonzero_boundary_mac` | each counter alone, `settings=2`, `library=1`, `network=1`: the same, the message quotes the line |
| `malformed_boundary` | `settings=0 library=0`, `settings=00 library=0 network=0`, the zero line with trailing text: each fails |
| `mixed_boundary` | a zero line and a non-zero one in one log: fails |
| `language_boundary` | `--lang en,fr --only x` with the line missing in the French run only: English imported, French not, exit 1 |
| `pool_run`, `mac_run`, extended | the zero line is forwarded; `network: none` is gone (replaces the assertion at `:896`) |

**Gates** (`.claude/skills/develop/gates.md`).

- Steps 1, 2, 4 and 5 change no compiled source: their step gate is `scripts/test_snapshot_gallery.sh` (all cases,
  `all lifecycle checks passed`, the `ok` count not below the previous step's), `bash -n` on the three shell files and
  `git diff --check`. The `xcodebuild` lines compile no script, so they run where sources change (step 3) and at the
  landing gate.
- Step 3: the running-app check (`pgrep -f 'BChess.app/Contents/MacOS/BChess'` prints nothing), the test gate's first
  three lines in the plan's `<dd>` (Mac `build-for-testing`, Mac `test-without-building` under the container lock —
  read `Test run with N tests … passed`, N up by the new tests, and the engine GoogleTest count unchanged — and the
  UCI build), and the warnings gate's four lines (both apps, `BChessGalleryTests`, `BChessMacGalleryTests`): zero
  warnings. A red proof runs `-only-testing:BChessMacGalleryTests/MacGallerySuites/GalleryBoundariesTests`.
- Landing gate, fresh `<dd>`: the quick tier again (three test lines, four warnings lines, the script tests). No UI
  test is touched, so the iOS UI lines do not run. The look does not change, so nothing is shown to Jean; the gallery
  runs below are the **proof that the enforced line is really printed and read**, each with
  `BCHESS_SNAPSHOT_DD=<dd>/snapshots`, BChess closed:
  1. `scripts/snapshot-gallery.sh --no-open` — `gallery: boundaries settings=0 library=0 network=0`,
     `CHECK OK [en]: 48 cards, …`, exit 0, `simpool status` shows nothing leased by the run.
  2. While run 1 renders: `BCHESS_SNAPSHOT_LOCK_WAIT=5 scripts/snapshot-mac.sh --no-open` — the two messages naming
     run 1's pid and checkout, exit 75, no `xcodebuild` started.
  3. `scripts/snapshot-mac.sh --no-open` — the zero line, `CHECK OK [en]: 6 cards, …`.
  4. `scripts/snapshot-gallery.sh --no-open --only settings` — `… card(s) rendered, … kept from earlier imports`, the
     zero line, `CHECK OK`.
  5. `scripts/snapshot-gallery.sh --no-open --device duo` — the zero line, `CHECK OK`, then the Duo's skipped cards as
     `<slug> skipped: <why>` (a real skipped card; the iPhone pass has none).
  6. After **each** of runs 1, 3, 4 and 5: `lockf -k -s -t 0 <git common dir>/snapshot-gallery.lock true` exits 0
     within 10 s of the script's end (polled once a second, the seconds recorded). If not:
     `lsof <git common dir>/snapshot-gallery.lock` names the process `xcodebuild` left behind; that is reported to
     Jean before landing (§2.1).
  7. `scripts/snapshot-mac.sh --no-open`, the script sent `KILL` while its `xcodebuild` tests (the Mac pass: no
     lease to strand): the lock is held while that `xcodebuild` lives (`lockf … true` exits 75) and free within 10 s
     of its end; then run 3 once more, green, so the gallery is left whole.
  A non-zero counter in a real run is a finding to report, with the line, never a reason to drop a key or a counter.

## 5. Invariants

- **I1 — Files keep opening.** Not applicable: no file format, reader or writer changes. The new test writes one game
  through `GameLibrary.create` into a scratch folder.
- **I2 — Search results.** Not applicable.
- **I3 — The engine stays portable.** Holds: nothing under `Shared/Engine/` changes.
- **I4 — The UCI tool.** Holds: untouched; its build is in the gates.
- **I5 — Private and offline.** Holds, and is now measured. The app gains no code. The test target gains a
  `URLProtocol` that **refuses** requests and one test request to `gallery.invalid` (a reserved name) that the boundary
  refuses before any connection. `UserDefaults` and file-timestamp reads are in the test bundles only, which do not
  ship, so `Shared/PrivacyInfo.xcprivacy` is unchanged.

## 6. Risks and rollout

- **File-format compatibility:** none. **Needs a real device:** nothing; the proof is the simulator and Mac runs above.
- **A cold build can outlast the wait.** A second run that waits ten minutes behind a cold full gallery exits 75 and is
  started again; there is no retry loop (as in Folio).
- **A red from the host.** If the host app itself writes one of the saved keys during the render test, the first
  real run shows it (`settings=1`). That is reported with the key and treated as what it is, the host writing the
  real store; the window is never shortened to make it go away (§2.3). Likelihood is low: on iOS the host's writes
  happen at launch (`BChessUIApp.swift:25–29`), and closing the Mac host's windows starts no game.
- **Independent clones** (review round 1). Two separate clones of the repo have two git directories, so two locks,
  yet share the default DerivedData folder: they can still interleave. Worktrees of one clone, the way this repo is
  worked on, are covered. A second clone sets its own `BCHESS_SNAPSHOT_DD`, or the same `BCHESS_SNAPSHOT_LOCK`; the
  script header and the skill say so.
- **A killed script strands more than the lock.** After `KILL` the lease and the fallback's simulator are not given
  back by the script (unchanged from today; the pool reclaims a lease whose pid is gone). The lock is the part this
  plan makes safe.
- **`savedKeys` can drift** from the app (three literals). Written in the type's comment and in the skill; a new saved
  key adds a line there.
- **Older checkouts.** A worktree whose scripts predate this plan takes no lock, so it is not excluded until it is
  rebased; its gallery tests print no boundary line, which only its own (old) script reads.
- **`xcodegen generate`** must change only the two new file references in `BChess.xcodeproj`; other churn is reverted
  and reported.
- **Rollout:** one squashed commit through a pull request with `Closes #54`; the issue's three boxes are ticked
  (`gh issue edit`) when the PR is opened. No version bump.

## 7. Decision left open for Jean

None. The real choices were taken from the sister repos, with the reasons in §2 and §3: the lock primitive (Folio's
script-held `flock`), one lock for both scripts, a 600 s wait and exit 75, the done-line wording (xFractal, Makor), the
boundary line as an exact zero form checked by the script (xFractal).

## 8. Review rounds

Round 1 (`reviewer: codex`, substantive). Accepted: the blocker (`xcodebuild` inherits descriptor 9, the "released
last" claim narrowed to what holds, §2.1); independent clones documented (§6); the counters' window and what zeros
prove (§2.3, the Mac start moved to the test's first line); per-key, changed and removed library entries and
`library=1` in the tests (§4); `open`, active-run signals and surviving children in the lock tests (§4); red proof per
`gates.md` (§4); the two already-exists notes cited (§2.3, §4). Rejected, with the reasons in §3: a Python lock
holder with child supervision; child supervision in `snapshot-mac.sh`; isolating clones by moving the lock.

Implementation review, round 1 (`reviewer: codex`). Accepted: the two blockers (the gate binds one line per language
run: the log of that run alone must hold exactly one `gallery: boundaries` line, the exact zero form, so two lines,
even two zero ones, are red; an unreadable library folder throws in `GalleryBoundaries` instead of counting as zero);
`cancelUnregisters` now proves the removal; the Mac language case (`language_boundary_mac`). Rejected: "a descendant that
inherits descriptor 9 and never exits keeps the lock forever" (decided in §2.1 and §3: it errs on the safe side, the
waiter names the holder with `lsof`, measured at the landing gate on real runs); "the stub `buildlock` proves stub
inheritance only" (the landing gate's real concurrent run proves the real one); "I5: the measurement starts after launch
and covers shared-session http(s) only" (a stated limit in §2.3 and the skill: zeros do not prove the app offline, I5 is
held by the app having no networking code); `savedKeysList` repeats the list (the documented drift limit); the three
duplicated end/print/expect lines and the test's `BOUNDARY_ZERO` literal (too small to share across a Swift file and a
shell test).

Implementation review, round 2 (reviewer: codex): one blocker — `fileExists` hid a library under an unreadable parent; fixed in 6d18316 (only 'no such file' is an empty library). The stale-log and Mac-language cases noted as regression pins. Round 3 (reviewer: codex): none, substantive: no.

Landing gate 2026-12-01 (fresh build folder, tree 6d18316): Mac `Test run with 278 tests in 23 suites passed` and `Test run with 52 tests in 8 suites passed`, `Test gtest(_:) with 260 test cases passed` (one known issue in GamesTests, pre-existing); UCI build and the four warnings lines clean; `scripts/test_snapshot_gallery.sh` `all lifecycle checks passed`; `bash -n` and `git diff --check` clean. Real runs: iPhone `CHECK OK [en]: 86 cards`, concurrent Mac run exit 75 naming the holder, Mac `CHECK OK [en]: 12 cards`, `--only settings` `1 card(s) rendered, 85 kept from earlier imports`, `--device duo` two `skipped:` lines; every run's boundary line `settings=0 library=0 network=0`; the lock free at once after each run, and held while a killed Mac run's `xcodebuild` lived.

## Steps

1. **The gallery lock** — `scripts/gallery-common.sh` with `take_gallery_lock`; both scripts take it before the lease, the fallback's simulator and the first build, let `xcodebuild` inherit descriptor 9 and close it for `simpool`, `simctl` and `open`, and name the holder on exit 75; the lock cases in `scripts/test_snapshot_gallery.sh`.
2. **The done line** — `scripts/preview-gallery.py`: `<slug> skipped: <why>` after `CHECK OK`, and `<r> card(s) rendered, <k> kept from earlier imports` on a partial import; the `skipped`, `partial_counts` and `mac_only` cases.
3. **The boundary measurement** — `BChessGalleryTests/GalleryBoundaries.swift` (settings, library, network), its tests in `BChessMacGalleryTests/GalleryBoundariesTests.swift`, both snapshot tests print `gallery: boundaries …` and expect zeros; `project.yml` and `xcodegen generate`.
4. **The boundary gate** — `require_boundary_line` in `gallery-common.sh`, called by both scripts before the import; the fixed `network: none (I5)` echoes removed; the boundary cases and the stubs' line in the script tests.
5. **The skill and the working agreement** — `.claude/skills/preview-gallery/SKILL.md` describes what the scripts now do (the "not yet" notes gone) and `AGENTS.md` gains the one-run-per-repo sentence.
