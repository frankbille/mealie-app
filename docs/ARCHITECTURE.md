# Architecture

Native SwiftUI app (iOS/iPadOS 26+, Swift 6) for browsing and cooking from a self-hosted Mealie server.

- `Packages/MealieKit`: everything except UI. Networking, sign-in, SQLite (GRDB), sync, images, the markdown/HTML of recipe text. Tested on macOS with `swift test`.
- `App/Sources`: SwiftUI and what needs iOS. Talks to `AppSession` and `RecipeStore`, never to the network or database.
- `App/Logic`: what the app decides, without needing iOS: cooking progress, timers, servings, filters, sign-in. The app compiles
  it, and so does MealieKit as the target `AppLogic` (a link to the folder), only to test it on a Mac. It must build for macOS.
  What needs iOS is handed in from `App/Sources`, such as `TimerAlerts` (alarms, notifications, sound).
- `TimerWidget/`: the `MealieTimers` widget extension, which draws a running timer on the Lock Screen and in the Dynamic
  Island. It shares only `TimerShared.swift` and `TimerLink.swift` with the app, has its own string catalog and no asset catalog.
- `project.yml`: source of truth for `Mealie.xcodeproj`. Run `xcodegen generate` after adding files.

## Principles

1. **Local first.** Every screen renders from local data, synchronously when possible. The network only refreshes storage. No spinner on a recipe that has been synced.
2. **Sync** lists all summaries, compares `updatedAt`, fetches only changed details, deletes what disappeared. Never deletes on a partial or failed listing.
   Opening a recipe shows the stored one and asks the server about that recipe alone (at most once a minute).
3. **Sign in once.** Every method ends in a long-lived API token in the Keychain. A 401 never destroys local data.
4. **Changes made in the app** (favorites, ratings, made recipes) show at once and wait in the database until the server has them.
   A sync meanwhile never shows the old value. Before sending an event again after a lost answer, the app looks for it on the server.
5. Library summaries live in memory; details, search (FTS5) and images live on disk.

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
- **Timers look like one or like many.** One is a wide capsule; two or more are tiles in a row, soonest first. A tap goes
  to the step; there is no pause or extra time.
- **A timer is cancelled where it was started** (the step it was started on shows "Cancel" in place of the start button),
  or by holding it in the bar or the pill, or on the Live Activity. No confirmation.
- **Timer names come from the recipe text** (`TimerNamer`, word tables for English and Danish), because Apple's
  NaturalLanguage has no Danish and Foundation Models needs Apple Intelligence. Without a good name it is "Step N".
  Both places that start a timer take the name from `StepTimer.all`.
- **Timers ring as system alarms** (AlarmKit), so they show outside the app and ring through silent mode and Focus. If
  alarms are refused or scheduling fails, a notification and the app's own sound do it instead. Never both for one timer
  (`CookTimer.hasSystemAlarm`). A system alarm that disappears was stopped outside the app, and its timer goes with it.
- **The app's ringing banner stays away from system alarms**, which show their own alert over the app. The exception is an
  alarm that was already ringing when the app was opened: it may have no alert left on screen.
- **Reaching the Done page registers the recipe as made**, without asking, and can be undone. As in Mealie's own "I Made This",
  that is an event on the recipe's timeline plus the household's "last made" date. A note belongs to that event; the stars are the
  user's own rating. Both can be given for 12 hours, also from the recipe page, because people eat first. Finishing the
  same recipe again within those 12 hours is the same cooking.
  It is registered once per cooking run, so an undo sticks when paging back and forth. The note is edited in a sheet, because
  the cooking keys are only ignored under one.
- **Durations and nutrition labels** are localized when shown, not when synced, so they follow a language change.

## Development

Needs Xcode, XcodeGen (`brew install xcodegen`) and Docker. Simulators: `xcrun simctl list devices available`; the scripts take the id.
Boot them first (`xcrun simctl boot <id>`) and shut them down afterwards.

Test server: `docker run -d --name mealie-app-dev -p 127.0.0.1:9925:9000 -e BASE_URL=http://localhost:9925 ghcr.io/mealie-recipes/mealie:latest`,
wait until it answers: `curl -s -o /dev/null --retry 60 --retry-delay 1 --retry-all-errors http://localhost:9925/api/app/about`,
then `python3 scripts/seed_dev_server.py` (`--step-images` only adds the recipe with pictures in its steps). Login `changeme@example.com` / `MyPassword`.
The recipes are in `scripts/seed/recipes` and their photos in `scripts/seed/photos`, so seeding needs no other server. They are written for
this project, and the photos are CC0 or public domain: never add recipes or photos from recipe sites or from the owner's server.

Single sign-on: run `python3 scripts/mock_oidc.py` and recreate the container with `-e OIDC_AUTH_ENABLED=true -e OIDC_SIGNUP_ENABLED=true
-e OIDC_CONFIGURATION_URL=http://host.docker.internal:9555/.well-known/openid-configuration -e OIDC_CLIENT_ID=mealie -e OIDC_CLIENT_SECRET=secret
-e OIDC_PROVIDER_NAME=TestID`. Try it by hand: no test signs in through a browser.

Tests: everything that can be is tested on the Mac with `swift test` in `Packages/MealieKit`, against a fake server, and takes seconds.
There are no UI tests. `scripts/build.sh <simulator>` and then `scripts/smoke.sh <simulator> <output>` only show that the app starts: it
opens the main screens on the built-in sample recipes, fails if one stays empty or the app stops, and leaves pictures in
`.build/ui/<output>`. It taps nothing, and takes under a minute. Simulators are slow, so put new tests in the package and move the code they need to `App/Logic`.
`scripts/test_changed.sh [simulator]` runs what covers the changes since `main`.

GitHub Actions (`.github/workflows/pull-request.yml`) runs the package tests in one job, and a Release build (not optimised) with the Danish check in another,
on every pull request, drafts included. That takes about 8 minutes. The jobs use Intel Macs (`macos-26-intel`), because those started at
once, while jobs for the other free Macs waited up to 50 minutes. They only have Xcode 26, so Xcode 27, which the app is installed with, is
only tested here. Nothing on GitHub starts the app: run `smoke.sh` here before finishing, also on an iOS 26 simulator, the oldest
system it supports. On GitHub's Macs a simulator took 4 minutes to start and then often showed an empty screen. A job that gets no Mac within
15 minutes is cancelled ("The job was not acquired by Runner"); run it again with `gh run rerun <run> --failed`.
Docker doesn't run there, so `scripts/ci_server.sh` installs a fixed version of Mealie from source and seeds it, for the package's
`LiveTests`. Raise its `version` when the app should be tested with a newer Mealie.

The app is in English and Danish (string catalogs in `App/Resources` and MealieKit); run `scripts/check_strings.sh` after changing any text.

Launch argument `-preview` runs the app on built-in sample data without a server. `-offline` fails every request; `-slowSync`
deletes the stored images and delays requests, to watch synchronization progress.

More launch arguments (DEBUG only) open a place directly, which is the quickest way to a screenshot: `-screen <name>` (names in
`DebugLaunch.swift`); `-recipe <slug>` with `-cook <page>`, `-timers`, `-timer <seconds>` or `-ring` (`RecipeDebugLaunch.swift`);
`-resetCooking`; `-noPermission` skips the alarm and notification prompts (timers then only sound in the app); `-noAlarms`
behaves as if alarms were refused; `-AppleLanguages "(da)" -AppleLocale da_DK` for Danish.

The package's `LiveTests` are skipped unless `MEALIE_TEST_URL` is set, e.g. to the test server.

Pitfalls:

- Mealie leaves "last made" out of recipe lists and recipes. It is asked for per recipe when one is opened
  (`/api/households/self/recipes/{slug}`), so a missing value in a list doesn't mean "never made".
- `/api/users/self/favorites` only has the ratings of favorites; `/api/users/self/ratings` has all of both.
- An object that does something when it is created (`TimerCenter`) belongs in `MealieApp`, not in a view's `@State`. Built with Xcode 26,
  that makes and discards one on every re-render; Xcode 27 makes only one, which hides the mistake.
- Alarm permission can't be reset in a simulator (`simctl privacy` has no such service). To be asked again, remove the app:
  `xcrun simctl uninstall <id> dk.frankbille.mealie`.
- Read `AlarmManager.alarms` when deciding what is gone, not the value from `alarmUpdates`, which can predate the last
  alarm scheduled. A timer is only marked as having one after `schedule` returns.
- Calls to AlarmKit, notifications and `AVAudioSession` can wait for a system service. On the main thread at launch that keeps the
  screen empty for as long as the service is busy, so `SystemTimerAlerts` makes the first two on queues of their own. To check: freeze the service
  of your own simulator (`kill -STOP` on its `mobiletimerd` or `usernotificationsd`, later `kill -CONT`) and run `smoke.sh`.
- A `contextMenu` on a button with `glassEffect(.interactive())` around it never opens: the glass takes the long press.
  Put the glass inside the button's label.
- Remove the test server afterwards with `docker rm -f mealie-app-dev`. If it was already running, another session is probably
  using it: share it, and leave it running.
- Run one build at a time in a checkout. After one build, `smoke.sh` can run on two simulators at the same time.
- Xcode may rewrite the `.xcstrings` files when building. If only their formatting changed, that is harmless; commit it.
- After merging branches that both added files, run `xcodegen generate` rather than merging `project.pbxproj` by hand.

No automatic test covers these, so try them in a simulator when changing them: anything that is tapped or swiped, system alarms, the Live Activity and the Dynamic Island,
notifications, single sign-on in the browser, the share sheet, keyboard control on iPad, layout in landscape, and how the Danish text fits.
Not tested so far: the app's keyboard control on a real iPad.
