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

- **Work independently, all the way to a pull request.** Don't ask; make the implementation and design decisions yourself, they
  can be refactored later. The exception is something only the owner can give, such as access: ask for that at the start.
- **Delegate to cheaper subagents.** The owner asks for this explicitly, to save tokens: give the coding, testing and broad
  searching to Sonnet or Haiku agents, and keep planning, review of the diff and screenshots, and the pull request in the main session.
  For a change of a few lines, write the code directly, but still delegate the test runs and screenshots. If you don't delegate,
  say why in the report. Give each agent exact behaviour, files, checks and its own simulator, and ask for a short report.
  Agents working at the same time need separate git worktrees (`.claude/worktrees/`, ignored by git).
- **Verify in the running app**, not only by building: tests plus a look at the screenshots, on iPhone and iPad, in both
  languages when text changed. See "Testing" below.
- **Find the cause of a failing test.** Don't call it flaky without evidence: one that looked like timing was a real bug.
- **Only touch the checkout you were started in**, and only stop programs and containers you started. Clean them up afterwards.
  Other sessions may be working in other worktrees at the same time, on the same simulators and test server.
- **Use simulators.** The owner's iPhone is their personal phone: install on it only if they offer it in that session.
- **Report briefly and plainly**: what changed as seen in the app, what was tested, and what was not.

## Pull requests

The result of every piece of work is a pull request to `main`, tested and ready to review. The owner decides about merging.

- **Describe the change itself**: what is different in the app, and what was and wasn't tested. Don't justify or defend
  decisions; the owner takes that up in the session if they disagree.
- **Show before and after screenshots** in the description, side by side, of every screen that looks different, so the change can
  be judged without running the app. Take the "before" ones from `main`. `gh pr create --attach` uploads images. Use the seeded
  test recipes, never the owner's own. Leave screenshots out when nothing visible changed.

## Git

- Every commit must use the email `github@frankbille.dk`. The computer's global git email is a different one that must not end
  up here, and a new clone falls back to it. Check with `git config user.email` before the first commit; if it is wrong:
  `git config --local user.email github@frankbille.dk`.
- Commit along the way, in sensible steps. Never commit or push to `main` directly.
- Never use `git push --mirror` or `--all`: local tool checkpoints (`refs/orca/`) hold the other email.
- The GitHub repo is public. Never commit real server addresses, passwords, tokens or the owner's own recipes.

## Testing

Test in the package (`swift test`, seconds) rather than in a simulator (minutes): put what the app decides in `App/Logic`, with
its tests in `Packages/MealieKit/Tests/MealieKitTests/App`. There are no UI tests, on purpose: GitHub should be done within 10 minutes.
It runs everything on every pull request, also drafts: package tests, translations, a Release build, and a check that the app starts
and draws its main screens on iPhone and iPad. Nothing taps through the app, so do that yourself for what you changed.

1. While working: `scripts/test_changed.sh <udid>` runs what covers the changes. One simulator is enough. Look at the screens you
   changed in the simulator too, on iPhone and iPad; launch arguments open them directly (see `docs/ARCHITECTURE.md`), and
   `xcrun simctl io <udid> screenshot <file>` takes the picture. What no automatic test covers is listed at the end of that file.
2. Push early and open the pull request as a **draft** (`gh pr create --draft`), then follow it with `gh pr checks --watch`.
   A new push cancels the run in progress, so collect fixes instead of pushing each one.
3. Look at GitHub's own pictures: `gh run download <run> -n screenshots-iPhone -D .build/ui/ci-iPhone` (and `-iPad`).
   A job that found no free Mac is cancelled: `gh run rerun <run> --failed`.
4. When all checks pass and the screenshots look right, finish the description and mark it ready: `gh pr ready`.

## Text

- English is the source language; every string needs Danish in the same change. Danish is informal ("du"), short and natural,
  not word for word. Reuse the words already in the catalogs and Mealie's own Danish terms (tags are "mærkater").
- Danish is often longer: check buttons, titles and the search field in screenshots.
- Recipe content comes from the server and is never translated.
