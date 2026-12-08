# OPS-2 — Coverage gate: measure the engine code in header files

Issue #85. Status: proposed, revision 1 (2026-12-08). Not implemented.

## 1. Problem, with evidence

`/testflight`'s coverage gate (`scripts/coverage.sh`, `scripts/coverage-thresholds.json`, `coverage-gate check`)
reads the Mac test run's result bundle through `xccov`. `xccov` has no record for a header file, so the engine code
that lives in `.hpp` files is not measured: the whole search (`Shared/Engine/Algorithm/`), `MoveList.hpp`,
`Types/*.hpp`, and the inline parts of `ChessEngine.hpp` and `ChessGame.hpp`. The skill says so itself
(`.claude/skills/testflight/SKILL.md:226`).

Measured on main's last full run (2026-12-05, the result bundle of `/testflight` and its build folder):

- `xccov view --archive --file-list tests.xcresult`: 128 files, no `.hpp` and no `.h`.
- `xcresulttool export coverage`: the bundle holds xccov's archive and report only, not the profile.
- `xcrun llvm-cov export -summary-only -instr-profile <dd-mac>/Build/ProfileData/<id>/Coverage.profdata
  <dd-mac>/Build/Products/Debug/BChessTests.xctest/Contents/MacOS/BChessTests`: 127 files, the headers included.
  About 1,300 executable lines sit in the engine's `.hpp` files, against 2,268 in its `.cpp` files today.

`llvm-cov` numbers per folder, `.hpp` only (the same with the app and `BChessUCI` binaries added with `-object`):

| Folder | Covered / lines | Percent |
|---|---|---|
| `Shared/Engine` (own files) | 90 / 90 | 100.00 |
| `Shared/Engine/Algorithm` | 707 / 715 | 98.88 |
| `Shared/Engine/Engine` | 269 / 307 | 87.62 |
| `Shared/Engine/Helpers` | 35 / 35 | 100.00 |
| `Shared/Engine/Types` | 139 / 153 | 90.85 |

Two facts shape the design:

- **`llvm-cov` and `xccov` do not count the same lines.** Three measured files differ: `ChessBoard.cpp` is 283/302
  for `xccov` and 283/328 for `llvm-cov`, `GameHistory.cpp` 17/17 and 20/20, `FEngine.mm` 341/359 and 350/366. Read
  from `llvm-cov`, the `Engine` group would be 92.94% against its 95% minimum.
- **Five engine headers have no record in either tool**, because they hold declarations only (checked by reading
  them): `Shared/Engine/GameHistory.hpp`, `Engine/ChessOpenings.hpp`, `Engine/ChessState.hpp`,
  `Helpers/ChessBoardHash.hpp`, `Helpers/FFEN.hpp`. `Color.hpp` and `Types.hpp` have a record with zero lines.

## 2. Design

The smallest change: keep `xccov` for the six existing groups, and add a second export, from `llvm-cov`, limited to
the `.hpp` files. `coverage-gate check` already takes several `--export` and both formats
(`~/GitHub/maestro/bin/coverage-gate`, `records_of`); no change to `coverage-gate`.

### 2.1 `scripts/coverage.sh`

Usage becomes `scripts/coverage.sh [--measure] --build DIR [RUN.xcresult]`, where `DIR` is the Mac test run's build
folder (`$dd/dd-mac` in `/testflight` §5): the profile is there and nowhere in the result bundle.

1. Parse `--build DIR`. Without it: `error: --build <the Mac test run's build folder> is needed for the header
   coverage`, exit 2.
2. Find the profile: `DIR/Build/ProfileData/*/Coverage.profdata`. None, or more than one: exit 2 naming what was
   found. The binary is `DIR/Build/Products/Debug/BChessTests.xctest/Contents/MacOS/BChessTests`; missing: exit 2.
3. The existing staleness loop (a source newer than the result bundle) also runs against the test binary: a source
   changed after the binary was built makes the profile's line mapping wrong. Same message, exit 2.
4. List the headers: `find` over the same `SOURCES` folders, `-name '*.hpp'`, sorted.
5. Export, into a temporary file removed by a `trap`:
   `xcrun llvm-cov export -summary-only -instr-profile <profile> <binary> <the headers…>`. Passing the files as
   arguments limits the export to them (tried: 19 records for the 24 headers). `llvm-cov`'s stderr stays visible;
   a non-zero exit is exit 2.
6. `coverage-gate check` gets `--export "$BUNDLE" --export <headers json>`; `--measure` gets the same two exports and
   one more `--extension .hpp`.

Why limit the export to headers: `coverage-gate` keeps, for a file present in two exports, the record with more
covered lines. An unfiltered `llvm-cov` export would silently replace `xccov`'s record for `GameHistory.cpp` and
`FEngine.mm` and change the existing groups' numbers. With the filter the two exports share no file.

Only the test bundle's binary is read: the GoogleTest cases and the Swift tests run in `BChessTests`, and adding the
app and `BChessUCI` binaries gave the same header numbers.

### 2.2 `scripts/coverage-thresholds.json`

`"extensions"` gains `".hpp"`, so every `.hpp` under the measured folders must be in a group or excluded (a new header
cannot slip past). Five new groups, one per folder, beside the `.cpp` group of the same folder. The minimums are the
numbers of the implementer's own run, rounded down; from the 2026-12-05 run they would be:

| Group | Paths | Minimum |
|---|---|---|
| `EngineHeaders` | `Shared/Engine/*.hpp` | 100 |
| `EngineAlgorithmHeaders` | `Shared/Engine/Algorithm/**/*.hpp` | 98 |
| `EngineEngineHeaders` | `Shared/Engine/Engine/**/*.hpp` | 87 |
| `EngineHelpersHeaders` | `Shared/Engine/Helpers/**/*.hpp` | 100 |
| `EngineTypesHeaders` | `Shared/Engine/Types/**/*.hpp` | 90 |

Five exclusions, each with the reason "Declarations only, no executable lines, so the coverage report has no
record" (the wording of the existing `GameResult.swift` exclusion): the five headers of §1. The implementer
confirms each by reading it. A header that has code but no record (a template nothing instantiates) is not
excluded: it stops the plan and is reported.

The six existing groups and their minimums do not change.

### 2.3 `/testflight` skill, §5

- The command becomes `scripts/coverage.sh --build "$dd/dd-mac"` (the `dd` of the test lines above it, same shell).
- "(no arguments; …)" becomes "(the Mac build folder as `--build`; …)".
- The paragraph that says headers are not measured is replaced: the script reads the `.xcresult` for `.cpp`, `.mm`
  and `.swift`, and the run's profile with `xcrun llvm-cov export` for `.hpp` (Xcode's report has no record for
  headers); the five new groups with their minimums and the date; the third-party C files
  (`Shared/Engine/Helpers/magicmoves.c` and `.h`) and the Objective-C headers are not measured.
- The comment at the `rm -rf .build/coverage` line stays true.

## 3. Alternatives rejected

- **Everything from `llvm-cov`, no `xccov`.** One tool, but the `Engine` group reads 92.94% under its 95% minimum
  (§1), so a minimum would go down. Lowering a minimum is Jean's decision and is not needed.
- **Headers into the existing groups** (`Engine` = `*.cpp` + `*.hpp`). A group would mix two ways of counting lines,
  and the 100% headers would hide a drop in the `.cpp` files. Separate groups keep each number readable.
- **One `EngineHeaders` group for all headers.** 1240/1300 = 95.38%: the search (98.88%) could lose 40 lines
  before the gate noticed. A group per folder follows the existing `.cpp` groups.
- **Copy the profile and the binary into `.build/coverage/`** in §5, so the script keeps taking no argument. Two
  more lines in the skill and a 20 MB copy for what one argument does.
- **A change to `coverage-gate`** (a `--profdata` option that runs `llvm-cov`). It is shared by every repo; BChess
  is the only one with C++ headers. The script can do it in five lines.
- **`.h` in the extensions.** The only `.h` with code is `magicmoves.h` (third-party, 10/50 lines: inline variants
  the engine does not use), next to `magicmoves.c`, which the gate does not measure either. The Objective-C headers
  have no code.

## 4. Test plan

No Swift or C++ changes, so no unit test. The script is checked by hand, once, because each check needs a full Mac
test run with coverage on (several minutes, `/testflight`'s own gate) and its build folder; `coverage-gate` has its
own tests in maestro. After the two Mac lines of `/testflight` §5 (build-for-testing and test-without-building with
`-enableCodeCoverage YES`, a fresh `dd`), in the same shell:

1. `scripts/coverage.sh --build "$dd/dd-mac"` prints eleven group lines, the five header groups among them, exit 0.
   The six existing lines are the same as `coverage-gate check --export .build/coverage/tests.xcresult` gave before
   the change on the same bundle (covered/lines identical).
2. `scripts/coverage.sh --measure --build "$dd/dd-mac"` lists the folders with the `.hpp` lines counted
   (`Shared/Engine/Algorithm` and `Shared/Engine/Types` appear) and no `no coverage record:` line other than the six
   excluded files.
3. Red proof: set `EngineAlgorithmHeaders` one above the measured whole percent, run again: a `FAIL
   EngineAlgorithmHeaders` line, exit 1. Put the number back; do not commit the raised one.
4. `scripts/coverage.sh` without `--build`: the error of §2.1, exit 2. With `--build` on an empty folder: exit 2.
5. `touch Shared/Engine/MoveList.hpp`, run again: "changed after the test run", exit 2. `git checkout` is not
   needed (touch changes no content); run the tests again or accept the stale bundle is now unusable.
6. Remove one exclusion (for example `FFEN.hpp`): `error: no coverage record for …`, exit 2. Put it back.

Landing command (no test target is touched; this is the whole gate for this change):

```sh
dd=$(mktemp -d) && caffeinate -is buildlock --folder "$dd/dd-mac" -- xcodebuild build-for-testing -scheme "BChess (macOS)" -destination 'platform=macOS' -derivedDataPath "$dd/dd-mac" -enableCodeCoverage YES && rm -rf .build/coverage && mkdir -p .build/coverage && caffeinate -is buildlock --folder ~/Library/Containers/ch.arizona-software.BChess --no-slot -- buildlock --folder "$dd/dd-mac" --no-slot -- xcodebuild test-without-building -scheme "BChess (macOS)" -destination 'platform=macOS' -derivedDataPath "$dd/dd-mac" -enableCodeCoverage YES -resultBundlePath "$PWD/.build/coverage/tests.xcresult" && scripts/coverage.sh --build "$dd/dd-mac"
```

The Mac test run must be green with every GoogleTest case executed, as in `AGENTS.md`.

## 5. Invariants

- I1 (files keep opening), I2 (search results), I4 (UCI tool), I5 (private and offline): not applicable, no app or
  engine code changes.
- I3 (engine stays portable): holds, no file under `Shared/Engine/` is edited.

## 6. Risks and rollout

- **File-format compatibility, real device:** not touched.
- **A minimum of 100%** (two groups): any new uncovered line in those headers turns the gate red at the next
  `/testflight`. That is the rule (measured, rounded down); the fix is a test.
- **`llvm-cov` counts change with an Xcode update.** The header minimums are whole percents below the measured
  numbers except the two at 100%; a red gate after an Xcode update with no code change is reported to Jean, not
  fixed by lowering.
- **Numbers move before landing.** The minimums in §2.2 come from the 2026-12-05 run; the implementer measures again
  and writes what that run gives. A number lower than the table by a whole percent or more is reported.
- **The gallery page's coverage** (`preview-gallery.py --coverage XCRESULT`, APP-12) reads `xccov` and is unchanged.
- Rollout: one pull request (main requires one). The next `/testflight` uses the new command.

## 7. Decisions taken

- New groups per folder instead of widening the existing ones: two counting methods never share a group.
- `.hpp` only; the third-party `magicmoves.c`/`.h` stay outside the gate, as today.
- Five exclusions for declaration-only headers: same case and same reason as the existing `GameResult.swift` one.
- `--build DIR` as a required argument rather than copying the profile into `.build/coverage/`.
- The test bundle's binary only: the other binaries add nothing to the header numbers.
- Plan id `OPS-2` (the gate is release tooling).
- By-hand checks only: a script test would need a recorded profile and binary in the repo.

## 8. Decision left open for Jean

None.

## 9. Review rounds

(none yet)

## Steps

1. **Header coverage in the gate** — `scripts/coverage.sh` (`--build`, the `llvm-cov` export limited to `.hpp`, both exports to `coverage-gate`), `scripts/coverage-thresholds.json` (`.hpp`, five groups at the measured numbers, five exclusions), `/testflight` §5 (command and coverage paragraph), the plan's index row; checks 1–6 of §4.
