# APP-20 — New Game: say which scale the strength figures use (issue #87)

Revision 2 (2026-12-09; r2: Codex plan round 1 — the landing command no longer assigns zsh's read-only `status` and
releases the simulator from an EXIT trap; an iPad gallery pass added, and what it cannot show said). One model string, one line of view, six languages, two docs. The engine, the bridge, the saved
files and the levels themselves are untouched.

## 1. Problem, with evidence

- The New Game sheet (and its "Players" edit mode) shows a figure beside each computer level:
  `Shared/Model/NewGame.swift:46-57` (`Opponent.elo`: "about 550" … "about 2350"), shown by
  `Shared/Views/NewGameSheet.swift:80-84` as a caption next to the level's name.
- The figures are measurements against Stockfish's `UCI_Elo` at one time control (`docs/elo.md`, § the levels table
  and § Caveats: "It is not a FIDE or a CCRL rating"). Nothing on the screen says so: the code comment at
  `NewGame.swift:46` names the scale, the screen does not. A reader can take "about 2350" for a human (FIDE or club)
  rating. Found by the legal review (issue #87, a checklist review, not legal advice).
- Checked on main (`dc64a21`): not fixed. No string in `Shared/Localizable.xcstrings` names a scale.

## 2. Design

**One note under the opponent ladder**, the same on iPhone, iPad, Duo and Mac, in the New Game and the Players modes
(both show the figures):

> Strength figures are estimates on Stockfish's UCI_Elo scale, not FIDE ratings.

1. **Model.** `NewGame.swift`, next to `elo`: `static let strengthNote: LocalizedStringResource = "Strength figures
   are estimates on Stockfish's UCI_Elo scale, not FIDE ratings."` on `NewGame.Opponent` (a leaf, like `name`, `blurb`
   and `elo`; `AGENTS.md` § Languages: "a word built in the model is a `LocalizedStringResource`"). In the model rather
   than a view literal so that `LocalizationTests` resolves it per language, as it does for the other words of the row.
2. **View.** `NewGameSheet.opponentList(tileSize:spacing:)` (`NewGameSheet.swift:107-113`), the one place both layouts
   build the ladder: after the `ForEach`, inside the same `VStack`,
   `Text(NewGame.Opponent.strengthNote)` with the caption style of the rows' blurb (`.font(.caption)`,
   `Walnut.textSecondary`), `.multilineTextAlignment(.leading)`, `.fixedSize(horizontal: false, vertical: true)`,
   `.frame(maxWidth: .infinity, alignment: .leading)`, `.padding(.horizontal, 4)` (the inset of the "Opponent" header)
   and `.accessibilityIdentifier("new-game-strength-note")`. It wraps: about two lines at the iPhone's width and in the
   Mac's 330-point column. The iPhone sheet scrolls already; the Mac sheet sizes itself to its content
   (`.fixedSize(horizontal: false, vertical: true)`, `:258`). No layout code changes beyond that line.
3. **Catalog.** The new key in `Shared/Localizable.xcstrings` through `catalog-sync` and `catalog-translate`
   (`gates.md` § String Catalogs; never a hand edit), with these translations. "Stockfish", "UCI_Elo" and "FIDE" stay
   in Latin letters in every language; no digit, no parenthesis and no direction isolate in any of them (a parenthesis
   next to a Latin run mis-orders in a right-to-left sentence):

   | Language | Text |
   |---|---|
   | fr | Les chiffres de force sont des estimations sur l’échelle UCI_Elo de Stockfish, pas des classements FIDE. |
   | de | Die Stärkeangaben sind Schätzwerte auf der UCI_Elo-Skala von Stockfish, keine FIDE-Wertungszahlen. |
   | it | Le cifre di forza sono stime sulla scala UCI_Elo di Stockfish, non punteggi FIDE. |
   | he | נתוני העוצמה הם הערכות בסולם UCI_Elo של Stockfish, ולא דירוגי FIDE. |
   | ar | أرقام القوة تقديرات على مقياس UCI_Elo الخاص بمحرك Stockfish، وليست تصنيفات FIDE. |

   German in Swiss spelling (no ß: `germanHasNoEsszett`). The "about N" keys are unchanged, digits Western as before.
4. **Docs.**
   - `docs/elo.md`, the paragraph above the levels table ("The New Game sheet offers five computer levels…"): one
     sentence saying the sheet shows each level's Label with a note under the list that names the scale and says the
     figures are not FIDE ratings.
   - `docs/licensing.md`, the `scripts/elo-match.sh` row: "its name is not in the UI, strings or listing" is no longer
     true. New wording: Stockfish stays a measuring tool, nothing of it is redistributed; its name appears once in the
     app, in the New Game sheet's note that names the scale the figures were measured on (a factual reference: no
     logo, no code, no endorsement claim), and not in the App Store listing. `Shared/ThirdPartyNotices.txt` is
     unchanged: nothing third-party ships.
   - The comment at `NewGame.swift:46` gains "the sheet says so in `strengthNote`".

Reuses: the `elo`/`blurb` leaf pattern (`NewGame.swift`), the blurb's caption style (`NewGameSheet.swift:87-90`),
`LocalizationTests.opponentRows` and `LocalizationExpectations.texts`, the seven existing New Game scenarios (iPhone:
`newGameClub`, `newGameFriend`, `newGameMaximum`, `newGamePlayers`, `GalleryScenarios.swift:659-675`; Mac: the three
`documentWindowNewGameSheet*`, `MacGalleryScenarios.swift:158-177`). No new scenario: the note is on every one of them.

## 3. Alternatives rejected

- **The scale in every row** ("about 2350 on Stockfish's UCI_Elo scale"): five repetitions of a long caption beside
  the name; it wraps or truncates in the Mac's 330-point column and in German, and a `%@`-free key per level would
  mean five more translated sentences. One note says it once.
- **A note that does not name Stockfish** ("measured against another chess engine"): avoids the name but does not
  name the scale, which is what the issue asks; the reader cannot look the scale up.
- **Dropping the figures**: they are useful for choosing a level and were measured for that (APP-3 step 7).
- **An info button with a popover**: a second interaction and a new view for one sentence.
- **A view literal** (`Text("…")`) instead of a model leaf: works and is extracted by itself, but then no test
  resolves the sentence per language; the row's other words are model leaves for that reason.

## 4. Test plan

Failing first (Swift Testing), all in the hosted Mac bundle, where the catalog is loaded:

1. `LocalizationTests.opponentRows` (`BChessMacGalleryTests/LocalizationTests.swift:73`), extended:
   `try check(NewGame.Opponent.strengthNote, is: "<the English key>", language)` for fr, de, it, he, ar, with the five
   translations added to `LocalizationExpectations.texts`. Red: does not compile before step 1's property; with the
   property and no translation it fails on each language (the resource resolves to English). Proves the production
   leaf resolves to the reviewed translation in each language.
2. `LocalizationTests.strengthNoteNamesTheScaleInEveryLanguage` (new, arguments `["en"] + languages`): the resolved
   note contains "Stockfish", "UCI_Elo" and "FIDE" verbatim, holds no ASCII or Eastern digit, no parenthesis, and no
   bidi control (U+2066…U+2069, U+200E, U+200F, U+202A…U+202E). Proves the scale is named in all six languages and
   that a later retranslation cannot drop or transliterate the names.
3. Already there, must stay green: `LocalizationCatalogTests` (`everyKeyIsTranslatedInEveryLanguage`, `noKeyIsStale`,
   `germanHasNoEsszett`, `integersAreInterpolatedOnlyWhereAllowed`, `noDirectionIsolateInTheCatalog`) and
   `LocaleIndependenceTests.thinkingTimeIsTheCatalogUnitWithWesternDigits` (the "about 1350" digits).

Path from the line that writes to the screen: `NewGame.Opponent.strengthNote` (`NewGame.swift`) → `Text` in
`NewGameSheet.opponentList` → the seven New Game scenarios, which mount the production `NewGameSheet` (no parallel
path). The view is exempt from unit tests (`AGENTS.md` § Tests); the gallery shows it:

- English, light and dark: `scripts/snapshot-gallery.sh --only "new-game-club,new-game-a-friend,new-game-maximum,new-game-players"`
  and `scripts/snapshot-mac.sh` (the three sheet cards). Read: the note under the ladder, wrapped, not truncated,
  nothing pushed off the Mac sheet.
- Languages: the same `--only` list with `--lang fr,de,it,he,ar`, and `scripts/snapshot-mac.sh --lang fr,de,it,he,ar`.
  Read in he and ar: the note right-aligned, the Latin names in reading order, the full stop at the left end.
- iPad: `scripts/snapshot-gallery.sh --device ipad --only "new-game-club,new-game-a-friend,new-game-maximum,new-game-players"`,
  in English and with `--lang fr,de,it,he,ar`: the note's wrapping at the iPad's width. The pass mounts the sheet's
  content on the whole 1032 x 1376 screen, not in the system's short form sheet, so it cannot show the name fields
  under the pinned Start bar (APP-17); that state exists only in the running app and is held by the UI test on the
  iPad below (its `scrollClear` fails when a field cannot be brought clear of the bar).
- No Duo pass: the New Game sheet has no inner-display scenario and its layout does not change at regular width.

UI tests: none added or changed. The ladder is about two lines taller, which moves the name fields down in the iPad's
short form sheet (APP-17); `testNewGameRemembersTheChoice` types in those fields through `scrollClear`, so the landing
gate runs it on the iPhone and the iPad.

Step gate (each step): the first three lines of the test gate (`gates.md` § This repo's gates), the Mac line with
`-only-testing:BChessMacGalleryTests/LocalizationTests -only-testing:BChessTests/LocalizationCatalogTests`, and the
warnings gate.

Landing command (fresh `<dd>`; the quick tier, then the UI test on two devices, then the gallery):

```
caffeinate -is buildlock --folder <dd>/dd-mac -- xcodebuild build-for-testing -scheme "BChess (macOS)" -destination 'platform=macOS' -derivedDataPath <dd>/dd-mac && caffeinate -is buildlock --folder ~/Library/Containers/ch.arizona-software.BChess --no-slot -- buildlock --folder <dd>/dd-mac --no-slot -- xcodebuild test-without-building -scheme "BChess (macOS)" -destination 'platform=macOS' -derivedDataPath <dd>/dd-mac && caffeinate -is buildlock --folder <dd>/dd-uci -- xcodebuild -scheme BChessUCI -destination 'platform=macOS' -derivedDataPath <dd>/dd-uci build && caffeinate -is buildlock --folder <dd>/dd-ios -- xcodebuild build-for-testing -scheme "BChess (iOS)" -destination 'generic/platform=iOS Simulator' -derivedDataPath <dd>/dd-ios && for spec in iphone ipad; do ( udid=$(simpool acquire --spec $spec --pid $$) || exit 1; trap 'simpool release "$udid" --app ch.arizona-software.BChess' EXIT; caffeinate -is buildlock --folder <dd>/dd-ios --no-slot -- xcodebuild test-without-building -scheme "BChess (iOS)" -destination "id=$udid" -parallel-testing-enabled NO -collect-test-diagnostics never -only-testing:BChessUITests/BChessUITests/testNewGameRemembersTheChoice -derivedDataPath <dd>/dd-ios ) || exit 1; done
```

(each device runs in its own subshell, whose EXIT trap gives the simulator back also on a failure; no variable named
`status`, which zsh keeps read-only; the Mac line runs the whole Mac scheme, which holds `LocalizationTests`, `LocaleIndependenceTests` and
`LocalizationCatalogTests`), then the four warnings lines of `gates.md`, `catalog-sync --check --skip-build`
("catalog unchanged"), and the gallery runs above, shown to Jean.

## 5. Invariants

- **I1 files keep opening** — not applicable: nothing saved changes (the note is not part of `NewGame`'s remembered
  choice or of `GameState`).
- **I2 search results** — not applicable.
- **I3 engine portable** — holds: `Shared/Engine/` untouched.
- **I4 UCI tool** — holds: `NewGame.swift` is compiled into `BChessTests`, not `BChessUCI`; a static Foundation value.
- **I5 private and offline** — holds: a string; no new API.
- Languages / right to left: the note is chrome, so it mirrors; it holds no notation and no digit. Test 2 and the
  he/ar captures hold it.

## 6. Risks and rollout

- **File-format compatibility**: none (no stored field).
- **Needs a real device**: nothing. The look is checked in the gallery on the simulator and the off-screen Mac window.
- **Translations**: the he/ar sentences are written by the planner; a native reader for Hebrew and Arabic is already
  owed for the whole catalog (APP-11) and covers this sentence too. Jean reads fr/de/it in the gallery.
- **Naming Stockfish in the app**: a factual reference to the scale the figures were measured on; `docs/licensing.md`
  records it (design 4). The App Store listing still does not name it and shows no figure.
- **Mac sheet height**: grows by the note's two or three lines; the sheet sizes itself and the gallery cards show it.

## 7. Decisions taken

- **One note under the ladder, not a suffix on every figure** — said once, no truncation, one key to translate.
- **The note names Stockfish and UCI_Elo** — the issue asks to name the scale; this supersedes the licensing audit's
  "its name is not in the UI" (LEGAL-1), which recorded a fact, not a rule. Jean can override with the unnamed wording
  ("…measured against another chess engine's scale, not FIDE ratings"): same code, another sentence.
- **Also in the Players (edit) mode** — it shows the same figures.
- **A model leaf, not a view literal** — so the per-language tests reach it.
- **Shown always, also when "A friend" is selected** — the figures of the other rows are still on screen.
- **Area APP, number 20**; one step, one commit (the change is too small to split and the catalog must land with
  the string for `LocalizationCatalogTests`).

## Review rounds

- Round 1 (Codex): no blocker; two should-fix, both accepted (r2): the landing command's `status` variable and
  simulator release; an iPad gallery pass.
- Round 2 (Codex): nothing found, `substantive: no`.

## 8. Decision left open for Jean

None.

## Steps

1. **The note, its translations and the docs** — the two tests red first; `strengthNote` in `NewGame.swift`; the
   `Text` in `NewGameSheet.opponentList`; `catalog-sync --delete-stale`, `catalog-translate` with the table of
   design 3, `catalog-sync --skip-build`, `catalog-sync --check --skip-build`; `LocalizationExpectations`;
   `docs/elo.md`, `docs/licensing.md`. Commit `APP-20 step 1: the New Game sheet names the scale of its strength
   figures`, body `Closes #87`.
