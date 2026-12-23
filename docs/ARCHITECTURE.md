# Architecture

Native SwiftUI app (iOS/iPadOS 26+, Swift 6) for browsing and cooking from a self-hosted Mealie server.

- `Packages/MealieKit`: everything except UI. Networking, sign-in, SQLite (GRDB), sync, images, the markdown/HTML of recipe text. Tested on macOS with `swift test`.
- `App/`: SwiftUI only. Talks to `AppSession` and `RecipeStore`, never to the network or database.
- `project.yml`: source of truth for `Mealie.xcodeproj`. Run `xcodegen generate` after adding files.

## Principles

1. **Local first.** Every screen renders from local data, synchronously when possible. The network only refreshes storage. No spinner on a recipe that has been synced.
2. **Sync** lists all summaries, compares `updatedAt`, fetches only changed details, deletes what disappeared. Never deletes on a partial or failed listing.
   Opening a recipe shows the stored one and asks the server about that recipe alone (at most once a minute).
3. **Sign in once.** Every method ends in a long-lived API token in the Keychain. A 401 never destroys local data.
4. Library summaries live in memory; details, search (FTS5) and images live on disk.

## Images

Recipe photos are versioned by the server. Pictures inside steps and notes (`<img>` or markdown) are addressed by their text:
any path containing `/api/media/recipes/` is loaded from the account's current server, whatever host the text names; other
web addresses are fetched without token or Mealie headers. Every image that is shown is kept. With "Sync Images" on, all of
them are also downloaded after a sync (full photos and step pictures wait for Wi-Fi). A step picture is fetched again when its
recipe has changed, and the old copy stays if that fails.

## Decisions

Settled with the owner or learned the hard way; don't undo them by accident.

- **Sharing** uses Mealie's share links (`/api/shared/recipes`), public and valid for 30 days by default. A link with at least
  14 days left is reused. There is deliberately no "open in browser" and no link to the original recipe site.
- **Ingredients on the recipe page** are plain text, without bullets or anything to tap. Checking off belongs to the preparation view.
- **Leaving cooking** keeps the place for 12 hours. "Stop Cooking", on the recipe page and in the X dialog, clears the place, the
  ticked ingredients and that recipe's timers, and never restarts cooking. Both go through `TimerCenter.stopCooking`.
- **Settings has one Synchronization group** with one status line for recipes and images. "Sync Images" only decides whether images
  are downloaded up front; anything shown is always kept. Its stored key is still `downloadsAllPhotos`, to keep people's choice.
- **The sync indicator** beside the Settings button waits 0.7 s, so routine syncs don't flash it.
- **An interrupted image download** goes on when the app opens again, even if it is too soon to sync recipes.
- **Theme** is set on the window (`AppAppearance`), because `preferredColorScheme` doesn't reach sheets that are already open.
- **Keys in cooking** are UIKit key commands (`StepKeys`), because `onKeyPress` needs focus, which is lost after alerts.
- **Dialogs with a cancel choice** are alerts: on iOS 26 `confirmationDialog` can show as a popover without the cancel button.
- **Durations and nutrition labels** are localized when shown, not when synced, so they follow a language change.

## Development

Needs Xcode, XcodeGen (`brew install xcodegen`) and Docker. Simulators: `xcrun simctl list devices available`; the scripts take the id.
Boot them first (`xcrun simctl boot <id>`) and shut them down afterwards.

Test server: `docker run -d --name mealie-app-dev -p 127.0.0.1:9925:9000 -e BASE_URL=http://localhost:9925 ghcr.io/mealie-recipes/mealie:latest`,
wait until it answers: `curl -s -o /dev/null --retry 60 --retry-delay 1 --retry-all-errors http://localhost:9925/api/app/about`,
then `python3 scripts/seed_dev_server.py` (`--step-images` only adds the recipe with pictures in its steps). Login `changeme@example.com` / `MyPassword`.

Single sign-on: run `python3 scripts/mock_oidc.py` and recreate the container with `-e OIDC_AUTH_ENABLED=true -e OIDC_SIGNUP_ENABLED=true
-e OIDC_CONFIGURATION_URL=http://host.docker.internal:9555/.well-known/openid-configuration -e OIDC_CLIENT_ID=mealie -e OIDC_CLIENT_SECRET=secret
-e OIDC_PROVIDER_NAME=TestID`. Without it the single sign-on tests are skipped.

Tests: `swift test` in `Packages/MealieKit`; `scripts/bt.sh <simulator>` then `scripts/ui_test.sh <simulator> <output> [Class[/test]]`
for the UI, with screenshots in `.build/ui/<output>`.

The app is in English and Danish (string catalogs in `App/Resources` and MealieKit); run `scripts/check_strings.sh` after changing any text.

Launch argument `-preview` runs the app on built-in sample data without a server. `-offline` fails every request; `-slowSync`
deletes the stored images and delays requests, to watch synchronization progress.

More launch arguments (DEBUG only) open a place directly, which is the quickest way to a screenshot: `-screen <name>` (names in
`DebugLaunch.swift`); `-recipe <slug>` with `-cook <page>`, `-timers`, `-timer <seconds>` or `-ring` (`RecipeDebugLaunch.swift`);
`-resetCooking`; `-noPermission` skips the notification prompt; `-AppleLanguages "(da)" -AppleLocale da_DK` for Danish.

The package's `LiveTests` are skipped unless `MEALIE_TEST_URL` is set, e.g. to the test server. The UI suite's
`PerformanceTests` run only when named: `scripts/ui_test.sh <simulator> <output> PerformanceTests`.

Pitfalls:

- The UI tests need the test server, seeded and running. Remove it afterwards with `docker rm -f mealie-app-dev`.
  If it was already running, another session is probably using it: share it, and leave it running.
- Run one build at a time in a checkout. After one build, tests can run on two simulators at the same time.
- `ui_test.sh` replaces earlier output with the same name. Tests can fail to start with "Busy" on a simulator that has just booted;
  restart the simulator and run again.
- When a button or title is renamed, search `UITests` for the old text.
- Xcode may rewrite the `.xcstrings` files when building. If only their formatting changed, that is harmless; commit it.
- After merging branches that both added files, run `xcodegen generate` rather than merging `project.pbxproj` by hand.

Not tested so far: the app's keyboard control on a real iPad, and iOS 27 in a simulator. The single sign-on tests have not been run since the
Danish translation was added.
