---
name: preview-gallery
description: "show me the screens", "check this branch visually", "regenerate the gallery": render every BChess iPhone screen light and dark with scripts/snapshot-gallery.sh and open the preview gallery.
argument-hint: [--only pattern]
allowed-tools: Read, Glob, Grep, Bash
---

# /preview-gallery: every screen, rendered light and dark, on one page

**The app has no `#Preview`.** Every screen is a named *scenario* in the test target, and one snapshot-test run
renders them all, light and dark, into PNGs that `scripts/preview-gallery.py` assembles into one HTML page
(gitignored, regenerated on demand): one card per scenario, light on the left, dark on the right.

The scenario list is the one source: no `#Preview`, nothing shipped in the app. Spot checks use `--only`, never
Xcode's canvas.

**When it runs.** `/develop`'s step gates never render the gallery: a step that adds or changes scenarios only
checks that they compile. Its landing gate shows Jean the scenarios a change of look touches; `/testflight` renders every scenario. Spot checks outside `/develop` may still use `--only`.

BChess (`BChess.xcodeproj`, scheme "BChess (iOS)"). The gallery lives in the app-hosted unit-test target
`BChessGalleryTests`: `GalleryScenarios.swift` (the scenario list and the `Fixture` PGN constants),
`SnapshotGalleryTests.swift` (the render), `GalleryScenarioTests.swift` (the list's own tests, which parse every
PGN fixture, and lay the pixel oracles of the fold layout over the production render with `GalleryPixels.swift`;
both suites sit in the serialized parent suite `GallerySuites`). Output: `previews/index.html` (gitignored; the
images in `previews/iphone/` and `previews/duo-inner/`, the manifest in `previews/data/`). Groups, in page order:
Game, iPhone Duo · inner display, Board, Engine, Moves, Games list, Settings, Walnut (48 cards); the Mac pass has its own page with the group Mac (6 cards). The
approved visual spec is the Walnut design canvas (`planning/README.md`, UI-WALNUT row). **Test region: `US`** (the
default: the gallery's dates and numbers are not where BChess's users differ; chess notation is never localized), on
every pass (iPhone, iPad, Duo and Mac).

**English only, in every repo** (`-testLanguage en -testRegion <region>`, here `US`), whatever languages the app ships: the page, the
`--check` and `CHECK OK [en]` never change, and the gallery never gets a full language pass. Two exceptions share one
`--lang` option, always with `--only` (BChess's Mac script aside, below), with no page and no `--check`: the **App Store
screenshots** (the slides' captures per store language, used by `/app-store-screenshots`) and **review runs**, on
request only, never part of the gate. The catalog tests check that every string is translated; a review run
checks that a translation **fits** (truncation, overflow) and, under Hebrew and Arabic, that a screen reads right to
left. So both gallery scripts (`snapshot-gallery.sh`, `snapshot-mac.sh`) take `--lang en,fr,de,it,he,ar`: one test run per language on the one build and lease, with `-testLanguage <lang> -testRegion <region>`
(en US, fr FR, de DE, it IT, he IL, ar SA). A language run has no page and no check: its PNGs go into
`<gallery>/<platform>/<lang>/` (`previews/iphone/fr/`, `previews/duo/duo-inner/fr/`, `previews/ipad/ipad/fr/`,
`previews/mac/mac/fr/`), which is where `/app-store-screenshots` looks for a localized capture, and the page script
prints `imported N image(s) [fr] into previews/<platform>/fr/`. **Never a full gallery in another language**: the iPhone,
iPad and Duo scripts refuse `--lang` for a language but English without `--only`. **BChess's exception (a repo fact,
decided by Jean):** `scripts/snapshot-mac.sh --lang` renders every Mac card without `--only`, because the Mac gallery
is only six windows; it is still a language run (no page, no check), never a language gallery page. No scenario forces a language (the language comes from `xcodebuild`).

A repo without store captures per language may offer the review run as its own option instead (a right-to-left
review pass, say `--review-lang <lang>`, in that language's region), under the same rules: `--only` required, no
import, page or check, and its output outside `previews/` (a build folder such as `.build/rtl-review/<lang>/`,
emptied first, never checked in). BChess has store captures per language, so its review runs use `--lang`.

**The review set** is what a language run renders, one list for the store slides' captures and for the screens whose
words or direction the catalog changes (slugs, passed to `--only` as a comma-separated list):

- iPhone: `game-screen-engine-on`, `game-screen-rotated`, `player-row-to-move`, `player-row-captures`,
  `status-line-your-move`, `status-line-checkmate`, `navigation-buttons`, `engine-equal`, `engine-mate`,
  `engine-analyzing`, `engine-statistics`, `engine-long-line`, `move-strip-start`, `move-strip-middle`,
  `move-strip-with-variations`, `move-list-variations-and-comments`, `move-list-mixed-script-comments`, `move-list-card`, `promotion-drops-from-the-top`,
  `variations-arrows-and-cards`, `games-list-four-games`, `launch-empty-library`, `new-game-club`, `new-game-a-friend`,
  `new-game-maximum`, `new-game-players`, `settings`.
- iPad (`--device ipad`): `game-screen-wide` and the store slides' captures. iPhone Duo (`--device duo`): the
  inner-display scenarios the Duo store config names, plus `duo-inner-landscape-variations`.
- Mac: every Mac scenario (`scripts/snapshot-mac.sh --lang fr,de,it,he,ar`: the document window with the engine, the
  variations, the New Game sheet in its three layouts, Settings).

```
scripts/snapshot-gallery.sh --no-open --only "<the review set>" --lang fr,de,it,he,ar
scripts/snapshot-gallery.sh --no-open --device ipad --only "game-screen-wide" --lang fr,de,it,he,ar
scripts/snapshot-gallery.sh --no-open --device duo --only "<the Duo set>" --lang fr,de,it,he,ar
scripts/snapshot-mac.sh --no-open --lang fr,de,it,he,ar
```

Then read the result as a contact sheet per language (`contact-sheet previews/iphone/fr -o <scratch>/fr.png`; a single
PNG only to check one detail): truncated or overflowing text, a string that wraps badly. Shorten the string in the
catalog, never the layout. The English gallery is unchanged by all this.

**Right to left (`he`, `ar`).** Read the captures against `AGENTS.md` § Languages: the board region of every board capture
must be pixel-identical to the English one. Since APP-14 centres the board block on the iPhone, its place depends on the card
(captures, variation cards, the engine readout), so the crop is read per card from the English capture: the board frame's box,
inset 6 px (the frame is `rgb(70,51,36)` light, `rgb(46,32,23)` dark; the opening drops text strokes and the rounded corners):

```
magick previews/iphone/<slug>.png -depth 8 -fuzz 3% -fill "rgb(255,0,255)" -opaque "rgb(70,51,36)" -fill black +opaque "rgb(255,0,255)" \
  -morphology Open Square:12 -fuzz 0 -format "%@\n" info:          # WxH+X+Y of the frame, e.g. 738x738+33+463 (iPhone tall card, 804 px wide)
magick compare -metric RMSE -crop <W-12>x<H-12>+<X+6>+<Y+6> +repage previews/iphone/<slug>.png previews/iphone/he/<slug>.png null:
```

(the iPhone tall cards come to `726x726+39+469`, 0 for he and ar; the same command on `previews/ipad/ipad/` and on the Duo's
`previews/duo/iphone/` and `previews/duo/duo-inner/`; detect on the light capture, and use the dark colour for a `.dark` card).
The wide layout puts the board column on the trailing side in he and ar (the chrome mirrors, the board's content does not):
crop the English box and the Hebrew or Arabic one at `x' = width - x - W`. A card with variation cards shows a hint that wraps
by language, so its block height, and the board, may differ by a line; compare those by eye. Also: the evaluation bar stays left of the board, the move strip and list rows read left to right, the chrome mirrors.
The process-locale tests run beside the captures, once per language, with the variables set on the command line:

```
TEST_RUNNER_BCHESS_EXPECT_LANGUAGE=ar TEST_RUNNER_BCHESS_EXPECT_REGION=SA buildlock --folder ~/Library/Containers/ch.arizona-software.BChess --no-slot -- \
  buildlock --folder <dd>/dd-mac -- xcodebuild test -scheme "BChess (macOS)" -destination 'platform=macOS' -derivedDataPath <dd>/dd-mac \
  -only-testing:BChessMacGalleryTests/LocaleIndependenceTests -only-testing:BChessMacGalleryTests/MacMenuTests \
  -only-testing:BChessMacGalleryTests/LocalizationTests -testLanguage ar -testRegion SA      # and he / IL
```

Read the executed-test count: a skipped suite or a failed `#require` on the locale is red.

iPhone 17 Pro (402x874 pt), plus one iPad-landscape card ("Game screen · Wide", 1180x820, regular / regular) and
the iPhone Duo's inner-display cards (the group "iPhone Duo · inner display": 951x669 and 669x951 pt, regular /
regular, captured at 3x) rendered on the iPhone simulator. The iPhone app is portrait-locked (a landscape trial was
reverted: the real rotated board measured 151 pt). **An iPad pass exists** (`--device ipad`, see below). **The iPhone Duo pass is built** (APP-8): `--device duo`
renders the 48 scenarios (one of them skipped, see below) on the pool's `duo` simulator into `previews/duo/` (see below), after the audit in
`planning/APP-8-iphone-duo.md` (the checklist of `docs/iphone-duo.md`, next to the tools the global working
agreement names). A screen whose layout changes at regular
width gets an inner-display scenario. The OS's real division region is a manual check in Xcode's Device Hub: the
fixtures use a 40 pt stand-in hinge at the centre. **A Mac pass exists** (APP-10, item 5): `scripts/snapshot-mac.sh`
renders the Mac windows (6 cards, group "Mac") off screen into `previews/mac/`.

Adopted (APP-5): the app has no `#Preview` and no `#if DEBUG` preview code.

The scripts keep the shared rules (APP-18): one gallery run per repo, a done line that names each skipped card and
counts a partial import, and a boundary line that the run gates on (all described under "Run" below).

## Run: `scripts/snapshot-gallery.sh`

```
scripts/snapshot-gallery.sh                     # every scenario; the simulator goes back to the pool
scripts/snapshot-gallery.sh --only "settings,list" # a subset: comma-separated substrings of names or slugs
scripts/snapshot-gallery.sh --device ipad       # the iPad pass -> previews/ipad/
scripts/snapshot-gallery.sh --device duo        # the iPhone Duo: outer display and fixed-size inner poses -> previews/duo/
scripts/snapshot-gallery.sh --no-open           # do not open the page (agents, scripted runs)
```

- **Done = `CHECK OK [en]: <n> cards, light and dark complete and correctly lit`** after a full run, or
  **`CHECK OK [en] (partial): <n> cards, light and dark complete and correctly lit`** after an `--only` run, then each
  skipped card as `<slug> skipped: <why>` (`--check` prints them), and a partial import (`--only`) ends its `imported N
  image(s) into previews/` line with `: <r> card(s) rendered, <k> kept from earlier imports`. Then read the new or
  changed PNGs in both appearances (see Report). `simpool status` shows nothing leased by the run.
- **Boundary line**, gated: the render test prints `gallery: boundaries settings=<n> library=<n> network=<n>` (the
  script forwards it with the other `gallery: ` lines) and a run is good only when its log holds exactly one such
  line and it is exactly `gallery: boundaries settings=0 library=0 network=0`. `require_boundary_line`
  (`scripts/gallery-common.sh`) reads the log of that language's snapshot run alone (truncated for every run, one test
  selected; only the two snapshot tests print the line) before the import: no line, a malformed line or a non-zero
  counter exits 1 with
  `the boundary line 'gallery: boundaries settings=0 library=0 network=0' is missing or a counter is not zero [<lang>]: <the line | no line>`;
  two or more lines, even two zero ones, exit 1 with
  `the boundary line '…' must appear exactly once, found <n> lines [<lang>]: <the lines, joined by " | ">`;
  the log is kept and nothing is imported. If the app's Documents folder cannot be read, the snapshot test itself
  fails (it never counts as zero). What each counter measures (`BChessGalleryTests/GalleryBoundaries.swift`),
  from the start of the render test to its end, on the iPhone, iPad and Duo pass and on the Mac pass alike:
  `settings` = how many of the app's saved keys (`GalleryBoundaries.savedKeys`) hold another value in the real
  `UserDefaults.standard` (the simulator app's, or the sandboxed Mac app's in its container); `library` = how many
  top-level entries of the app's real Documents folder were added, removed or modified (always 0 on the Mac, which
  is document-based and saves nothing there); `network` = the `http`/`https` requests on `URLSession.shared` the
  boundary refused. Zeros prove the render changed none of those keys, no Documents entry and sent no request on the
  shared session; they do **not** cover the host app's launch (it runs before any test and deliberately clears
  `showEngine` and the New Game keys on iOS), a session with its own configuration, a saved key not in `savedKeys`
  (add a line there when the app gains one), a write that puts the same value back, or a write after the test. A
  non-zero counter is reported with its line, never fixed by dropping a key or a counter.
- **A partial run checks only what it rendered.** An `--only` run (both scripts) ends with the **partial check**,
  `preview-gallery.py --check --only <pattern>` (`--platform <p>` narrows it to one platform folder): only the
  scenarios the pattern selects (the snapshot test's own filter) are judged, by every rule of the gate, and only their
  images, so it passes in a fresh worktree with no earlier gallery. A scope that selects nothing (an `--only` that
  names no scenario, an empty or unknown platform) fails: it never passes with zero cards. That is how
  `/develop`'s landing gate runs, and it prints `CHECK OK [en] (partial): <n> cards, …`. The **full check** (every
  scenario of the pass) follows a run without `--only`: `/testflight`'s full run, or a full gallery run by hand.
- **A run of several platforms checks each pass, then the whole.** After each platform's import the script runs
  that platform's partial check (`--check --platform <p>`), so a stale folder of a platform still due in the run
  never stops an earlier pass; one full check follows the last import. An `--only` run ends each pass with
  `--check --only <pattern> --platform <p>` and no full check. In BChess every script run is one pass with one
  import into its own gallery folder (`previews/`, `previews/duo/`, `previews/ipad/`, `previews/mac/`), so each
  run ends with one check, of that gallery.
- **One gallery run at a time per repo**: both scripts (an iPhone, iPad or Duo run and a Mac run exclude each other)
  take an `flock(2)` lock on `snapshot-gallery.lock` in the shared git directory
  (`git rev-parse --git-common-dir`, so every worktree meets on it; `BCHESS_SNAPSHOT_LOCK` overrides the path), in
  `scripts/gallery-common.sh` (`take_gallery_lock`). The lock is taken after the options are validated and **before**
  the lease, the fallback's simulator and the first build, so no lease is held while a run waits.
  - **The holder is named**: the script writes one line, `pid <n> · <checkout> · since <start time>`, into the file
    (the start time as `LC_ALL=C ps -o lstart= -p <pid>` prints it). A second run prints
    `snapshot-gallery: waiting for another gallery run (up to <n> s): <holder>` and retries once a second for
    `BCHESS_SNAPSHOT_LOCK_WAIT` seconds (default 600; not a number: exit 2), then prints
    `snapshot-gallery: another gallery run still holds the lock after <n> s: <holder>` on stderr and **exits 75**.
    `<holder>` is the note only when that pid is alive and its start time matches the note's (a reused pid is not
    the holder); otherwise (no note, a malformed one, an ended pid) it is `holder unknown`.
  - **75 means the gallery lock, nothing else.** When the pool or a build slot gives up later in the run (`simpool`
    and `buildlock` also use 75), the script exits 1, so a caller never mistakes it for a busy gallery.
  - **A caller that passes `SIMULATOR_UDID` never waits**: it holds a lease the script cannot give back, so a held
    lock is exit 75 at once ("not waiting: the caller holds a simulator").
  `--shutdown` takes no lock. **A small holder process owns the lock** (Python, started by `take_gallery_lock`): it detaches into
  its own session (a Ctrl-C to the script's process group does not reach it) and ignores INT, TERM and HUP, and lets
  go when the script exits (kqueue `NOTE_EXIT` on the script's pid). So the lock is released **last**, after the
  cleanup has given the lease back or shut the fallback's simulator down, and a script killed with `KILL` frees it
  within a second even while an orphaned `xcodebuild` still renders (that one still holds the DerivedData folder
  through `buildlock`). No child (`xcodebuild`, `buildlock`, `simpool`, `simctl`, `open`) inherits a descriptor on
  the lock file, so an orphaned one never keeps the lock. A stop signal can reach a script twice (directly, and
  passed on by a holder it runs under, or by a caller that signals both the process group and the script), and an
  impatient caller signals again: **the cleanup always finishes**. Once it has started it ignores every INT, TERM
  and HUP, so no later signal cuts the lease release short; a child that does not stop is killed after a short
  grace (`BCHESS_SNAPSHOT_KILL_GRACE` seconds, default 10: TERM first, then KILL), so the cleanup still ends. The
  first signal decides the exit status, after the cleanup: 130 (INT), 143 (TERM) or 129 (HUP). In BChess's script
  the give-back (`simpool release`, or the fallback's shutdown) runs with the three signals ignored, so a copy sent
  to the process group does not kill it either. **Not yet in BChess's script** (issue #103): it ignores a second
  signal only within 2 s of the cleanup's start (or of the first signal); one that arrives after that kills the
  give-back and ends the script, the lease still held. A give-back that hangs has no grace of its own (only that
  second signal ends it), and a signalled run whose give-back fails exits 1, not with the signal's status. Independent clones have their own git directory and so their own lock: give the
  second one its own `BCHESS_SNAPSHOT_DD` or the same `BCHESS_SNAPSHOT_LOCK`.
- **iPhone Duo** (`--device duo`, pool spec `duo`, iOS 27.1): `simctl` cannot fold or unfold a simulator (Xcode 27.1),
  so it stays folded. The phone-sized scenarios render on the outer display (466 x 678 pt, compact width, the status
  bar on the side); the script asserts that size before labelling the captures. The inner display's poses are
  scenarios at fixed window sizes, 951 x 669 pt (landscape, the hinge vertical at the centre) and 669 x 951 pt
  (portrait), regular size class both ways, captured at 3x. A custom control that steps off the fold takes its fold
  rectangles from a test-only hook (a 40 pt stand-in hinge at the centre); the OS's real reserved regions are a manual
  check in Xcode's Device Hub. The pass prints `gallery: duo screen 466 x 678 pt` and fails before the first
  capture on a simulator that is not folded (`duoPassProblem()`). A card the pass cannot render honestly is skipped, never captured badly: the folded Duo places the system
  bars against its own 466 x 678 screen, not the 951 x 669 window (the "Duo inner · Landscape · Shell" card), so it prints `gallery: skipped <slug>: <why>`, is listed in the
  manifest with a `skipped` reason, and the page shows "not rendered on this pass"; `--check` accepts the missing pair
  for that reason only, and the render itself fails when a mount's settled bounds differ from the requested size.
  Read those cards on the iPhone pass (see "A screen needs a scenario"). Model: xFractal. Apple's rules and the
  audit checklist: `docs/iphone-duo.md`, next to the tools the global working agreement names.

- Snapshot test: `GallerySuites/SnapshotGalleryTests` in `BChessGalleryTests`; it runs only when
  `BCHESS_SNAPSHOT_DIR` is set (`TEST_RUNNER_BCHESS_SNAPSHOT_DIR` in xcodebuild's environment) and filters with
  `BCHESS_SNAPSHOT_ONLY` (the script's `--only`). It prints `gallery: <slug> <duration>` per scenario and
  `gallery: <n> scenario(s)`, which the script forwards.
- Script options: `--device iphone|duo|ipad` (anything else exits 2 before a lease), `--only`, `--lang` (a language
  outside the whitelist, or another language than English without `--only`, exits 2 before a lease), `--no-open`, the
  fallback's `--keep-booted` / `--shutdown` / simulator name, and `SIMULATOR_UDID` (used as is, never leased or
  released). The test runs with `-testLanguage en -testRegion US` unless `--lang` says otherwise. The iPad pass (pool spec `ipad`, iPad Pro 13-inch, 1032 x 1376 pt at 2x = 2064 x 2752) renders every card into
  `previews/ipad/ipad/` (all cards, plus the Duo shell card skipped); the iPhone gallery stays untouched. The page script writes the layout of "What a repo needs" item 3 (`PREVIEW_GALLERY_OUT`, the
  Duo pass's `previews/duo`, survives a full iPhone import and the other way round).
- Simulator: a lease from the pool, `simpool acquire --spec iphone --pid $$` (iPhone 17 Pro, iOS 27.0; `--spec duo`,
  iOS 27.1, on the Duo pass), given back
  with `simpool release <udid> --app ch.arizona-software.BChess` by the exit trap on success, failure and
  INT/TERM/HUP; the script never creates, boots, shuts down or erases one. Both `xcodebuild` commands run under
  `buildlock --folder <DerivedData>` (the test with `--no-slot`). A failed `simpool acquire`, or a `buildlock` that
  gives up, exits 1.
- Fallback (public repo: `simpool` or `buildlock` not on PATH): the script's own "BChess Agent" (iPhone 17 Pro,
  latest runtime), created if missing, booted and shut down by the script, `xcodebuild` without `buildlock`; the
  marker of the one it booted is `${TMPDIR:-/tmp}/bchess-snapshot-gallery.<UDID>.booted`, outside DerivedData, so
  any `BCHESS_SNAPSHOT_DD` can shut it down. `--keep-booted`, `--shutdown` and a simulator name or id apply to it
  only (with the pool they do nothing).
- Lifecycle tests: `scripts/test_snapshot_gallery.sh` (stub `xcrun`, `xcodebuild`, `simpool`, `buildlock` and
  page script; PATH limited to the stubs and the system directories). Pool: lease released on success, failure
  and INT/TERM/HUP (also after a copy of the signal, a group signal and a granted lease; a later signal stops a hung
  release), an interrupted `simpool acquire` stopped, no `simctl` lifecycle call. Fallback: create, boot,
  a hung boot ended by a signal, a shutdown that survives a repeated signal, `--keep-booted`/`--shutdown`, a borrowed simulator left running. The Duo pass: a `duo` lease, the page in
  `previews/duo/`, an unknown `--device`, `SIMULATOR_UDID`, `caffeinate`, and the real page script on fake manifests
  (the folder layout, the migration of a flat gallery, both galleries surviving each other's import, a partial
  import removing the images of deleted scenarios and nothing else, a `skipped`
  card, a `documentCanvas` pair, an `imagery` pair, a blank render with and without `drawsNothing`, a forced
  appearance or locale in the scenario file, a `// gallery: allowed` locale, the partial check: a fresh gallery that
  passes it and fails the full one, the pattern matched as the test does, `--platform`, a pattern that selects
  nothing, every rule still applied to the selected cards and none to the others; an `--only` run calling it and a
  full run calling the full check, on both scripts). The gallery lock: a timeout (exit 75
  with the holder quoted, with the pool, the fallback, `SIMULATOR_UDID` and the Mac script), `holder unknown` for an
  ended pid, a reused pid with another start time, a malformed note and no note, a running script named by a second
  run, `buildlock` giving up (exit 1, not 75, on both scripts), a wait that ends and
  runs, the lock held during the build, the test and the cleanup's `simpool release` (also after a signal, and after
  a Ctrl-C to the whole process group) and free within a second after, no child holding a descriptor on the lock
  file, a signal during the wait, an orphaned `xcodebuild` and a lingering child not keeping it, a bad
  `BCHESS_SNAPSHOT_LOCK_WAIT`, `--shutdown` taking none. The boundary gate: a missing, a
  non-zero (each counter), a malformed line, a zero line twice, a zero and a non-zero line, and a line missing in one
  language only (that language is not imported, English is; a previous language's line never stands in), on both
  scripts; the stubs print the zero line.
- DerivedData: `BCHESS_SNAPSHOT_DD`, default `~/Library/Developer/Xcode/DerivedData/BChess-snapshots` (one folder
  for every checkout; a plan passes its own). No SPM packages, so no package flags.
- Measured (APP-5, 3 scenarios): cold (empty DerivedData, shut-down simulator) boot 39 s, build 61 s, test 59 s,
  total 161 s; warm boot 1 s, build 10 s, test 20 s. The 38 cards of a warm run took 53 s of test, about 1.4 s
  per card (the Games list and Launch cards, with their 1 s settle, 2.6 s). Memory (`vm_stat` active + wired +
  compressed): about +2.4 GB at the simulator boot, +6 GB at the peak of build and test on a busy Mac.

## A screen needs a scenario

One entry in the scenario list, and nothing in the app:

- **name** (unique, the card title; the slug is derived from it: "Settings · Signed out" → `settings-signed-out`),
  **group** (the page section), **size** (the full phone screen, a short component canvas, or a widget family),
  an optional **settle** wait for a screen that loads or animates, and a builder that returns the view, seeding
  a store first when it needs one.
- **Never force an appearance or a language** (`.preferredColorScheme`, `.environment(\.locale, …)`): the light
  and dark passes and `-testLanguage` set them; `--check` scans the scenario files for both. The one admissible
  exception is a locale forced for its region, not its language (`en_US` to show a 12-hour clock): the line
  carries `// gallery: allowed, <why>` and `--check` lets that line through. The marker excuses a `\.locale` line only, never `.preferredColorScheme`,
  and only on the same line; the check reads it before stripping the line's comment.
  A state that only existed as a "dark" variant is a plain scenario. A subview drawn on its own dark panel may use
  `.environment(\.colorScheme, .dark)` as its palette: that is the view's design, not a forced appearance.
  Dynamic Type variants are fine, as their own scenarios.
- **Hermetic data.** A fresh in-memory store per scenario. The network is a stub that answers from committed
  fixtures (real API responses, their times shifted to now so screens look live) or fails with a given error,
  and counts its calls; the test prints the count (see the boundary line below). No scenario reaches a real API (quotas, rate limits,
  changing data): a request that slips past the stub to the app's real session is refused by the test and
  counted, so a leak fails the run instead of going out. A fixed location and clock-relative data instead of real ones.
- **Shared singletons.** If a view is wired to a shared instance (a `.shared` actor or store), its scenario
  uses that instance through the same stub, resets it first, and is flagged so it renders **after** the
  others: its background work then cannot change another scenario's view through shared notifiers.
- A view that draws nothing (an invisible trigger, an empty state that is `EmptyView`) gets no scenario; name it
  in a comment in the scenario file. Live maps can be left out; say so the same way.
- **Flags for an honest `--check`.** A card that is dark in both appearances by design (a document canvas, a white
  PDF page, full-bleed imagery) sets `documentCanvas: true` on its scenario: `--check` then judges the pair instead
  of each image (the dark image's mean luminance at least 0.05 below the light one's). A screen that draws nothing
  by design sets `drawsNothing: true` (otherwise `--check` fails a blank render). A card a pass cannot render
  honestly is **skipped, never captured badly**: the test prints `gallery: skipped <slug>: <why>`, the manifest
  lists it with a `skipped` reason (the scenario's `skipped: "<why>"`, per platform when only one pass cannot
  render it; BChess computes it per pass in `GalleryScenario.skipReason(duoPass:ipadPass:)`), the page shows "not rendered on this pass", and `--check` accepts the missing
  pair for that reason only. Full-bleed imagery under chrome (a satellite map) does not darken in the dark
  appearance at all, so it cannot meet the pair rule either: such a card sets `imagery: true`, which waives the
  luminance rules for that pair, and only those (the byte-identical and blank rules still apply). A scenario
  that shows a live map view on purpose sets `liveMap: true`: that declares the map for the boundary line (What a
  repo needs, 4) and waives nothing else. `imagery` never declares a map: a map that darkens keeps its luminance
  rules, and a screen is not excused whole because it holds one. BChess's manifest carries the first four: `skipped` (the Duo pass), and the scenario fields
  `documentCanvas`, `drawsNothing` and `imagery`, which no card sets yet; the app has no map view, so no scenario mounts one.
- **Dark-only entries.** A platform with no light appearance (a Watch) may mark its entries dark-only: one
  `<slug>.dark.png`, no light slot and no pair rules, but the luminance rule still applies.
- `scripts/preview-gallery.py --coverage-views` lists view types no scenario names (informational, prints only: most
  are parts of other screens). `--coverage XCRESULT` adds the test run's app coverage to the page. It validates the
  result bundle (`xcrun xccov`) before touching the gallery folder and exits 2 on failure (a bundle without a
  `BChess.app` target too), leaving the folder as it was. The bundle comes from a hosted test run by hand with
  `-enableCodeCoverage YES -resultBundlePath …`; the gallery script never collects coverage itself.

## What a repo needs

1. **Scenario list and fixtures** in the app-hosted unit-test target (it has the app's window scene and
   `@testable import` of the app): no `#if DEBUG`, nothing compiled into the app. An app-extension view
   (a widget) cannot be imported by a test: compile its view file into the app target as well, and give it an
   explicit parameter for what WidgetKit normally injects (`widgetFamily` is read-only in the environment).
2. **The snapshot test**, skipped unless the snapshot-directory variable is set, so normal runs and Xcode
   Cloud skip it. It filters by the optional `ONLY` variable, renders each scenario in a `UIHostingController`
   inside a `UIWindow` on the app's scene at a fixed size, once with a light and once with a dark
   `overrideUserInterfaceStyle`, waits for `settle`, draws with `drawHierarchy` at 2x, writes `<slug>.png` and
   `<slug>.dark.png`, releases the window, and writes `manifest.json` (name, group, slug, size, and the window in
   points and the capture scale (`points`, `scale`) of **every** scenario) so the page script never parses Swift.
   A scenario fails when its window's settled size differs from the requested one (BChess: the `#require` after
   `settle` in `SnapshotGalleryTests`). It swaps the host app's own shared loader for the stub too.
3. **`scripts/preview-gallery.py`**: `--import DIR [--partial]` (replace the gallery, or only the files of an
   `--only` run; a partial import also removes the images of scenarios the manifest no longer has, so a deleted or
   renamed scenario leaves no stray PNG), `--check` (the full check) and `--check --only <pattern> [--platform <p>]` (the partial check of
   one run's scenarios; `--check --platform <p>` alone judges one platform's pass), `--coverage-views`, `--coverage XCRESULT`; with `scripts/preview-luminance.swift` for the lit check.
   **Output layout**: only the page at the top of the output folder, everything else in subfolders:
   ```
   previews/
     index.html
     <platform>/<slug>.png, <slug>.dark.png    one folder per platform or device family (iphone/, ipad/, mac/, watch/)
     other/                                    an imported image no scenario names (--check reports it as stray)
     data/manifest.json, data/coverage.json    what the page is built from
   ```
   The folder is the manifest entry's platform field (with a default for entries without one); the page links
   `<platform>/<file>`. The snapshot test still writes one flat directory per run: only the import places the files.
   A full import clears the images of every folder but `data/`, and keeps `data/coverage.json`. `--check` lists
   the PNGs of every folder but `data/` and names files by their relative path (`ipad/x.dark.png`). The
   luminance helper prints `<folder>/<file>`. A repo moving from a flat gallery migrates it in the script (every
   command first moves what is still at the top, resumably, then rebuilds the page), and `snapshot-gallery.sh`
   reads `data/manifest.json` with a fallback to the old path.
   The tree above is the default. A repo that imports one platform at a time may keep a manifest and a coverage file
   in each platform folder instead of `data/`, and report an unnamed image where it lies instead of moving it to
   `other/`. What no layout changes: only the page at the top; one folder per platform; a full import (of the
   whole gallery, or of one platform) clears that scope's images and keeps its coverage; `--check` lists every PNG
   in every folder and fails on one no scenario expects, wherever it lies (the top included); the full check
   follows the last import and covers every platform.
   BChess keeps the default tree, once per gallery folder (`previews/`, and the Duo, iPad and Mac passes' own
   `previews/duo/`, `previews/ipad/`, `previews/mac/`, each with its page and its `data/`); its script
   carries the migration (its lifecycle tests cover it).
   **A public repo** (BChess is one): the manifest and the page hold no absolute path, and the PNGs are written
   without metadata.
4. **`scripts/snapshot-gallery.sh`**:
   - The simulator and builds per the global rules (`simpool`, `buildlock --folder <DerivedData>`):
     `SIMULATOR_UDID` if the caller passes one (never released), else `simpool acquire --spec iphone --pid $$`
     (then `ipad`, `duo`, one device after the other), and `simpool release` in the exit trap.
   - A repo that may run without the pool (a public repo, a fresh clone): when `simpool` is not on PATH, its
     own agent simulator (created if missing, booted with `simctl boot`, no Simulator.app window) under the
     old rule: `xcrun simctl list devices booted` first, wait (up to 10 min) for another one, never touch one
     it did not boot, a `trap` shuts down the one it booted. A private repo requires the pool.
   - Persistent DerivedData; `-skipPackageUpdates -disableAutomaticPackageResolution` once the packages are
     resolved (otherwise every run resolves remote packages).
   - `build-for-testing` once, then one `test-without-building -only-testing:<snapshot class>
     -parallel-testing-enabled NO -enableCodeCoverage NO -testLanguage en -testRegion <region>` (BChess: `US`).
   - The variables go in **xcodebuild's environment** as `TEST_RUNNER_<NAME>=… xcodebuild …`; written as
     arguments they become build settings and never reach the test.
   - The exit trap also runs on INT, TERM and HUP, so an interrupted run still releases its lease (a lease granted
     while the script is being signalled too).
   - The `test-without-building` runs under `buildlock --folder <DerivedData> --no-slot`: it compiles nothing, so it
     holds the folder but not a host build slot.
   - Import, `--check`, open the page (`--no-open` skips that: agents, scripted runs), print the timings (boot,
     build, test, total). It keeps the Mac awake for the run (`caffeinate -dims -w $$`, released when the script
     exits). `caffeinate` does not forward signals to a
     command it runs: use `-w $$`, or re-exec the script under it and test the signal path.
   - **Boundary line**: the gallery test prints its isolation and network counters (`gallery: boundaries …`);
     `network` counts the requests that reached the app's real session past the stub. The script
     fails the run, **before anything is imported**, when the line is missing or a counter is not zero, so the
     report's network-call count is a gate, not a note. The line must appear **exactly once** in each snapshot run's
     log (each device and each language reads its own log): two lines, even two zero ones, fail the run too.
     A map view (MapKit) loads its tiles outside the stub's reach, so a scenario that mounts one without the
     `liveMap` flag counts as a crossing, named in the log; the cards that show a map on purpose are listed on
     their own line (`gallery: declared MapKit tiles: <slugs>`), the one visible exception. A flagged scenario that
     mounts no map fails too (drop the flag), and a canary (a bare map, mounted first) fails the run when the probe
     sees no map view, so a zero count proves there is none rather than that the probe is disconnected
     (BChess: "Run" above; no map view in the app, so no map probe).
   - **Lifecycle tests**: `scripts/test_snapshot_gallery.sh` runs the script against stubs of `simpool`,
     `buildlock`, `xcodebuild` and `xcrun`, with PATH limited to the stubs and the system directories (no real
     pool, build slot or simulator), and proves the lease is released on success, on a failed acquire, build,
     test or check, and on a signal at each stage. It also proves each `--check` rule on tiny PNGs and a scratch
     scenario file (BChess's coverage: "Run" above).
   - Optional, when the hosted app shares state with the real one (a container, iCloud, defaults): build the gallery
     hosts under their own bundle id (a `.gallery` suffix through a bundle-id-suffix build setting the gallery's
     xcodebuilds override, the app's other configurations keeping their own value, such as `.debug` in Debug; no
     iCloud entitlement), so a run never touches the real app's data and the real app may stay open.
     BChess does not (its Mac gallery runs in the real app's container, under the container lock: run it with BChess
     closed).
5. **A Mac target**: an app-hosted macOS test renders each scenario with no simulator, **off screen**: a real
   `NSWindow` with an `NSHostingController` (so `.toolbar` and `NavigationSplitView` bridge to AppKit) and an
   `NSAppearance`, never ordered on screen, whose whole layer tree `CARenderer` draws into a Metal texture at 2x.
   It works with the screen locked, flashes nothing, and draws sidebars, toolbar glass, `PDFView` and materials as
   on screen; no ScreenCaptureKit, `cacheDisplay` or unlocked-screen check. The recipe, readiness without a visible
   window, sheets, `PDFView` waits and what differs from an on-screen capture (neutral dark mode, inactive
   selection, Retina only): [`mac-offscreen-renderer.md`](mac-offscreen-renderer.md). The Mac test also holds a
   second `buildlock --folder <the host app's container or cache folder> --no-slot`, so two worktrees never run
   the hosted app at once.

   **BChess's Mac pass** (APP-10): `scripts/snapshot-mac.sh [--only PATTERN] [--no-open]` runs
   `BChessMacGalleryTests/MacGallerySuites/MacSnapshotGalleryTests` (app-hosted by the real, sandboxed Mac app, in the
   `BChess (macOS)` scheme) over `BChessMacGalleryTests/MacGalleryScenarios.swift` and writes `previews/mac/index.html`
   (images in `previews/mac/mac/`; `CHECK OK [en]: 6 cards, ...`). The cards: the document window at 1440 x 900 (engine
   on, variations), the New Game sheet composited over it in its three layouts (Club, A friend, Maximum; each seeded
   through `NewGame.remember(in:)` into a scratch suite that `DocumentWindow(newGameDefaults:)` reads) and the
   Settings window (`.fits(width: 460)`). The fixtures both gallery targets use live in
   `BChessGalleryTests/GalleryFixtures.swift`. Differences off screen: the window reports itself visible so that its
   sheet attaches (it is never ordered on screen), the host's own launch window is closed by the test first, the
   container is read through base64 lines on stdout (`mac-gallery-file <name> <chunk>`), a 1x display fails by name,
   and the title bar has no document proxy icon. Run it with BChess closed; the mac gate runs the plain tests of the
   target under the container lock.
6. **Optional passes** when the audience needs them: a largest-Dynamic-Type pass, another device family (one
   simulator after the other). Another language only as the `--lang` runs above (store captures, review runs with
   the review set), never a language gallery page.

7. **Repo variants** are repo facts: a repo whose gallery is organised by language rather than platform
   (per-language pages and checks) records that in its own copy.

## Looking at a gallery as an agent

A contact sheet per platform folder, per the global rules: `contact-sheet previews/iphone -o
<scratch>/iphone.png` (light and dark side by side, labelled); a single PNG only to check one detail.

## The gate: `--check`

`--check` rebuilds the page from the PNGs on disk and fails on: a scenario of the manifest missing either
image (unless its entry is `skipped` with a reason), a stray PNG no scenario expects (in any folder, in the wrong
platform's folder, or of a skipped scenario), a duplicate slug, a light image that is dark or a dark one that is light
(mean luminance against a threshold; a `documentCanvas` scenario is judged as a pair instead, the dark image's
mean luminance at least 0.05 below the light one's; an `imagery` scenario is not judged for luminance), a dark image byte-identical to its light one, a light/dark pair whose images differ in pixel size, a blank image
(one colour everywhere) unless its scenario sets `drawsNothing`, an image that cannot be decoded or is not at the
render scale of its scenario's size (the entry's `points` x `scale`: 2x; 3x for the Duo's inner poses and every card of
the Duo pass; an entry without them fails), and
`.preferredColorScheme` or `\.locale` anywhere in the scenario file (its `//` and `/* */` comments aside, and a `\.locale` on a
line carrying `// gallery: allowed, <why>` on the same line, the marker read before the comment is stripped). An `--only` run replaces only its own images (and removes those of deleted scenarios) and its
partial check (`--check --only <pattern>`) judges those scenarios only, by every rule above (a stray image counts only when it belongs to one of them; every other stray is
the full check's business; the scenario-file and duplicate-slug rules stay whole-gallery rules; a scope that matches nothing fails); the full check covers every
scenario of the manifest. The `--lang` folders are not checked and never reach the page. A `/develop` landing gate is
done when the partial check of its scenarios passes; a full gallery (and `/testflight`'s full run) only when the full
check passes.

## Converting a repo (from `#Preview`s)

A planned change (`/develop`), in three gated steps:

1. Test, stub, fixtures and both scripts with **three** scenarios (one full screen with a store, one
   component, one widget if any). Gate: a cold and a warm run, timings and memory (`vm_stat`: active + wired +
   compressed, sampled during the run; summed RSS over-counts shared memory) recorded; the normal test run still
   passes with the gallery skipped.
2. Every `#Preview` becomes a scenario; delete every `#Preview` and `PreviewProvider`, and the preview-only data
   and helpers compiled into the app (move what the test needs into the test target; check that fixtures still
   parse with the current parser). Gate: `CHECK OK`, every target builds with 0 warnings, the tests pass, and
   every card read in both appearances.
3. This skill's repo facts and the repo's `AGENTS.md` (replace any "every view needs a `#Preview`" rule with
   "every screen needs a scenario"). Gate: Jean reviews the gallery.

Gotchas: xcodebuild can stay alive after a failed test (stop the process it
started, never one it did not); a view hard-wired to a shared singleton cannot use a private store (see Shared
singletons); old fixtures may be in a format the parser no longer reads.

Hermetic by construction: BChess has no network code (I5), so there is no stub; the boundary refuses any request on
the shared session and counts it, and the report quotes the run's `gallery: boundaries …` line. Every scenario keeps a human to move or a non-play position and the engine readout off
(`@AppStorage("showEngine")` reads its default from the scratch "BChessGallery" suite), so no search starts. The
test host launches with `-uiTestingFreshLibrary` (the scheme). Every PGN a scenario loads is a `Fixture`
constant, because `GameSession.init` silently falls back to an empty game on a rejected PGN: a test parses each
one. The scenario file `--check` reads for a forced appearance or locale is `GalleryScenarios.swift`.

## Report

The card count (per platform), the check line, the timings, the `gallery: boundaries …` line, and any
scenario that failed with its error's first line. Then the one thing this skill exists for: read at least the
new or changed screens with the Read tool, **in both appearances** and on every platform rendered, compare them
with the approved spec when there is one, and say what looks wrong (copy, hierarchy, truncation, an empty state
that should not be empty, a colour or border that vanishes in dark mode, low contrast). Screenshots nobody looks
at are not a gate. A visual finding is reported, not fixed in passing.
