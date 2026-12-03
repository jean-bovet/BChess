# AGENTS.md — working agreement for BChess

Open-source chess app: a C++ bitboard engine with a SwiftUI front end for iOS and macOS, plus a
UCI command-line tool. Process: `.claude/skills/develop/`. Plans: `planning/`.

## Layout

- `Shared/Engine/` — the C++ engine (portable C++, no Apple frameworks).
- `Shared/Bridge/` — Objective-C++ wrapper (`FEngine*`) that Swift sees through the bridging header.
- `Shared/` — SwiftUI views and game model compiled by both apps. `iOS/` and `macOS/` — per-platform
  shells and Info.plists.
- `BChess/` — the `BChessUCI` command-line tool.
- `BChessTests/` — engine tests (GoogleTest cases plus Swift tests). `BChessGalleryTests/` — the iOS-hosted gallery:
  the scenarios and the snapshot test. `BChessMacGalleryTests/` — the Mac gallery scenarios and hosted Mac tests.
- `Dependencies/gtest` is vendored.
- `BChess.xcodeproj/project.xcproj` — the project, in Xcode's JSON format (Xcode 27.2 or later to open or build).
- Docs: `docs/elo.md` (measuring BChess's Elo, `scripts/elo-match.sh`), `docs/licensing.md` (third-party material).

**Stack.** SwiftUI, Swift 6 language mode, Observation (`@Observable`), Swift Testing for new
tests. iOS 18 / macOS 15 minimum, built and tested with the current Xcode against the iOS 26 /
macOS 26 SDKs.

## Build and test

**Done when.** The test and warning gates in `/develop` are green, including every engine
GoogleTest case actually executed. The test gate, as `/develop` runs it (`<dd>` is the gate's build folder; run the
last three lines in one shell):

```sh
caffeinate -is buildlock --folder <dd>/dd-mac -- xcodebuild build-for-testing -scheme "BChess (macOS)" -destination 'platform=macOS' -derivedDataPath <dd>/dd-mac
caffeinate -is buildlock --folder ~/Library/Containers/ch.arizona-software.BChess --no-slot -- buildlock --folder <dd>/dd-mac --no-slot -- xcodebuild test-without-building -scheme "BChess (macOS)" -destination 'platform=macOS' -derivedDataPath <dd>/dd-mac
caffeinate -is buildlock --folder <dd>/dd-uci -- xcodebuild -scheme BChessUCI -destination 'platform=macOS' -derivedDataPath <dd>/dd-uci build
caffeinate -is buildlock --folder <dd>/dd-ios -- xcodebuild build-for-testing -scheme "BChess (iOS)" -destination 'generic/platform=iOS Simulator' -derivedDataPath <dd>/dd-ios
udid=$(simpool acquire --spec iphone --pid $$); trap 'simpool release "$udid" --app ch.arizona-software.BChess' EXIT
caffeinate -is buildlock --folder <dd>/dd-ios --no-slot -- xcodebuild test-without-building -scheme "BChess (iOS)" -destination "id=$udid" -parallel-testing-enabled NO -collect-test-diagnostics never -derivedDataPath <dd>/dd-ios
```

The warnings gate and the gallery gate are in `/develop`.

**Builds and simulators.** Every local `xcodebuild` runs under `buildlock --folder <its DerivedData> -- xcodebuild …`;
iOS simulator tests run on a simulator leased with `simpool acquire --spec iphone --pid $$` and given back with
`simpool release <udid>` (also on failure), with `-parallel-testing-enabled NO` and one `-destination`. Never create,
boot or shut down a simulator by hand. `scripts/snapshot-gallery.sh` and `scripts/elo-match.sh` do this themselves
(never wrap them); without `simpool`/`buildlock` on PATH they fall back to plain `xcodebuild` (and, for the gallery,
its own "BChess Agent" simulator). One gallery run per repo at a time, across worktrees: a second
`scripts/snapshot-gallery.sh` or `scripts/snapshot-mac.sh` waits (`BCHESS_SNAPSHOT_LOCK_WAIT`, default 600 s), then
exits 75 naming the holder.

**Gallery.** `/preview-gallery` renders the scenarios on iOS (`scripts/snapshot-gallery.sh`, and `--device duo` for the
iPhone Duo pass; lifecycle tests `scripts/test_snapshot_gallery.sh`); `scripts/snapshot-mac.sh` renders the Mac
scenarios off screen.

**String Catalog.** After adding or changing strings, sync the catalog headless and translate the new keys:

```sh
catalog-sync              # builds both apps, adds new keys, marks unused ones stale
catalog-sync --delete-stale
catalog-sync --check --skip-build   # "catalog unchanged" before committing
```

## Conventions

**Invariants.** A violation is always wrong:

- **I1 — Files keep opening.** Every game file an earlier BChess wrote (`.json` with the
  `GameState` shape, `.pgn`) still opens, and PGN written by BChess stays standard PGN. The one
  exception is a game whose moves are illegal chess that only an engine bug let BChess accept
  (ENGINE-1: castling after the rook was captured on its corner, or with castling rights a FEN
  claimed without king and rook in place; an en passant capture with no pawn to capture or onto an
  occupied square); BChess had not shipped when that was fixed, so such files can exist only on the
  developer's own devices.
- **I2 — A search result only lands on the position it was computed for.** Once the position
  changes (move, undo, new game, paste, navigation, mode change), no callback from an earlier
  search may change the game. The main thread never waits on a search.
- **I3 — The engine stays portable.** `Shared/Engine/` compiles as plain C++ with no Apple
  headers, so it can be built and tested standalone.
- **I4 — The UCI tool keeps working.** `BChessUCI` reads stdin on its main thread; engine
  callbacks must not require the main queue to be serviced.
- **I5 — Private and offline.** No network access, analytics or accounts.
  A new required-reason API use (UserDefaults, file timestamps, boot time, disk space, keyboards) is
  declared in `Shared/PrivacyInfo.xcprivacy`, which both apps bundle.

**How work is done.** Engine, bridge, model and app-logic changes go through `/develop` even
without the slash command. Docs-only changes (`planning/`, `AGENTS.md`, a skill) may land on
`main`. `main` requires pull requests (a GitHub rule): push a branch and open a PR, never push
`main`. Landing is Jean's call. No version bumps during feature work. On Claude Code, planning runs
in a `general-purpose` subagent with `model` omitted, implementation and fix rounds in a subagent
launched with `model: "sonnet"`, and reviews through `peer-review` (Codex, else Cursor; a fresh
read-only `model: "opus"` subagent when it exits 3). The parent never implements.

**Project.** Edit `BChess.xcodeproj/project.xcproj` in Xcode, by hand or with `xcrun xcodeproj`; there is no generator.
After a hand edit: `xcrun xcprojformatter --update BChess.xcodeproj && xcrun xcodeproj target list -P BChess.xcodeproj`.
JSON has no comments, so the reasons for the project's shape are here:

- **Synchronized folders.** A file added under `BChess/`, `iOS/`, `macOS/`, `Shared/Engine`, `Shared/Bridge`,
  `Shared/Model`, `Shared/Views` or a test folder joins its targets with no project edit: a source compiles, anything
  else ships as a resource (or is silently not copied in a target without a resources phase). So only tracked sources
  go there, and nothing git-ignored. `git add` a new file before the Mac tests: `XcodeProjectTests`
  (`everyFileInAFolderIsTracked`, `foldersHoldOnlySourcesAndNamedFiles`) fails on an untracked file or a non-source.
- **A file at the root of `Shared/`** is added to the project explicitly, with its targets and phase, and to the
  `explicitFiles` table of `XcodeProjectTests` (`sharedRootFilesAreInTheProject` and `membershipMatchesTheTable` fail
  until both follow). A wanted membership change edits the project and that table in the same commit.
- **Signing.** The team never enters the project (public repo): it comes from `Signing.xcconfig`, then the git-ignored
  `Signing.local.xcconfig`. Xcode's Signing pane writes the team into the project: never commit that (`noSigningTeamOrAbsolutePath`, which also refuses an absolute path).
- **Engine and bridge** (`Shared/Engine`, `Shared/Bridge`) compile into every target that needs the engine: both apps,
  `BChessUCI` and `BChessTests`.
- **`BChessTests`** compiles the app logic (`Shared/Model` and three files of `Shared/`), which uses only Foundation,
  Observation and the bridge. It depends on `BChessUCI` only so the tool is built beside the bundle for the UCI
  subprocess test, and sets `BCHESS_TEST_HOOKS=1` (its own target only): the search checkpoint of the engine tests.
- **The gallery tests** take the app's bridging header: the scenarios build views over bridge types.
- **`SWIFT_EMIT_LOC_STRINGS`** stays on: `catalog-sync` refuses a catalog target without it.
- **Scheme test arguments**: `-ApplePersistenceIgnoreState YES` (Mac: no restored windows) and `-uiTestingFreshLibrary`
  (iOS: empty library, no search). The schemes are committed files Xcode owns.

**Tests.** New logic: a failing Swift Testing test first. Views are exempt from unit tests; **every screen needs
a scenario** in `BChessGalleryTests/GalleryScenarios.swift`, and the app has no `#Preview` and no preview code.
A screen whose layout changes at regular width gets an inner-display scenario ("iPhone Duo · inner display"). A Mac
screen gets a scenario in `BChessMacGalleryTests/MacGalleryScenarios.swift`. A scenario never forces an appearance or a
language. A thread-safety fix gets a test that would fail (or hang) without it.

**Swift Testing rules.** `#require` for preconditions without which the rest of the test is meaningless; `#expect` for the checks themselves. `#expect(throws: SpecificError.self)` (or a specific value), never a bare `throws`; use the returned error when inspecting it. `.timeLimit` takes whole minutes only. A `confirmation()` must outlive the async work it confirms — await that work inside its closure. Exit tests (`#expect(processExitsWith:)`) cover `precondition` / `fatalError` paths. Verification helpers take `sourceLocation: SourceLocation = #_sourceLocation` so failures point at the caller. `withKnownIssue` for a known failure (it fails once the issue stops reproducing), never a disabled test. `@Suite(.serialized)` serializes **every** test in the suite (not only parameterized ones); a suite touching process-wide state needs it — never remove it as dead code.

**Code.** English UI strings, code, identifiers and comments. New Swift code states
isolation (`@MainActor` / `nonisolated` / `@Sendable`). Match the surrounding style. Commit when
asked.

**Third-party material.** A new asset, font, sound or copied code gets a line in `docs/licensing.md`, and in
`Shared/ThirdPartyNotices.txt` when it ships. No code copied from GPL engines.

### Languages

English (source), French, German and Italian (the Swiss four), plus Hebrew (`he`) and Arabic (`ar`; store `ar-SA`), both
right to left. The App Store page has the same six (`AppStore/`, store codes en-US, fr-FR, de-DE, it, ar-SA, he). Every
user-facing string goes in `Shared/Localizable.xcstrings` (one catalog for both apps) with all its translations;
`LocalizationCatalogTests` fails on a key that misses one, on a stale key, and on a number or a direction isolate in a
key. View literals (`Text("…")`, `Button`, `Label`) are extracted by themselves; a word built in the model is a
`LocalizedStringResource` (a leaf) or a `String(localized:)` sentence with `%@` arguments, never a concatenation
(`Shared/Model/GameText.swift`). Chess notation (SAN, PGN, FEN, move labels, coordinates, the score, the depth) is never
translated and is shown with `Text(verbatim:)` or as a `%@` argument formatted in code (Western digits).
`BChessMacGalleryTests/LocalizationTests.swift` resolves the leaves per language in the hosted app. After adding or
changing strings, run `catalog-sync` (Build and test). After a new language, add it to
`localizations.supported` in `project.xcproj` (`knownRegionsMatchTheCatalog` fails until then).

**Right to left.** The board never mirrors (the a-file on the left, rank 1 at the bottom for White, the evaluation bar on its
left): every board component pins itself with `neverMirrored()`, and `ContentView` pins the whole board. The move strip and
the move-list rows are pinned left to right; the chrome (toolbars, sheets, lists, Settings) mirrors. Notation inside a
sentence or alone (the last move, the best line, the score, the depth, the variation count) goes through `GameText.notation`
(a left-to-right isolate), a variation line and each comment in it through `MoveRowView.variationText`; digits of the notation
and of what sits beside it (coordinates, move numbers, the score, the Elo, the thinking time) are Western in every language,
the node count, the speed and the dates follow the locale. The check is `scripts/snapshot-gallery.sh --only "<the review
set>" --lang he,ar` (and `--device ipad`, `--device duo`, `scripts/snapshot-mac.sh --lang he,ar`), the board region compared
with the English capture (`magick compare -metric RMSE`, 0), and `LocaleIndependenceTests`/`MacMenuTests` run with
`TEST_RUNNER_BCHESS_EXPECT_LANGUAGE`/`_REGION` set (the `/preview-gallery` skill has the commands).

## Release

`/testflight` sends a build to testers; `/release` publishes to the App Store.

## Don't touch

- `Dependencies/gtest` is vendored; do not edit.
