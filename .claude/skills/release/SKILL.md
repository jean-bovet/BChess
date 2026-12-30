---
name: release
description: "release", "App Store", "submit BChess", "ship to the public": publish the build testers have on TestFlight to the App Store (iPhone/iPad and Mac, one record). A TestFlight build is `/testflight`.
allowed-tools: Read, Edit, Write, Bash, AskUserQuestion
---

# /release — publish the tested TestFlight build of BChess to the App Store

- App: **BChess**, bundle ID `ch.arizona-software.BChess`, App Store product `BChess (iOS)` (the
  Xcode Cloud product, passed as `--app "BChess (iOS)"` to every `app-store` call). The Xcode Cloud
  product builds both apps.
- Platforms: iPhone and iPad (`BChess (iOS)`, App Store platform `IOS`, families `iphone,ipad`) and
  the Mac (`BChess (macOS)`, platform `MAC_OS`, family `mac`). They share one App Store record, but
  App Store Connect keeps **one version per platform**: every `app-store` step below runs once for
  `--platform IOS` and once for `--platform MAC_OS`, and Jean submits each platform's version.
- **1.0 has shipped** on both platforms (tag `v1.0`, 2026-11-04): every release from here on is a
  later version with the full flow (What's New, notes commit, `prepare`).
- The App Store setup lives in App Store Connect only; this repo has no release document. The App
  Store page's URLs: support `https://jean-bovet.ch/bchess/`, privacy policy
  `https://jean-bovet.ch/bchess/privacy/` — 1.0 set them; should `check` find one missing, set it with
  `app-store metadata --app "BChess (iOS)" --version <v> --support-url https://jean-bovet.ch/bchess/ --privacy-url https://jean-bovet.ch/bchess/privacy/`
  instead of asking. A bare URL (no `<l>=`), as here, sets every locale.
- The privacy manifest is `Shared/PrivacyInfo.xcprivacy`, bundled by both apps: UserDefaults
  (CA92.1) and file timestamps (C617.1).
- `main` requires pull requests (a GitHub rule): the notes commit of §5 goes through one; never push
  `main`.
- No `release` branch: the `v<version>` tag marks the published commit. The `v0.1` tag is older: a
  2021 commit on GitHub, not an App Store release.

## How a release reaches the App Store

- **This skill builds nothing.** Every build comes from `/testflight`. `/release` publishes the
  commit `origin/testflight` points to — the **candidate**, the build Jean tested — even when `main`
  has moved on since; those later commits wait for the next `/testflight`.
- **Nor does it run tests.** Every test already ran in `/testflight`'s full run, the only run of all
  of them (`/develop` lands each plan on only the tests the change needs). A red test is fixed
  through `/develop`, then another `/testflight`.
- The version was set by `/testflight` and stays the same for every TestFlight build until this
  skill tags it. Fixing a rejected or broken candidate is therefore another `/testflight` at the same
  version, then `/release` again.
- The `app-store` tool creates the App Store version, sets What's New on every locale, configures
  the phased release and attaches the candidate's build (`attach-build`), per the global rules on
  the App Store tools. Submitting for review is Jean's, in App Store Connect.
- Three hard stops: the readiness audit (§2b) when it finds a problem, the notes review (§4) and App
  Review (§6). Never continue past one without an explicit answer from Jean.
- **Retired domains and email addresses** follow the global rules, everywhere: shipped files, every
  App Store URL, description and notes. Both checkers in §2b flag them. (The bundle ID
  `ch.arizona-software.BChess` cannot change and is not a link.)
- It runs in the main conversation — no subagent. Stop on the first failure, say which step failed
  and why, and leave the rest undone. Never fake a check that is Jean's to make.

## 1. Guards

```bash
git rev-parse --abbrev-ref HEAD                      # must be main
git status --porcelain --untracked-files=all         # must be empty
git fetch origin main testflight --tags
git rev-list --count main..origin/main               # must be 0 (main not behind)
git rev-parse origin/testflight                      # the candidate
git merge-base --is-ancestor origin/testflight main  # must succeed
```

Changes you did not make: never stash, commit, discard or include them. Name them and ask Jean.

`origin/testflight` not in `main` usually means the last `/testflight` pull request is still open:
Jean merges it with a merge commit first.

## 2. The candidate — new, resumed or nothing

The marketing version is `MARKETING_VERSION` in the project, `BChess.xcodeproj` (both Info.plists read it):

```bash
git grep -h MARKETING_VERSION <candidate> -- BChess.xcodeproj
```

Read the candidate's version. It must be above the live App Store version (1.0 or later), and match the
version being prepared there when one already exists (`app-store status --app "BChess (iOS)"`, on both
platforms); otherwise stop. Then:

```bash
git rev-parse -q --verify "v<version>^{commit}"       # the version's tag, if any
git describe --tags --abbrev=0 --match 'v*' <candidate>^   # the last release tag before it
git log --format='%h %s' <last-tag>..<candidate>      # what the App Store has not received
```

On a **first release** there is normally no `v*` tag yet: `describe` fails, and the range is the whole
history up to the candidate (`git log <candidate>`); it is not empty. BChess's first release was 1.0
(`v1.0`): `describe` now finds that tag or a later one, never the older `v0.1`.

- **Tag on the candidate**: this version is already released. Report `app-store status` and stop.
- **Tag on another commit**: the candidate's version has shipped before; `/testflight` must bump
  it first. Stop.
- **No tag, range empty**: nothing to release. Stop.
- **No tag, and `git log --format=%s <candidate>..main` has `Release notes <version>`** (or its pull
  request is still open: `gh pr list --search "Release notes <version>"`): an earlier run stopped
  after §5. Keep those notes, re-run §6 (`prepare` is idempotent) and continue. A notes file without
  that commit is only a draft: §4 rewrites it from the range. A first release has no notes commit:
  a resumed run simply repeats §2b and §6, both read-only or idempotent.
- Otherwise it is a **new release** of that range.

**CI.** Find the Xcode Cloud run of the candidate's commit (`xcode-cloud builds --limit 10`) and
`report` it: every action passed, including test actions on a run marked SUCCEEDED, and the run has
zero warnings in our own sources (or the warnings policy the repo states in its own part). Note its
build number for §6.

Here: `xcode-cloud builds "BChess (iOS)" --limit 10` and `xcode-cloud report "BChess (iOS)" <build number>`
(the tool's path is in the global working agreement). The run that pushing `testflight` started holds
both archives (Archive - iOS, Archive - macOS): both must have passed and uploaded.

**App Store eligible.** `xcode-cloud audience "BChess (iOS)"` must show `APP_STORE_ELIGIBLE` for the
archive actions of the workflow that built it. An `INTERNAL_ONLY` build is TestFlight-only and App
Store Connect never attaches it to a version; the API cannot change the setting. Stop and ask Jean to
set each archive action's Distribution Preparation to "App Store Connect" (Xcode ▸ Integrate ▸ Manage
Workflows), then `xcode-cloud rebuild "BChess (iOS)" <build>` (the same commit, a new build number:
use that one from here on).

## 2b. Readiness audit (STOP on any problem)

App Review and App Store Connect reject, or hold, a submission for things no test catches. Run both
read-only checkers. `release-check` reads the working tree, which §1 proved is `main`; when
`git diff --stat <candidate> main` touches the project, Info.plist or sources, run it in a
temporary worktree of the candidate instead (`git worktree add`, then remove it).

```bash
release-check                                                        # the repo's sources
app-store check --app "BChess (iOS)" --platform IOS --version <version> --families iphone,ipad
app-store check --app "BChess (iOS)" --platform MAC_OS --version <version> --families mac
```

`release-check` prints the families as `ipad,iphone,mac`; split them per platform as above. It also
scans the vendored `Dependencies/gtest`, which ships in no app: a finding only there is not a
problem.

Each prints `PROBLEM`, `CHECK` and `ok` lines. What they cover, and what to judge in the `CHECK`s:

| Area | Watch for |
|---|---|
| Privacy manifest | Required-reason APIs (UserDefaults, file timestamps, boot time, disk space, keyboards) used without `PrivacyInfo.xcprivacy` declaring them: ITMS-91053, rejected. An app with extensions declares each one in the manifest of every bundle that compiles it (shared sources count for each) |
| Export compliance | No `ITSAppUsesNonExemptEncryption`: every build waits on "Missing Compliance" |
| Description, keywords, promotional text | Still true of this build: an old description promising removed features (guideline 2.3), a retired domain, an old device ("iPod touch") |
| Screenshots | A set at the required size for **every** device family the build supports, in every store locale (a newly added iPad needs iPad screenshots); old sets that show an outdated UI |
| App Preview videos | The `<locale>: App Preview videos` `CHECK` line lists each locale's videos: do they still show this build's UI? An outdated video is replaced or removed (`app-store previews`), not left; a locale with none is fine unless the repo ships them |
| URLs | Support and marketing URLs on every locale, a privacy policy URL (required), all `https` and returning 200, none on a retired domain |
| Copyright | Current year |
| Age rating | Questions Apple added since the last release left unanswered block submission |
| Email addresses | As the global rules place them: the App Review contact is the `apple-review` address; support pages, description and in-app text use the `public` one; the `never-public` address appears nowhere |
| App Review details | Contact still current; "sign-in required" off unless there is a login; notes that explain every permission (`NS…UsageDescription`) and any hidden or hard-to-reach feature |
| App Privacy label | Not readable through the API: compare it with what the build collects (permissions, SDKs, network use); an app last updated before 2020 may have none |
| Features removed since the live version | What's New (§4) must say so; the description must not still promise them |

Two things the checkers do not read, judged by hand (rules and sizes in `docs/iphone-duo.md`, next to the tools the global working agreement names):

- **iPhone Duo SDK**: the candidate's iOS build was archived with the iOS 27.1 SDK or later
  (`xcode-cloud report "BChess (iOS)" <build> --logs DIR`, then grep the iOS archive log for
  `iPhoneOS27.1.sdk`; "Latest Release" workflows have had it since Xcode 27.1). A 27.0 build leaves
  the inner display's right edge to the status bar: not a stop, but say so in the report, and never
  call such a build Duo-ready.
- **iPhone Duo screenshots**: a set for the inner display (2853 x 2007) and one for the outer display
  (1398 x 2034) when the repo has them (`/app-store-screenshots`; BChess's are `AppStore/screenshots-duo-inner.json` and
  `screenshots-duo-outer.json`); they earn the product-page badge now and are
  required from April 2027 for 27.1-SDK apps. `check` lists them as `IPHONE_DUO: <n> (asset library)`; they are
  uploaded with `app-store screenshots --display-class IPHONE_DUO` (both sets' files in one call per locale, the
  inner display's slides then the outer's: that skill, §4), never by hand.

A first release's page starts empty, so its audit lists the whole page as problems; BChess's was 1.0,
and that page now exists, so a problem here is a real regression. BChess collects nothing and makes no network access (invariant I5): its App Privacy
label is "Data Not Collected", and the privacy policy says so.

If either checker exits non-zero, or a `CHECK` shows something false, **stop**: list each problem
with its proposed fix (code fixes follow the repo's own workflow and need a new `/testflight`;
App Store page fixes use `app-store metadata`, `age-rating`, `screenshots` and `previews`; pages on the web go
on the non-retired domain), and ask Jean whether to fix them. Resume at §2 once fixed — a code fix
changes the candidate.

## 3. Questions

Ask with `AskUserQuestion`, in one call (skip what Jean already answered):

1. **Tested** — is the TestFlight build `<version> (<build>)`, commit `<candidate>`, good to
   publish? Anything but yes: stop.

2. **Screenshots** — §2b proved an iPhone 6.9" (or 6.7"), an iPad 13" and a Mac set exist, and
   listed the two iPhone Duo sets; did the UI change enough to retake any of them
   (`/preview-gallery` shows the iPhone screens; `/app-store-screenshots` renders every set from
   its captures)? A Duo set `check` does not list is not a question: §6 renders and uploads it.
3. **Description** — does a new feature, or a change on one platform, belong in it?
4. **Privacy policy** — does the range change what the app stores or sends, so the privacy policy
   page and the App Privacy label must change?

## 4. App Store notes (STOP for review)

Read the subjects and bodies of the §2 range. Keep only what a user of the App Store version will
notice, written from their side: no ticket ids, internal names, file names or "fix for #…"; no
emoji (App Store Connect rejects some); at most 4000 characters per locale.

One notes file per locale from the second release on: `ReleaseNotes/<version>-en-US.txt`, used for both platforms,
and `ReleaseNotes/<version>-<locale>.txt` for fr-FR, de-DE, it, ar-SA and he (`prepare --notes <locale>=<file>`), all six on every release. Plain text: a one-line lead, then short `- ` lines;
match the previous file's tone once there is one (`app-store status` shows the live notes). Say when an
item concerns only iPhone/iPad or only the Mac. The listing has the locales of `AppStore/app-info.txt`.

**Every locale of the page.** One notes file per locale the App Store page carries; no locale falls back to
the English notes. Every locale
but English is written, not machine-literal: the app's own strings where it speaks that language, the page's
description elsewhere. Locales Jean doesn't read get the repo's translation checks (Apple's glossary, a blind
back-translation).

**The App Store page.** A repo that keeps its page texts in `AppStore/` (one description per locale, at
most 4000 characters; `keywords.txt`, at most 100 bytes per locale; `app-info.txt` with the name and
subtitle, at most 30 characters each) updates the English text and its translations when the range
changes what a description promises, shows them with the notes, stages them with the notes commit (§5)
and pushes them with `app-store metadata` in §6 — only when `AppStore/` changed, or `check` reports a
locale missing something. Refuse any page file that still contains `TODO`. BChess's `AppStore/` holds the page
in six locales (the Swiss four, then Arabic and Hebrew), in store order en-US, fr-FR, de-DE, it, ar-SA, he: `app-info.txt` (`locale|name|subtitle`, the name `BChess`
everywhere), `keywords.txt` (`locale=k1,k2,…`, at most 100 bytes, checked with `LC_ALL=C awk '{ print length($0) -
index($0, "=") }'`), `description-ios-<locale>.txt` and `description-mac-<locale>.txt` (the Mac text says document
windows and the Game menu where the iOS one says the Games list and the More menu), and the five slides files
(`screenshots*.json`, `locales` in store order, one headline per locale). The English texts are the page App Store Connect
carried when they were copied (`app-store check` prints them); from then on `AppStore/` is the source and `metadata` pushes
it. A new language is a new set of these files and a new `locales` entry in every slides file.

App Store Connect refuses a What's New on an app's first version; 1.0 was BChess's, so every release now
writes the notes above.

Show Jean every notes file in full, with the commit list it came from, and ask for a yes or his
edits. Apply edits and show again until approved. **Do not commit before that.**

## 5. Commit the notes on `main`

Stage only the notes files (and `AppStore/` when it changed) — never `git add -A` — and end the commit
message with the session's attribution trailer. `main` takes it through a pull request:

```bash
git switch -c release-notes-<version>
git add ReleaseNotes/<version>-en-US.txt ReleaseNotes/<version>-fr-FR.txt ReleaseNotes/<version>-de-DE.txt \
    ReleaseNotes/<version>-it.txt ReleaseNotes/<version>-ar-SA.txt ReleaseNotes/<version>-he.txt   # the locales that have a file
git add AppStore/                                     # only when §4 changed it
git commit -m "Release notes <version>"
git push -u origin release-notes-<version>
gh pr create --base main --title "Release notes <version>" --body "<the notes>"
git switch main
```

Jean merges it (any merge method; the title keeps the subject `Release notes <version>` that §2
looks for). Never push `main`, and never merge it yourself unless Jean says so. §6 does not wait for
the merge: `prepare` reads the local file.

The notes commit lands after the candidate on `main`; the tag in §7 still goes on the candidate.

## 6. App Store Connect (STOP for App Review)

```bash
app-store status --app "BChess (iOS)"
# The page, from AppStore/ (only when AppStore/ changed, or check reports a locale missing something): per platform, every locale.
# metadata needs the version to exist. status shows it already does (a resumed release, a version created earlier):
# run this loop here, before prepare. prepare will create it: run prepare first, then this loop, then prepare again.
for p in ios mac; do   # ios -> --platform IOS, mac -> --platform MAC_OS
  app-store metadata --app "BChess (iOS)" --platform <IOS|MAC_OS> --version <version> \
      --add-locale fr-FR --add-locale de-DE --add-locale it --add-locale ar-SA --add-locale he \
      --name <locale>=BChess (every locale of app-info.txt) \
      --subtitle <locale>=<subtitle from app-info.txt> ... --keywords <locale>=<keywords from keywords.txt> ... \
      --description <locale>=AppStore/description-$p-<locale>.txt   # en-US fr-FR de-DE it ar-SA he
done
app-store prepare --app "BChess (iOS)" --platform IOS --version <version> --notes-file <notes file> \
    --notes fr-FR=<file> --notes de-DE=<file> --notes it=<file> --notes ar-SA=<file> --notes he=<file>   # every page locale (§4)
app-store prepare --app "BChess (iOS)" --platform MAC_OS --version <version> --notes-file <notes file> \
    --notes fr-FR=<file> --notes de-DE=<file> --notes it=<file> --notes ar-SA=<file> --notes he=<file>
app-store attach-build --app "BChess (iOS)" --platform IOS --version <version> --build <build>      # the candidate's, from §2
app-store attach-build --app "BChess (iOS)" --platform MAC_OS --version <version> --build <build>
app-store check --app "BChess (iOS)" --platform IOS --version <version> --families iphone,ipad     # must report 0 problems and "build <build> attached"
app-store check --app "BChess (iOS)" --platform MAC_OS --version <version> --families mac         # must report 0 problems and "build <build> attached"
```

`attach-build` refuses a build that is missing, still processing, expired or internal-only; wait
for processing, or see "App Store eligible" in §2.

`prepare --release-type` sets the type only when it creates the version; one that already existed keeps
its type (`app-store status` prints `releaseType=`), and no subcommand changes it: a wrong type is
Jean's manual step in App Store Connect (App Store Version Release), listed below and verified with
`status` before the §8 report. A first release skips `prepare` and fills the page with
`app-store metadata`, `age-rating` and `screenshots` instead; BChess's (1.0) is behind it, so `prepare` always runs.

**A new page locale** is added with `app-store metadata --app "BChess (iOS)" --platform <IOS|MAC_OS> --version
<version> --add-locale <l> --name <l>=BChess` (each new locale needs its name). `metadata` needs the version to
exist: when it already does (a resumed release, a version created earlier), run that call **before** `prepare`, so
one pass gives the new locale its What's New; when `prepare` creates the version, run `metadata` after it, then
`prepare` again. `--add-locale` does nothing for a locale the version already has, so the same commands serve
every release.

**Screenshots: you upload them, Jean only approves.** When §3 or §2b says screenshots need updating, or `check`
lists a device family with no set (an `IPHONE_DUO` set missing counts), render every set, show Jean all the renders
in one go, and once he approves, upload them yourself with `app-store screenshots` (the Duo sets as §2b says), for
every locale the page carries (en-US, fr-FR, de-DE, it, ar-SA, he): none falls back to the English set unless the
repo says so. Jean never uploads by hand. Run `check` again afterwards, until every family has its set. Here: the iPhone set through
`/app-store-screenshots` §4, the others with `app-store screenshots --app "BChess (iOS)"` (`--platform IOS`:
`APP_IPHONE_67` or `APP_IPHONE_69`, and `APP_IPAD_PRO_3GEN_129`; `--platform MAC_OS`: `APP_DESKTOP`); the two Duo
sets together with `app-store screenshots --display-class IPHONE_DUO`, both sets' files in one call per locale, the
inner display's slides then the outer's (`/app-store-screenshots` §4).

When the repo has a product page header or search results image (`/app-store-screenshots`; BChess has none
yet), upload it here, once Jean approved the renders: `app-store creative --app "BChess (iOS)" --placement <p>
--version <version> FILE` for a text-less image, one call per locale with `--locale <l>` for a localized one.

The app ships on two platforms, so each has its own version of the same number. If App Store Connect
refuses a step for one platform (What's New, the phased release), stop and report the error to Jean.

Then list Jean's manual steps:

- confirm the App Privacy label matches the build (the API cannot read it);
- submit version `<version>` for review, each platform separately (the `IOS` and the `MAC_OS` version);
- switch the release type when `app-store status` shows the wrong `releaseType=` (above);
- the privacy policy changed (§3 answer 4): the privacy policy page, and the App Privacy label in
  App Store Connect.

**Stop here** until Jean says App Review approved the version (or he released it). On a rejection
that needs a code change: land the fix, `/testflight` (same version), then `/release` again.

## 7. Ship: tag the candidate

The tag is lightweight and goes on the **candidate**, not on `HEAD`:

```bash
git tag v<version> <candidate>                    # only when §2 found no tag
git push origin v<version>
git ls-remote origin "refs/tags/v<version>"       # must print the candidate's SHA
```

The app ships on two platforms: tag only once every platform's version is approved — **both** the `IOS`
and the `MAC_OS` version approved or released; the tag says the candidate shipped everywhere. If Jean
releases one platform first, the tag waits for the other.

No release branch.

## 8. Report

- the version, the candidate's sha and build number, the range that shipped, the tag;
- the notes commit and its pull request;
- the manual steps still open in App Store Connect, if any;
- that the next `/testflight` bumps the version.
