# Mealie for iPhone and iPad

A native app for browsing and cooking from your own [Mealie](https://mealie.io) server. Works offline.

Available in English and Danish. Sharing a recipe sends a public Mealie link that opens without signing in.

## Install

1. Open `Mealie.xcodeproj` in Xcode and connect the device (iOS/iPadOS 26.1 or later, Developer Mode on).
2. Pick the device next to the Mealie scheme and press Run. The first time, trust the developer
   certificate on the device under Settings > General > VPN & Device Management.
3. Enter your server's address in the app and sign in.

With a free Apple developer account the app stops opening after 7 days; press Run again to renew it. Your recipes and sign-in are kept.

## Single sign-on

On Mealie servers with native sign-in support, add `dk.frankbille.mealie://oauth/callback` as a redirect URI for Mealie's client in your
identity provider. Otherwise use "Sign in on the web" under "Other ways to sign in", which needs no setup.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it works and how to test it.
