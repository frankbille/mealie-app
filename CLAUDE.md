# Mealie app: notes for Claude

Native SwiftUI app (iPhone and iPad, iOS 26.1+) for browsing and cooking from the owner's self-hosted Mealie server.
For the owner and their family, installed from Xcode; it is not going to the App Store.

Read `docs/ARCHITECTURE.md` before changing code: structure, principles, decisions, test server, tests and known pitfalls.
Keep that file and this one up to date in the same commit when something they describe changes.

## What matters to the owner

- **Fast and offline first.** Show what is stored at once; the network only refreshes it. Never trade this away.
- **Stay signed in** for as long as possible, with every sign-in method Mealie has.
- A modern, native look, and cooking mode that works in a kitchen: large text, large targets.
- Mealie is the source. Don't put the original recipe website in the foreground; use Mealie's own API features.
- Danish matters as much as English.

## How to work

- **Work independently.** Make implementation and design decisions yourself; they can be refactored later. Ask at the start
  if you need something only the owner can give. In the final message, name the choices they may want to change.
- **Delegate to cheaper subagents.** The owner asks for this explicitly, to save tokens: give the coding, testing and broad
  searching to Sonnet or Haiku agents, and keep planning, review of the diff and screenshots, and merging in the main session.
  Do a change of a few lines directly. Give each agent exact behaviour, files, checks and its own simulator, and ask for a
  short report. Agents working at the same time need separate git worktrees (`.claude/worktrees/`, ignored by git).
- **Verify in the running app**, not only by building: tests plus a look at the screenshots, on iPhone and iPad, in both
  languages when text changed. See "Before finishing" below.
- **Find the cause of a failing test.** Don't call it flaky without evidence: one that looked like timing was a real bug.
- **Only touch this folder**, and only stop programs and containers you started. Clean them up afterwards.
- **Use simulators.** The owner's iPhone is their personal phone: install on it only if they offer it in that session.
- **Report briefly and plainly**: what changed as seen in the app, what was tested, and what was not.

## Git

- Every commit must use the email `github@frankbille.dk`. The computer's global git email is a different one that must not end
  up here, and a new clone falls back to it. Check with `git config user.email` before the first commit; if it is wrong:
  `git config --local user.email github@frankbille.dk`.
- Commit along the way, in sensible steps, on a branch. Merge to `main` when the work is tested and the owner wants it there.
- Push only when asked. Never use `git push --mirror` or `--all`: local tool checkpoints (`refs/orca/`) hold the other email.
- The GitHub repo is private. Still, never commit real server addresses, passwords, tokens or the owner's own recipes.

## Before finishing

1. `swift test` in `Packages/MealieKit`.
2. `scripts/check_strings.sh` if any text changed.
3. `scripts/bt.sh <udid>`, then `scripts/ui_test.sh <udid> <output>` on an iPhone and an iPad simulator, and look at the
   screenshots in `.build/ui/<output>`. Run only the relevant classes while iterating, and everything once at the end.
4. A Release build for a device, if project settings or `#if DEBUG` code changed:
   `xcodebuild -project Mealie.xcodeproj -scheme Mealie -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/dd-release CODE_SIGNING_ALLOWED=NO build`

## Text

- English is the source language; every string needs Danish in the same change. Danish is informal ("du"), short and natural,
  not word for word. Reuse the words already in the catalogs and Mealie's own Danish terms (tags are "mærkater").
- Danish is often longer: check buttons, titles and the search field in screenshots.
- Recipe content comes from the server and is never translated.
