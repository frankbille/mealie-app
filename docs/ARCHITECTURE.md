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

## Development

Test server: `docker run -d --name mealie-app-dev -p 127.0.0.1:9925:9000 -e BASE_URL=http://localhost:9925 ghcr.io/mealie-recipes/mealie:latest`,
then `python3 scripts/seed_dev_server.py` (`--step-images` only adds the recipe with pictures in its steps). Login `changeme@example.com` / `MyPassword`.

Single sign-on: run `python3 scripts/mock_oidc.py` and recreate the container with `-e OIDC_AUTH_ENABLED=true -e OIDC_SIGNUP_ENABLED=true
-e OIDC_CONFIGURATION_URL=http://host.docker.internal:9555/.well-known/openid-configuration -e OIDC_CLIENT_ID=mealie -e OIDC_CLIENT_SECRET=secret
-e OIDC_PROVIDER_NAME=TestID`. Without it the single sign-on tests are skipped.

Tests: `swift test` in `Packages/MealieKit`; `scripts/bt.sh <simulator>` then `scripts/ui_test.sh <simulator> <output> [Class[/test]]`
for the UI, with screenshots in `.build/ui/<output>`.

The app is in English and Danish (string catalogs in `App/Resources` and MealieKit); run `scripts/check_strings.sh` after changing any text.

Launch argument `-preview` runs the app on built-in sample data without a server. `-offline` fails every request; `-slowSync`
deletes the stored images and delays requests, to watch synchronization progress.
