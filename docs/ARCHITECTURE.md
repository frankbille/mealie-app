# Architecture

Native SwiftUI app (iOS/iPadOS 26+, Swift 6) for browsing and cooking from a self-hosted Mealie server.

- `Packages/MealieKit`: everything except UI. Networking, sign-in, SQLite (GRDB), sync, photos. Tested on macOS with `swift test`.
- `App/`: SwiftUI only. Talks to `AppSession` and `RecipeStore`, never to the network or database.
- `project.yml`: source of truth for `Mealie.xcodeproj`. Run `xcodegen generate` after adding files.

## Principles

1. **Local first.** Every screen renders from local data, synchronously when possible. The network only refreshes storage. No spinner on a recipe that has been synced.
2. **Sync** lists all summaries, compares `updatedAt`, fetches only changed details, deletes what disappeared. Never deletes on a partial or failed listing.
3. **Sign in once.** Every method ends in a long-lived API token in the Keychain. A 401 never destroys local data.
4. Library summaries live in memory; details, search (FTS5) and photos live on disk.

## Development

Test server: `docker run -d --name mealie-app-dev -p 127.0.0.1:9925:9000 -e BASE_URL=http://localhost:9925 ghcr.io/mealie-recipes/mealie:latest`,
then `python3 scripts/seed_dev_server.py`. Login `changeme@example.com` / `MyPassword`.

Launch argument `-preview` runs the app on built-in sample data without a server.
