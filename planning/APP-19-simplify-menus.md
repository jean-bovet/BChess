# APP-19 — Simpler menus on iOS and iPadOS

Revision 1 (2026-12-05). UI only (iOS/iPadOS shell and two shared views); the Mac menu bar, the engine, the bridge and the
game model are untouched. Approved by Jean as three points: the move strip's Moves button moves into the ⋯ menu as
"All Moves", New Game leaves the Games sheet, and the ⋯ menu is grouped with a Share submenu.

## 1. Problem, with evidence

- **The strip shares its width with a button.** `Shared/Views/MoveStrip.swift:28-37`: every `ViewThatFits` candidate is
  `moves(count:)` plus `movesButton(iconOnly: count <= iconOnlyCandidates, showsVariations: !isLast)` (:87-107, label
  "Moves", `⑂N` through `GameText.notation`, accessibility label "All moves", probe `moves-button`). The width budget
  (`iconOnlyCandidates`, the badge left out of the last candidate) exists only for the button. It opens
  `showAllMoves` (`Shared/Views/ContentView.swift:33`, `:235`, sheet at `:443-454`), private to `ContentView`.
- **New Game twice.** The Games sheet ends with a hint and a big New Game button (`iOS/GameRootView.swift:429-448`,
  `games-new-game`), which needs `onNewGame` (`:313`) and the `newGameAfterGames` hand-off between two sheets
  (`:123`, `:213-224`). The ⋯ menu already has New Game (`:258`).
- **A flat menu.** `moreMenuItems` (`iOS/GameRootView.swift:257-276`): New Game, Players, Flip Board, Two Boards,
  Export ▸, Settings, a divider, then Copy Position, Copy Game, Paste. The friend game's bar uses the same items after
  "Games" (`:130-134`, `ContentView.moreButton` `:310-319`).

## 2. Design

**The layout tells the shell whether the strip is on screen.** `ContentView` gains `showsMoveStrip: Binding<Bool>`
(default `.constant(false)`, so the Mac's `DocumentWindow` and the `EmptyView` init are unchanged), written from
`.onChange(of: <strip shown>, initial: true)` where *strip shown* = not `FaceToFace.isOn(session.gameState)` and
`placement?.isWide == false` — exactly the branch of `content` (`:380-398`) that picks `tallLayout`, the only layout with a
`MoveStrip`. Computed in one private property that `content` uses too, so the two can't disagree.

**The Moves sheet moves to the shell.** `ContentView` drops `showAllMoves` and its `.sheet`; `GameView`
(`iOS/GameRootView.swift`) holds `@State showAllMoves` and `@State showsMoveStrip` and presents the same sheet
(`MoveListView(session:)`, title "Moves", Done), moved unchanged. The Mac never showed it (always wide).

**MoveStrip without the button.** `showAll`, `movesButton`, `iconOnlyCandidates` and the `HStack` around each candidate go;
each candidate is `moves(count:current:fits: !isLast)` with `.probeFrame("move-strip")`. The fit logic (8…1 candidates,
the last shrinking) stays. Its height is unchanged: the pills are `textHeight + 12` = 32 pt, the button's height.

**The ⋯ menu** (`moreMenuItems`, one builder for the toolbar and the friend bar), in `Section`s:

1. New Game, Players (the friend bar's "Games" stays first, in this section)
2. All Moves (only when `showsMoveStrip`), Flip Board, Two Boards (only when `FaceToFace.canSwitch`, as today)
3. `Menu("Share", systemImage: "square.and.arrow.up")`: Copy Position, Copy Game; a `Section("Export")` with the two
   ShareLinks; Paste Game or Position
4. Settings

All Moves: `Button { showAllMoves = true } label: { Label { Text("All Moves"); if count > 0 { Text(verbatim:
GameText.notation("\u{2442}\(count)")) } } icon: { Image(systemName: "list.bullet") } }` — the count is the menu item's
subtitle, notation never translated, no concatenation.

**Reuse of the ShareLinks.** The two `ShareLink`s of `ExportMenu` (`:35-61`) move into `ExportLinks` (shell, file);
`ExportMenu` (the games-list row's context menu, `:389`) becomes `Menu { ExportLinks } label: { Label("Export", …) }`, and
the Share submenu uses `ExportLinks` directly. Second caller named; labels and subtitles unchanged.

**Games sheet.** The `.safeAreaInset(edge: .bottom)` block (hint and button) goes, with `onNewGame`, `newGameAfterGames`
and the sheet's `onDismiss`. The toolbar (Import / Export all) is unchanged.

## Steps

1. **All Moves in the menu, full-width strip** — `MoveStrip` without its button; `ContentView` publishes `showsMoveStrip`
   and loses the sheet; `GameView` holds the sheet and an All Moves item; the strip test and the gallery scenarios follow;
   the hosted test below.
2. **Grouped menu, Share submenu, Games sheet** — the sections, `ExportLinks`, the Games sheet's bottom block and its
   plumbing removed; String Catalog synced and translated; the UI test below.

## 3. Alternatives rejected

- **Hide All Moves on the iPad by size class or idiom:** the layout is chosen by aspect ratio and the fold
  (`FoldLayout.usableArea`), not size class; an upright iPad shows the strip. Only the layout itself knows.
- **A preference key instead of a binding:** same effect, one more type; a binding is what `GameView` reads.
- **Keep the sheet in `ContentView` and pass it a trigger:** the button that opens it now lives in the shell.
- **New "Export PGN…" / "Export BChess…" strings:** `ExportMenu`'s labels are reused under an "Export" section header
  (existing key), so no new translated strings and one source for the two links.

## 4. Test plan

- **Hosted (BChessGalleryTests/GalleryScenarioTests.swift, new):** "the layout reports the move strip" — `ContentView`
  hosted through the existing `layout(_:size:)` with a binding into a box: true at a phone size, false at a wide size,
  false for a friend game with `faceToFace` at a phone size. Red before step 1 (the parameter doesn't exist; then a
  stub that never writes fails the first case).
- **Removed:** `moveStripLastCandidateHasNoVariationBadge` (`GalleryScenarioTests.swift:385-397`) tests the button's badge
  budget, which no longer exists; `Fixture.blackPromotionPlain` and its assertion (`:132`) go with it if nothing else uses them.
- **Gallery:** the five "Move strip · …" scenarios lose `showAll: {}` (`GalleryScenarios.swift:606-627`); "Largest text"
  stays as the proof the current move is whole at the narrowest width (comment updated). The two "Games list" scenarios
  (`:649`, `:652`) lose `onNewGame: {}` and show the list without the bottom block. No menu scenario: an open `Menu`
  is not rendered by the gallery; the UI test covers it.
- **UI test (BChessUITests, new) `testMoreMenuGroupsAllMovesAndShare`:** on a new game, More shows New Game, Players,
  All Moves, Flip Board, Share, Settings; All Moves opens the sheet titled "Moves" and Done closes it; More → Share shows
  Copy Position, Copy Game, PGN, BChess, Paste Game or Position; Games shows no `games-new-game`. Existing tests that
  tap More → New Game / Settings / Two Boards keep working.
- **Right to left:** `scripts/snapshot-gallery.sh --only "Move strip · Start,Move strip · With variations,Games list · Four games" --lang he,ar`
  (and `--device ipad`); the strip stays pinned left to right (unchanged code path).
- **Landing gate:** `/develop`'s test, warnings and gallery gates; the UI test runs in the iOS test line on `iphone`.

## 5. Invariants

- I1 files: not applicable (no file format change). I2 search results: not applicable (no search path touched).
- I3 engine portable, I4 UCI, I5 private/offline: not applicable.
- Localization rules: held — "All Moves" and "Share" in the catalog with fr, de, it, he, ar; the count via
  `GameText.notation` / `Text(verbatim:)`; stale "All moves" and the swipe hint removed (`catalog-sync --delete-stale`,
  `LocalizationCatalogTests`).

## 6. Risks and rollout

- The swipe and touch-and-hold hint disappears from the Games sheet (approved with the button); the gestures stay.
- `onChange(initial: true)` writes the binding during the first layout pass; one extra render of the shell, no loop
  (the value depends on geometry only).
- A user on a wide iPad has no All Moves item: the sidebar shows the list (intended).

## 7. Decisions taken

- D1: All Moves hidden in the wide and two-board layouts via a `showsMoveStrip` binding from `ContentView` — the layout is
  the only one that knows (aspect ratio and fold).
- D2: the sheet moves to `GameView` unchanged; `ContentView` keeps no sheet.
- D3: the variation count is the menu item's subtitle (`⑂N`, verbatim, notation isolate), not "All Moves · ⑂N" in one
  string — no concatenation, no new format key.
- D4: the Share submenu reuses `ExportMenu`'s links through `ExportLinks` under an "Export" section header, keeping
  their labels ("PGN · For other chess apps", "BChess · Keeps the players and the board side").
- D5: the friend bar's "Games" item sits in the first section, before New Game.
- D6: translations — All Moves: fr "Tous les coups", de "Alle Züge", it "Tutte le mosse", he "כל המהלכים",
  ar "كل النقلات"; Share: fr "Partager", de "Teilen", it "Condividi", he "שיתוף", ar "مشاركة".

## 8. Decision left open for Jean

None.
