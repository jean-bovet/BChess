# OPS-1 — BChess.xcodeproj in the JSON format, XcodeGen gone (#45)

Status: Implemented on main 2026-12-03 (plan Revision 3, two Codex rounds); landing gate green on 40b183c. Owed: the Xcode Cloud report of the next `/testflight` build (issue #45).
Revision 3 — Codex round 2: the compare also requires the base commit's totals (7 targets, 10 phases, 282 phase files) on each side.
Revision 2 — Codex round 1: the `git add` of `testflight/SKILL.md:270` replaces the two deleted paths; the parity capture validates its phase counts, with two red proofs; `noSigningTeam` rejects conditional keys at every level; a sixth guard, `membershipMatchesTheTable`.
Issue: [#45](https://github.com/jean-bovet/BChess/issues/45). Branch `jean-bovet/xcproj-json-45` (Orca worktree), from `main` at c303a71.
No engine, bridge, model or view change. Nothing is archived, uploaded or bumped. The pull request says `Refs #45`: the Xcode Cloud check after landing is owed.
Every number below comes from dry runs on scratch clones of c303a71 (Xcode 27.2 27B52, XcodeGen 2.48.0); nothing touched the worktree or a simulator.

## Problem

`project.yml` (248 lines) generates `BChess.xcodeproj/project.pbxproj` (1953 lines), and both are checked in. The generator
earns its keep only because a `pbxproj` is unreadable. Xcode 27.2's `project.xcproj` is readable JSON, XcodeGen cannot
write it (yonaskolb/XcodeGen#1655), and Chirpter (dee2222, `~/GitHub/Chirpter/planning/xcproj-json-10.md`), Folio, CaVa
and Insomnimac already moved. This plan reuses Chirpter's method and re-measures each finding on BChess.

Live mentions (`git grep -n -i "xcodegen\|pbxproj\|project\.yml" -- . ':!planning'`):

- `AGENTS.md:16,91,119,140`; `README.md:27` (and `:25`, "Requires Xcode 26 or later"; `:83` is the APP-1 history line);
  `Signing.xcconfig:1` (comment).
- `.claude/skills/develop/SKILL.md:86`, `develop/gates.md:135-136`, `testflight/SKILL.md:20,36,139,140,149-151,270`,
  `release/SKILL.md:67,70`, `app-icon/SKILL.md:15,21`.
- No script and no test reads the project file: `scripts/snapshot-gallery.sh`, `snapshot-mac.sh` and `elo-match.sh`
  only pass `-project BChess.xcodeproj -scheme …`; `ci_scripts/ci_post_clone.sh` writes `Signing.local.xcconfig` and
  knows nothing of the format; there is no `.github/` and no `.gitattributes`.

Left alone, on purpose: `Dependencies/gtest` (vendored; its own `xcode/gtest.xcodeproj` stays a `pbxproj`, nothing
builds it) and the `planning/*.md` documents that mention XcodeGen (history), `README.md:83` included.

## What the dry runs found

| Question | Result |
|---|---|
| Does `xcodegen generate` reproduce the committed project? | **Not byte for byte, and it never did**: the root-level `Signing.xcconfig` gets a random `TEMP_<uuid>` id on every run, inside an orphan group named after the checkout folder (`BChess`, `xcproj-json-45`, …). 5 lines differ, nothing else. The honest check is on the converted form: converting the committed project and converting a fresh `xcodegen generate` give **byte-identical** `project.xcproj` files |
| Headless conversion | `xcodebuild -project BChess.xcodeproj -convert-project xcproj` removes `project.pbxproj`, writes `project.xcproj` (1056 lines), touches nothing else. `xcprojformatter` is a no-op on the result |
| The orphan group | The converter parks `Signing.xcconfig` in a group "Recovered References" and points both configurations at `Recovered References/Signing.xcconfig`. The migration makes it a plain top-level file, `"file": "Signing.xcconfig"` |
| Per-file attributes | none: 189 file nodes, every membership a plain string, no compiler flags, no script or copy phase, no frameworks phase, no package |
| Synchronized folders by script | a JSON edit (parse, replace `files`, `xcprojformatter --update`) works; `xcodeproj group ls` shows 11 folders. Project 1056 → 471 lines |
| Parity, settings | `-showBuildSettings -json`, 7 targets × Debug/Release: **0 differences in 8291 values** (8277 without `Signing.local.xcconfig`) |
| Parity, phases | `xcrun xcodeproj target info` / `target phase info` (reads both formats, resolves folders): 10 phases, 282 phase files, **identical**; dependencies and product types too |
| Real builds | `build-for-testing` of both schemes (Mac ad hoc signed, iOS generic simulator), before and after: both succeed; **64 product files identical** (`Openings.pgn`, `PrivacyInfo.xcprivacy`, `ThirdPartyNotices.txt`, the Info.plists); the `*.SwiftFileList` of the 6 targets those schemes build identical (180 files). `BChessUCI` builds |
| A build rewrites the project? | no; `git status` shows only the three expected paths |
| Schemes | `xcshareddata/xcschemes/*.xcscheme` and `xcodecloud/manifest.json` untouched; all 7 `BlueprintIdentifier`s are target `"id"`s in `project.xcproj` |
| Signing | a sentinel `DEVELOPMENT_TEAM` in `Signing.local.xcconfig` resolves through `"file": "Signing.xcconfig"`, so `ci_post_clone.sh`'s path holds. No `legacy-team-id`, no `DEVELOPMENT_TEAM` in the project |
| A subfolder as an inclusion | **does not work**: one folder `Shared` owned by the apps, with `Engine` and `Bridge` as inclusions for `BChessUCI` and `BChessTests`, lost 18 and 37 files. Inclusions name files only. Hence four folders inside a group `Shared` |
| Xcode's own writer | `xcrun xcodeproj setting set MARKETING_VERSION 1.2` (then back to 1.1) leaves the migrated file byte-identical. A first draft listed `macOS.entitlements` as an exclusion: the writer **dropped it** (an entitlements file joins no phase, so the exclusion is noise). It is not listed |
| The version | `"MARKETING_VERSION": "1.1"` and `"CURRENT_PROJECT_VERSION": "110"` at project level; `git grep -h MARKETING_VERSION <commit> -- BChess.xcodeproj` reads it in both formats |
| `release-check` | on the migrated tree (once the file is tracked): `device families: ipad,iphone,mac; MARKETING_VERSION: 1.1`, 0 problems, same as today |
| `catalog-sync` | its source goes through `xcodebuild` only and says both formats work. Not run in the scratch clone (a clone is not in `repos.yaml`); step 1 runs `catalog-sync --check` in the worktree |
| Fail loudly | the migration stops, tree restored (`git status` empty), on: an ignored Swift file under a folder; an `excludes` added to `project.yml`; `compilerFlags` on a source (an object in `target-membership`); a `project.yml` ahead of the committed project; a second run |
| Xcode Cloud | `xcode-cloud workflows`: `TestFlight` enabled, `Default` disabled, both on "Latest Release (27B52)", which is Xcode 27.2. No workflow change needed |

Stray files, measured on the migrated clone with `target phase info`:

| File dropped in | Result |
|---|---|
| `iOS/build/Ignored.swift` (git-ignored), `iOS/.hidden.swift`, `iOS/AppDelegate 2.swift` (a Finder copy) | **compiled** by `BChess (iOS)` |
| `Shared/Engine/sub/stray.c` (a new subfolder) | compiled by the three targets it lists |
| `iOS/notes.md`, `macOS/Other.plist` | **resources** (ships) |
| `macOS/Other.entitlements`, `BChess/BChess-Bridging-Header.h`, any header | nothing |
| `BChessUITests/fixture.json` (a target with no resources phase) | nothing: a fixture there is silently not copied |

**Folders read the disk, not git.** An ignored or stray source file compiles here and is absent on Xcode Cloud, or
breaks the local build with a duplicate symbol. The migration refuses to run when one exists, and
`XcodeProjectTests` (below) holds it afterwards.

## Design

Conversion, then one edit of `files` and of the two `configurations[].file`. No setting moves, no target or scheme is
renamed. `targetTemplates: Engine` needs no `.xcconfig`: it holds sources only, which become two folders with four
owners.

| Becomes a synchronized folder | `target-membership` | `membership-exceptions` |
|---|---|---|
| `BChess` | `BChessUCI` | the two apps include `Openings.pgn` and `UCI/FENgineInfo+Extension.swift`; `BChessTests` includes those and `UCI/UCI.swift` |
| `BChessGalleryTests` | `BChessGalleryTests` | `BChessMacGalleryTests` includes `GalleryBoundaries.swift`, `GalleryFixtures.swift` |
| `BChessMacGalleryTests` | `BChessMacGalleryTests` | |
| `BChessTests` | `BChessTests` | excludes `Info.plist` (`gtest-all.cc` in `Helper/` compiles, as today) |
| `BChessUITests` | `BChessUITests` | |
| `iOS` | `BChess (iOS)` | excludes `Info.plist` |
| `macOS` | `BChess (macOS)` | excludes `Info.plist` |
| `Shared/Bridge`, `Shared/Engine` | the two apps, `BChessUCI`, `BChessTests` | |
| `Shared/Model` | the two apps, `BChessTests` | |
| `Shared/Views` | the two apps | (`project.yml`'s exclude of `Views/NewGameView_iOS.swift` is stale: the file is gone) |

**Left explicit:** the ten files at the root of `Shared/` (`Assets.xcassets`, `Localizable.xcstrings`,
`PrivacyInfo.xcprivacy`, `ThirdPartyNotices.txt`, `BChessUIApp.swift`, `ChessDocument.swift`, `SettingsView.swift`,
`FullMove.swift`, `Game.swift`, `PiecesFactory.swift`), in a group `Shared` beside its four folders: three of the
Swift files and the notices also belong to `BChessTests`, and a folder over all of `Shared` cannot give `Engine` to
the UCI tool (see the dry run). `Signing.xcconfig` is a top-level file. `Products` stays. The GoogleTest sources are
not project files: `BChessTests/Helper/gtest-all.cc` includes them through `HEADER_SEARCH_PATHS`.

`localizations.supported` (`Base, ar, de, fr, he, it`) comes through the conversion; from now on a new language is
added there by hand.

### The scripts are one-off and are not committed

`migrate-to-xcproj.py`, `xcproj-capture.py` and `xcproj-compare.py` live in the implementer's scratch folder, written
from the appendix, which is the durable record. They cannot run once `project.yml` is gone (they can only refuse),
nothing else calls them, and this branch waits on no other session, so Chirpter's "generated commit, dropped and
rebuilt against main" is not needed. If `main` gains a `project.yml` change before landing, step 1 is redone from the
appendix on the rebased tree.

### What holds the project's shape afterwards: `BChessTests/XcodeProjectTests.swift`

Nothing regenerates the project any more, so six small tests read `project.xcproj` (`JSONSerialization` with
`.json5Allowed`, which takes the trailing commas) and the disk. They run in the Mac step gate, on the machine where a
stray file would exist. `BChessTests` is not hosted and not sandboxed, so it can run `/usr/bin/git`. The repo root comes
from one helper, `repoRoot`, added to `BChessTests/Helper/TestSupport.swift` and used by `LocalizationCatalogTests.catalog()`
too (its second caller; today the two `deletingLastPathComponent()` lines are inline there).

### Where each comment of `project.yml` goes

JSON has no comments (every writer drops them). `AGENTS.md` gets a `**Project.**` paragraph and a short list, written
while `project.yml` still exists:

| `project.yml` | Reason | Goes to |
|---|---|---|
| 10 | the team comes from `Signing.xcconfig` → `Signing.local.xcconfig` | already in `Signing.xcconfig`; one clause in `AGENTS.md`, with "never commit what Xcode's Signing pane writes" |
| 27, 105, 119, 155, 211 | Xcode 27's recommended settings | nowhere (Xcode's own) |
| 31-32 | `SWIFT_EMIT_LOC_STRINGS`: `catalog-sync` refuses a catalog target without it | `AGENTS.md` list (`gates.md` § String Catalogs already says it) |
| 35 | the engine and the bridge compile into every target that needs the engine | `AGENTS.md` list: the folders' owners |
| 46-47, 75-76 | `productName` and the scheme rewrites | retired with the generator: the schemes are committed files Xcode owns |
| 131 | `BChessTests` compiles the app logic (`Shared/Model` and three files), which uses only Foundation, Observation and the bridge | `AGENTS.md` list |
| 143 | `BChessTests` depends on `BChessUCI` only so the tool is built beside the bundle for the UCI subprocess test | `AGENTS.md` list |
| 148 | `BCHESS_TEST_HOOKS=1` on `BChessTests` only: the search checkpoint of the engine tests | `AGENTS.md` list |
| 188, 208 | the gallery tests take the app's bridging header (scenarios build views over bridge types) | `AGENTS.md` list |
| 193 | what the Mac gallery target is | already in `AGENTS.md` § Layout |
| 226, 240 | the schemes' test arguments `-ApplePersistenceIgnoreState YES` (Mac: no restored windows) and `-uiTestingFreshLibrary` (iOS: empty library, no search) | `AGENTS.md` list |

### The references

- `AGENTS.md:16`: "`BChess.xcodeproj/project.xcproj` — the project, Xcode's JSON format (Xcode 27.2 or later to open or build)".
- `AGENTS.md:91`, replaced by: "**Project.** Edit `BChess.xcodeproj/project.xcproj` in Xcode, by hand or with
  `xcrun xcodeproj`; there is no generator. After a hand edit: `xcrun xcprojformatter --update BChess.xcodeproj &&
  xcrun xcodeproj target list -P BChess.xcodeproj`. **Synchronized folders:** a file added under `BChess/`, `iOS/`,
  `macOS/`, `Shared/Engine`, `Bridge`, `Model`, `Views` or a test folder joins its targets with no project edit: a
  source compiles, anything else ships as a resource (or is silently not copied in a target without a resources
  phase), so only tracked sources go there and nothing git-ignored (`XcodeProjectTests`). A file at the root of
  `Shared/` is added to the project explicitly. The team never enters the project: Xcode's Signing pane writes it
  there, never commit that." Then the list above.
- `AGENTS.md:119`: "After a new language, add it to `localizations.supported` in `project.xcproj` (`XcodeProjectTests`
  fails until then)". `AGENTS.md:140` (don't touch the project by hand) goes.
- `README.md:25,27`: Xcode 27.2 or later; the project is `project.xcproj`, no generation step.
- `Signing.xcconfig:1`: "(the base configuration of Debug and Release in the project)".
- `develop/SKILL.md:86`: `MARKETING_VERSION` in `BChess.xcodeproj/project.xcproj`. `develop/gates.md:135-136`: the
  `xcodegen` sentence becomes the after-a-hand-edit line above.
- `testflight/SKILL.md`: `:20` "the project is `BChess.xcodeproj/project.xcproj`, checked in"; `:36`
  `CURRENT_PROJECT_VERSION` "in the project"; `:139,140` lose the `project.yml` pathspec (`BChess.xcodeproj` stays);
  `:149-151` the bump is `xcrun xcodeproj setting set MARKETING_VERSION <v> -P BChess.xcodeproj` (measured: it changes
  that one line), committed as `BChess.xcodeproj/project.xcproj` alone; `:270` **replaces** both `project.yml` and
  `BChess.xcodeproj/project.pbxproj` with `BChess.xcodeproj/project.xcproj` (`git add` fails on a path that no longer
  exists): `git add TestFlight/WhatToTest.en-US.txt BChess.xcodeproj/project.xcproj`.
- **No command keeps a deleted path.** Every mention in the list at the top is replaced or removed, never added to:
  after step 3 no command, pathspec or sentence in `AGENTS.md`, `README.md`, `Signing.xcconfig`, `.claude`, `scripts`
  or `ci_scripts` names `project.yml` or `project.pbxproj` (`README.md:83`, history, aside), and the grep of step 3
  proves it.
- `release/SKILL.md:67,70`: the version is in the project; `git show <candidate>:project.yml | grep …` is replaced by
  `git grep -h MARKETING_VERSION <candidate> -- BChess.xcodeproj` (reads both formats, so a candidate older than this
  change still answers).
- `app-icon/SKILL.md:15,21`: the setting is in `project.xcproj`; a `.icon` is added to both app targets in the
  project, no regeneration.
- `scripts/`, `ci_scripts/`: nothing to change. `scripts/elo-match.sh` builds an older base commit from `git archive`:
  `xcodebuild` reads that commit's `pbxproj` as before.

## Alternatives rejected

- **One folder over `Shared/`.** Measured: a subfolder cannot be an inclusion. The reverse (every target owns `Shared`,
  the tool and the tests exclude) would make each new view join the UCI tool by default.
- **Convert and keep explicit groups.** Every new file would still need a project edit, which is the cost being removed.
- **An `.xcconfig` for the Engine template.** The template holds no settings.
- **Committing the scripts, then removing them** (Chirpter). That served a redo against a moving `main`; here it would
  be two commits that cancel out.
- **A byte comparison of `xcodegen generate`.** It can never pass (random ids); the converted forms are compared instead.
- **Keeping `macOS.entitlements` as an exclusion "to be safe".** Xcode's writer removes it on the next save, which
  would show as an unexplained diff.
- **A membership manifest file, or a second parser for it.** The table of owners is a dozen lines inside
  `XcodeProjectTests` (`membershipMatchesTheTable`), read with the JSON the file already loads. (Revision 1 left the
  table out, on the claim that a lost owner breaks the build at once: not true for a resource.)
- **A `.gitattributes` or a merge driver.** A text file; git's default is enough.

## Test plan

**Parity (step 1), before against after, in the worktree:** `xcproj-capture.py` on the clean tree, the migration,
`xcproj-capture.py` again, `xcproj-compare.py`: `parity: 0 differences in 8291 setting values, 10 phases, 282 phase
files, 7 targets` (the counts are part of the result, and validated: the capture exits 1 on a target with no phase,
on a phase with no file, and on a phase whose parsed file rows differ from the `Files` count `target info` prints;
the compare exits 1 unless every phase has the same non-zero count on both sides, and unless each side holds exactly
7 targets, 10 phases and 282 phase files, the totals measured on the base commit, so a phase skipped on both sides
fails too). **Two red proofs of the compare,
on a scratch clone of the base commit** (through `project.yml` and `xcodegen generate`, captured before and after):
`Shared/SettingsView.swift` taken from `BChess (macOS)` and given to `BChessTests` (one target to another), and the
same file given `buildPhase: resources` (sources to resources); each must make `xcproj-compare.py` exit 1 with
`SettingsView.swift` named as lost in one phase and gained in the other. Then the product file lists and the `*.SwiftFileList`s of a
`build-for-testing` of both schemes and of `BChessUCI`, built once on the old tree (`<dd>/base`) and once on the new
(`<dd>`), identical; `git status --porcelain` showing exactly `project.pbxproj` deleted, `project.yml` deleted,
`project.xcproj` new; the sentinel team resolving; `catalog-sync --check` printing "catalog unchanged";
`release-check .` unchanged once the file is staged.

**`BChessTests/XcodeProjectTests.swift`** (new, Swift Testing, `nonisolated`; the real project is the fixture and a
missing file fails through `#require`):

- `everyFileInAFolderIsTracked` — walks each `"kind": "folder"` on disk, hidden files and ignored subfolders
  included (`.DS_Store` aside, symbolic links counted as files), against `git ls-files` (read once). Proves an ignored, hidden or Finder-copied source cannot pass
  a gate. Red proof: `iOS/build/Ignored.swift` under a scratch `.gitignore`, and an untracked `iOS/AppDelegate 2.swift`.
- `foldersHoldOnlySourcesAndNamedFiles` — every file in a folder is a source or a header (`.swift .c .cc .cpp .m
  .mm .h .hpp`) or one of `iOS/Info.plist`, `macOS/Info.plist`, `macOS/macOS.entitlements`, `BChessTests/Info.plist`,
  `BChess/Openings.pgn`. Proves no note, plist or fixture ships or goes uncopied by accident. Red proof: `iOS/notes.md`.
- `sharedRootFilesAreInTheProject` — the files directly in `Shared/` are exactly the explicit children of the group.
  Proves a new root file is not silently left out. Red proof: an extra `Shared/Extra.swift`.
- `noSigningTeamOrAbsolutePath` (also: no string value starts with `/` or contains `/Users/`; red proof: a
  `HEADER_SEARCH_PATHS` entry `/Users/someone/include`) — no key that **starts with** `DEVELOPMENT_TEAM`, conditional forms included
  (`DEVELOPMENT_TEAM[sdk=iphoneos*]`), in any settings dictionary: the project's, every target's, and every
  configuration of both (the test walks the whole JSON, so no level is skipped); every `legacy-team-id` absent or
  empty (public repo). Red proof: `"DEVELOPMENT_TEAM[sdk=iphoneos*]"` added to one target's Release configuration.
- `membershipMatchesTheTable` — one short table in the test, compared with the JSON the file already reads (no
  manifest file, no second parser). For each explicit file (the ten at the root of `Shared/`, and `Signing.xcconfig`,
  which has no owner): its owning targets and its phase (sources or resources; a plain membership string means the
  phase of the file's type, any other form is compared as written), and each owner has that phase in its
  `build-phases`. For each of the eleven folders: its `target-membership` and its `membership-exceptions` (the Design
  table); each folder owner has a `compile-sources` phase, and a target that includes a non-source file has a
  `resources` phase. A file or folder missing from the table, or from the project, fails. Proves what the other tests cannot: an
  explicit resource that loses a target still builds and passes them. Red proof: `BChess (macOS)` removed from the
  owners of `Shared/PrivacyInfo.xcprivacy` (the build stays green, the test fails naming the file).
- `knownRegionsMatchTheCatalog` — `localizations.supported` minus `Base` equals `LocalizationCatalogTests.languages`,
  `development` is `en`. Replaces what XcodeGen derived. Red proof: `he` removed.

Red proofs follow `gates.md`: the mutation is a scratch file or one edited line, restored with `git checkout --` or
removed, `git status` clean after.

**Landing gate (step 4), fresh `<dd>`:** the running-app check; the six lines of the test gate without
`-only-testing` (every GoogleTest case executed, the count read); the four warnings lines; a Release build of each app
as Xcode Cloud compiles it (`-target "BChess (iOS)" -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO` and
`-target "BChess (macOS)" -configuration Release`, own `SYMROOT`, under `buildlock`); `scripts/snapshot-gallery.sh`
(iPhone, full) and `scripts/snapshot-mac.sh`, each `CHECK OK`, judged on the contact sheet (no pixel should move; no
new card to read); the grep above returning only `planning/` and `README.md:83`. No Duo or language pass: target
membership does not depend on the device or the language. No UI change, so nothing is shown to Jean beyond the two
`CHECK OK` lines.

**Owed, Jean's:** open the project once in Xcode (the folders show, no prompt, a save leaves `git diff` empty); after
landing, `~/GitHub/maestro/bin/xcode-cloud report` on the next `/testflight` build (the only enabled workflow runs on
`testflight`, so that build is the first Cloud proof).

## Invariants

- **I1 — Files keep opening: not applicable.** No source changes; the same files compile (lists identical).
- **I2 — Search results: not applicable.**
- **I3 — The engine stays portable: holds.** `Shared/Engine` is a folder of plain C++; `scripts/bench.sh` builds it
  without Xcode as before.
- **I4 — The UCI tool keeps working: holds.** `BChessUCI` keeps its three Swift files and the engine; it builds, and
  `UCIProcessTests` runs it in the gate.
- **I5 — Private and offline: holds.** `Shared/PrivacyInfo.xcprivacy` stays an explicit resource of both apps and is
  in both built bundles; `membershipMatchesTheTable` keeps both owners.
- **The team out of git (public repo): at risk, held.** Nothing regenerates the file, so a team Xcode writes would
  stay: `noSigningTeam` fails on it, and the migration refuses one.

## Risks and rollout

- **A stray file compiles or ships.** Held by the two folder tests and the `AGENTS.md` rule.
- **A file or folder loses an owner, or changes phase.** A lost source breaks the build; a lost resource does not.
  Held by `membershipMatchesTheTable`; a wanted change edits the table in the same commit.
- **The Mac gates need a team in the worktree.** `Signing.local.xcconfig` is absent here and the Mac app signs with
  "Apple Development": before step 1 the implementer writes it from maestro's `global/signing.txt` (git-ignored, the
  global rules). The dry run built ad hoc (`CODE_SIGN_IDENTITY=-`) instead.
- **Xcode 27.2 or later** is needed to open or build; this Mac and Xcode Cloud are on 27B52.
- **Compile order inside a folder** may differ from a group's; the lists compare sorted. Nothing here depends on it.
- **File-format compatibility, a real device:** not touched; no game file, no runtime code.
- **Rollback:** revert the squash commit, which restores `project.pbxproj` and `project.yml`.
- **Other branches:** no pull request is open. A later branch with new files in a folder needs nothing.

Noticed, not changed: `testflight/SKILL.md:17` says a push to `main` runs a build-only workflow, but `Default` is
disabled in App Store Connect; `gates.md:175` names a `BChessAppTests/` folder that does not exist; the index row of
APP-18 still says "Proposed".

## Decisions taken

- Area and number `OPS-1`: the project and CI belong to `OPS`, and no `OPS` plan exists yet.
- Four folders inside a group `Shared`, ten explicit root files: the only shape that reaches parity (measured).
- The scripts stay in the scratch folder, the appendix is the record: one-off, unrunnable afterwards, no redo needed.
- `XcodeProjectTests` with six tests, each naming a hole nothing else closes. Chirpter's membership-table test, left
  out in Revision 1, is in as `membershipMatchesTheTable`: the other guards check presence and git tracking, not which
  target owns a file or in which phase, and an explicit resource that loses a target builds and passes them. It stays
  one table in the test: no manifest file, no second parser.
- The parity capture validates its own counts and the compare has two red proofs: a parsing failure cannot read as
  "0 differences".
- `repoRoot` moves to `TestSupport.swift`: `XcodeProjectTests` is its second caller.
- The comments' reasons go to `AGENTS.md` (there is no design doc); Xcode's recommended settings need no reason.
- `README.md:83` and `planning/` keep the word XcodeGen: they record what APP-1 did.
- `macOS.entitlements` is not an exclusion: Xcode's writer drops it.
- The version is read with `git grep … -- BChess.xcodeproj` and bumped with `xcrun xcodeproj setting set`: both
  measured, the first works on candidates from before this change.
- The gallery run is iPhone and Mac in English, no Duo or language pass.
- A local Release build of both apps joins the landing gate: the nearest thing to the Cloud archive without archiving.
- The project and `project.yml`'s deletion are one commit; the guards and the docs follow, so every step is green.

## Decision left open for Jean

None.

## Steps

1. **The project** — first, on a scratch clone, the two red proofs of the compare (a file moved to another target, a file moved from sources to resources: each exits 1 naming the file); then in the worktree, from the appendix's scripts in the scratch folder: capture, migrate, capture, compare (0 differences, every phase count non-zero and equal), the before/after product and Swift file lists, the sentinel, `catalog-sync --check`, `release-check`; commit `project.xcproj` added, `project.pbxproj` and `project.yml` removed; the step gate.
2. **The guards** — `BChessTests/XcodeProjectTests.swift` (six tests, each with its red proof: seven mutations, the tracked-file test has two), `repoRoot` in `TestSupport.swift` used by `LocalizationCatalogTests`; the step gate.
3. **The references** — `AGENTS.md` (Layout, the Project paragraph and its list, Languages, Don't touch), `README.md`, `Signing.xcconfig`, the five skill files, every mention replaced or removed (the `git add` of `testflight/SKILL.md:270` names `BChess.xcodeproj/project.xcproj` only); the grep returns only `planning/` and `README.md:83`; docs-only checks.
4. **The landing gate** — the gates of the test plan on a fresh build folder; this plan's status line and its index row updated; the branch pushed.

## Appendix: the scripts, as dry-run

Every result above came from these three files (python3, standard library), run as written. `<repo>` is the worktree.

### `migrate-to-xcproj.py <repo>`

```python
#!/usr/bin/env python3
"""migrate-to-xcproj.py <repo>: BChess.xcodeproj from XcodeGen's project.pbxproj to project.xcproj with synchronized folders.

Run once from a clean tree. xcodegen generate (must convert to the same project as the committed one) ->
xcodebuild -convert-project -> check the converted project against the tables below -> groups become folders ->
xcprojformatter -> project.yml goes. It never commits; a failure puts the tree back.
"""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(sys.argv[1]).resolve()
PROJECT = ROOT / "BChess.xcodeproj"
FILE = PROJECT / "project.xcproj"

IOS, MAC, UCI, TESTS = "BChess (iOS)", "BChess (macOS)", "BChessUCI", "BChessTests"
ENGINE = [IOS, MAC, UCI, TESTS]
# folder: (its targets, {target: files it leaves out}, {other target: files it also takes})
FOLDERS = {
    "BChess": ([UCI], {}, {
        IOS: ["Openings.pgn", "UCI/FENgineInfo+Extension.swift"],
        MAC: ["Openings.pgn", "UCI/FENgineInfo+Extension.swift"],
        TESTS: ["Openings.pgn", "UCI/FENgineInfo+Extension.swift", "UCI/UCI.swift"],
    }),
    "BChessGalleryTests": (["BChessGalleryTests"], {}, {"BChessMacGalleryTests": ["GalleryBoundaries.swift", "GalleryFixtures.swift"]}),
    "BChessMacGalleryTests": (["BChessMacGalleryTests"], {}, {}),
    "BChessTests": ([TESTS], {TESTS: ["Info.plist"]}, {}),
    "BChessUITests": (["BChessUITests"], {}, {}),
    "iOS": ([IOS], {IOS: ["Info.plist"]}, {}),
    "macOS": ([MAC], {MAC: ["Info.plist"]}, {}),  # macOS.entitlements joins no phase: Xcode drops an exclusion for it
    "Shared/Bridge": (ENGINE, {}, {}),
    "Shared/Engine": (ENGINE, {}, {}),
    "Shared/Model": ([IOS, MAC, TESTS], {}, {}),
    "Shared/Views": ([IOS, MAC], {}, {}),
}
APPS = [IOS, MAC]
# What stays an explicit reference in the group Shared: file -> (targets, phase)
EXPLICIT = {
    "Shared/Assets.xcassets": (APPS, "resources"),
    "Shared/BChessUIApp.swift": (APPS, "compile-sources"),
    "Shared/ChessDocument.swift": (APPS, "compile-sources"),
    "Shared/FullMove.swift": (APPS + [TESTS], "compile-sources"),
    "Shared/Game.swift": (APPS + [TESTS], "compile-sources"),
    "Shared/Localizable.xcstrings": (APPS, "resources"),
    "Shared/PiecesFactory.swift": (APPS + [TESTS], "compile-sources"),
    "Shared/PrivacyInfo.xcprivacy": (APPS, "resources"),
    "Shared/SettingsView.swift": (APPS, "compile-sources"),
    "Shared/ThirdPartyNotices.txt": (APPS + [TESTS], "resources"),
}
SOURCES = (".swift", ".c", ".cc", ".cpp", ".m", ".mm")
NOTHING = (".h", ".hpp", ".entitlements")
RESOURCE_PHASE = {IOS, MAC, TESTS}


def run(*command):
    subprocess.run(command, cwd=ROOT, check=True)


def output(*command):
    return subprocess.run(command, cwd=ROOT, check=True, capture_output=True, text=True).stdout


def relaxed(text):
    return json.loads(re.sub(r",(\s*[}\]])", r"\1", text))


def leaves(node, prefix=""):
    for child in node.get("children", []):
        path = f"{prefix}{child.get('path', child.get('name'))}"
        if child.get("kind") == "group":
            yield from leaves(child, path + "/")
        else:
            yield path, child


def expected(path):
    """What the folders give a tracked file: target/phase strings, sorted."""
    folder = max((f for f in FOLDERS if path.startswith(f + "/")), key=len, default=None)
    if folder is None:
        key = next((e for e in EXPLICIT if path == e or path.startswith(e + "/")), None)
        return sorted(f"{t}/{EXPLICIT[key][1]}" for t in EXPLICIT[key][0]) if key else None
    relative = path[len(folder) + 1:]
    targets, out, extra = FOLDERS[folder]

    def named(names):
        return any(relative == n or relative.startswith(n + "/") for n in names)
    owners = [t for t in targets if not named(out.get(t, []))] + [t for t, names in extra.items() if named(names)]
    if path.endswith(NOTHING):
        return []
    if path.endswith(SOURCES):
        return sorted(f"{t}/compile-sources" for t in owners)
    return sorted(f"{t}/resources" for t in owners if t in RESOURCE_PHASE)


def check(project, tracked):
    problems = []
    members = {}
    for top in project["files"]:
        if top.get("name") == "Products":
            continue
        for path, node in leaves({"children": [top]}):
            extra = [k for k in node if k not in ("path", "target-membership")]
            extra += [m for m in node.get("target-membership", []) if not isinstance(m, str)]
            if extra:
                problems.append(f"{path} carries {extra}, which a folder would drop")
            members[path] = sorted(map(str, node.get("target-membership", [])))
    for target in project["targets"]:
        if target.get("legacy-team-id") or any(k.startswith("DEVELOPMENT_TEAM") for k in target["build-settings"]):
            problems.append(f"target {target['name']} names a team")
        if any(not isinstance(p, str) for p in target["build-phases"]):
            problems.append(f"target {target['name']} has a script or copy phase")
    if members.pop("Recovered References/Signing.xcconfig", None) != []:
        problems.append("Signing.xcconfig is not where the conversion left it")
    for path in sorted(set(members) - set(tracked)):
        if not any(t.startswith(path + "/") for t in tracked):
            problems.append(f"{path} is in the project but not a tracked file under a folder")
    for path in tracked:
        want = expected(path)
        # a tracked asset catalog is one node in the project
        node = next((m for m in members if path == m or path.startswith(m + "/")), None)
        have = members.get(node, [])
        if want != have:
            problems.append(f"{path}: the project has {have}, the folders would give {want}")
    return problems


def to_folders(project):
    def entry(path, name):
        targets, out, extra = FOLDERS[path]
        node = {"kind": "folder", "path": name, "target-membership": targets}
        exceptions = [{"target": t, "exclusions": names} for t, names in out.items()]
        exceptions += [{"target": t, "inclusions": names} for t, names in extra.items()]
        if exceptions:
            node["membership-exceptions"] = exceptions
        return node
    files = [entry(p, p) for p in sorted(FOLDERS, key=str.lower) if "/" not in p]
    nested = sorted(p for p in FOLDERS if "/" in p)
    shared = next(n for n in project["files"] if n.get("path") == "Shared")
    loose = [c for c in shared["children"] if c.get("kind") != "group"]
    files.append({"kind": "group", "path": "Shared", "children": [entry(p, p.split("/")[1]) for p in nested] + loose})
    files.append({"path": "Signing.xcconfig"})
    files += [n for n in project["files"] if n.get("name") == "Products"]
    project["files"] = files
    for configuration in project["configurations"]:
        assert configuration["file"] == "Recovered References/Signing.xcconfig", configuration
        configuration["file"] = "Signing.xcconfig"


def converted():
    run("xcodebuild", "-project", "BChess.xcodeproj", "-convert-project", "xcproj")
    return FILE.read_text()


def main():
    if not (ROOT / "project.yml").exists():
        sys.exit("migrate: no project.yml, this tree is already migrated")
    if output("git", "status", "--porcelain"):
        sys.exit("migrate: the tree is not clean")
    tops = sorted({f.split("/")[0] for f in FOLDERS})
    # -o without --exclude-standard: ignored files too
    stray = [p for p in output("git", "ls-files", "-o", *tops).split("\n") if p and not p.endswith(".DS_Store")]
    if stray:
        sys.exit(f"migrate: files git does not track under a folder, which would compile here and not on Xcode Cloud: {stray}")
    try:
        migrate(tops)
    except BaseException:
        run("git", "checkout", "--", "BChess.xcodeproj", "project.yml")
        FILE.unlink(missing_ok=True)
        raise


def migrate(tops):
    committed = converted()
    run("git", "checkout", "--", "BChess.xcodeproj")
    FILE.unlink()
    run("xcodegen", "generate")
    text = converted()
    if text != committed:
        sys.exit("migrate: xcodegen generate does not reproduce the committed project")
    project = relaxed(text)
    tracked = [p for p in output("git", "ls-files", *tops).split("\n") if p]
    problems = check(project, tracked)
    if problems:
        sys.exit("migrate: the project is not what the tables describe:\n  " + "\n  ".join(problems))
    to_folders(project)
    FILE.write_text(json.dumps(project, indent=2))
    run("xcrun", "xcprojformatter", "--update", str(PROJECT))
    run("xcrun", "xcodeproj", "target", "list", "-P", str(PROJECT))
    (ROOT / "project.yml").unlink()


if __name__ == "__main__":
    main()
```

### `xcproj-capture.py <repo> <out.json>`

```python
#!/usr/bin/env python3
"""xcproj-capture.py <repo> <out.json>: every target's resolved build settings (Debug, Release) and the files of each build phase.

Exits 1 when a target shows no phase, or a phase's file rows are none or not the count `target info` prints.
"""
import json
import re
import subprocess
import sys

repo, out = sys.argv[1], sys.argv[2]
P = "BChess.xcodeproj"


def run(*command):
    return subprocess.run(command, cwd=repo, check=True, capture_output=True, text=True).stdout


targets = json.loads(run("xcodebuild", "-project", P, "-list", "-json"))["project"]
result = {"list": targets, "settings": {}, "phases": {}, "info": {}}
files = 0
for target in targets["targets"]:
    for config in targets["configurations"]:
        dump = json.loads(run("xcodebuild", "-project", P, "-target", target, "-configuration", config, "-showBuildSettings", "-json"))
        result["settings"][f"{target}/{config}"] = dump[0]["buildSettings"]
    info = run("xcrun", "xcodeproj", "target", "info", "-P", P, "--target", target)
    result["info"][target] = info
    # the table of `target info`: "#  Kind  Files", one row per phase
    table = re.findall(r"^(\d+)\s+(\S+)\s+(\d+)\s*$", info, re.M)
    if not table:
        sys.exit(f"capture: no phase read for target {target}:\n{info}")
    for index, kind, count in table:
        text = run("xcrun", "xcodeproj", "target", "phase", "info", "-P", P, "--target", target, index)
        rows = [line for line in text.split("\n") if line.startswith("  ")]  # as xcproj-compare.py reads them
        if not rows or len(rows) != int(count):
            sys.exit(f"capture: {target} phase {index} ({kind}): {len(rows)} file rows read, target info says {count}:\n{text}")
        result["phases"][f"{target}/{index}"] = text
        files += len(rows)
json.dump(result, open(out, "w"), indent=1, sort_keys=True)
print(len(result["settings"]), "settings dumps,", sum(len(v) for v in result["settings"].values()), "values,", len(result["phases"]), "phases,", files, "phase files")
```

### `xcproj-compare.py <old.json> <new.json>`

```python
#!/usr/bin/env python3
"""xcproj-compare.py old.json new.json: exit 1 with every difference."""
import json
import sys

old, new = (json.load(open(p)) for p in sys.argv[1:3])
problems = []
values = 0
if old["list"] != new["list"]:
    problems.append(f"targets, configurations or schemes differ: {old['list']} / {new['list']}")
for key in sorted(set(old["settings"]) | set(new["settings"])):
    a, b = old["settings"].get(key, {}), new["settings"].get(key, {})
    for name in sorted(set(a) | set(b)):
        values += 1
        if a.get(name) != b.get(name):
            problems.append(f"{key} {name}: {a.get(name)!r} -> {b.get(name)!r}")


def files(text):
    lines = text.split("\n")
    head = [l for l in lines if l.startswith("Kind:")]
    return head, sorted(l.strip() for l in lines if l.startswith("  "))


rows = 0
for key in sorted(set(old["phases"]) | set(new["phases"])):
    a, b = files(old["phases"].get(key, "")), files(new["phases"].get(key, ""))
    rows += len(a[1])
    if a[0] != b[0]:
        problems.append(f"phase {key}: {a[0]} -> {b[0]}")
    for name in sorted(set(a[1]) ^ set(b[1])):
        problems.append(f"phase {key}: {name} {'lost' if name in a[1] else 'gained'}")
    if len(a[1]) != len(b[1]) or not a[1]:
        problems.append(f"phase {key}: {len(a[1])} files -> {len(b[1])} (must be equal and not zero)")
if not old["phases"] or not values:
    problems.append("nothing was captured: no phase or no setting value")
# The totals measured on the base commit: a phase the capture skipped on both sides would otherwise pass.
for side, data in (("before", old), ("after", new)):
    got = (len(data["info"]), len(data["phases"]), sum(len(files(t)[1]) for t in data["phases"].values()))
    if got != (7, 10, 282):
        problems.append(f"{side}: {got} targets, phases, phase files; expected (7, 10, 282)")
for key in sorted(set(old["info"]) | set(new["info"])):
    strip = lambda t: [l for l in t.split("\n") if l.startswith(("Name", "Kind", "Product", "Dependencies"))]
    if strip(old["info"].get(key, "")) != strip(new["info"].get(key, "")):
        problems.append(f"target info {key} differs")
print(f"parity: {len(problems)} differences in {values} setting values, {len(old['phases'])} phases, {rows} phase files, {len(old['info'])} targets")
print("\n".join(problems[:80]))
sys.exit(1 if problems else 0)
```

### The product and Swift file lists

In each build folder (`<dd>/base` built on the tree before the migration, `<dd>` after), from `…/Build/Products/<configuration>`:
`find . -type f -not -path '*.dSYM/*' -not -path '*.swiftmodule/*' | sort`, and every `*.SwiftFileList` under
`…/Build/Intermediates.noindex` (arm64) with its paths made relative to the repo and sorted. The dry run: 64 product
files and 180 Swift files in 6 lists, identical (`BChessUCI`'s list, 3 files, was built on the migrated side only).
