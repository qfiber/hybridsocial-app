<p align="center">
  <img src="assets/wordmark.png" alt="HybridSocial" width="360">
</p>

<p align="center">
  <b>The official HybridSocial app for Android, iOS and desktop.</b><br>
  One Flutter codebase · real push notifications · your server's own look.
</p>

<p align="center">
  <a href="README.ar.md">العربية</a> ·
  <a href="https://qfiber.github.io/hybridsocial-app/">Website</a> ·
  <a href="docs/ROADMAP.ar.md">Roadmap (Arabic)</a> ·
  <a href="https://github.com/qfiber/hybridsocial">Platform</a>
</p>

> **Status: 0.1.0-beta.** Usable for daily reading and posting, but expect rough edges.
> Please report bugs in [Issues](https://github.com/qfiber/hybridsocial-app/issues).
>
> **Download:** Android test builds (unstable, signed with the app's official key) are on the
> [releases page](https://github.com/qfiber/hybridsocial-app/releases). Most phones need the `arm64-v8a` APK.

## What it is

[HybridSocial](https://github.com/qfiber/hybridsocial) is a decentralized social platform
federated over ActivityPub. Anyone can run a server. This app works like Mastodon's:

1. **Pick a server** from the list, or type any server address.
2. **Sign in** on that server's own page (OAuth 2 + PKCE — the app never sees your password;
   2FA and passkeys keep working).
3. **The app takes on that server's visual identity**: colours, logo, dark-mode policy, corner
   radius and density, read from the server's published theme (`/api/v1/instance` → `theme`),
   the same tokens the web app uses. Switch accounts and the look switches too.

## Features (0.1)

| | |
|---|---|
| Server list | Built-in list + `servers.json` fetched from this repo (grows without a release), search, custom server, live server card in its own colours |
| Accounts | Several accounts on several servers, quick switch, tokens in the system keychain, automatic token refresh |
| Timelines | Home, Local, Federated, hashtags, bookmarks, infinite scroll, pull to refresh |
| Posts | Rich text, images/video, content warnings, sensitive media, quotes, threads |
| Actions | Reply, boost, the platform's 5 reactions (👍 ❤️ 😡 😢 😂), bookmark, delete, copy link |
| Compose | Text, up to 4 media with descriptions, content warning, visibility, character limit from the server |
| Streams | Vertical video feed: autoplay, sort, search, clips from the fediverse |
| Stories | Strip over Home, viewer with reactions and viewers, new stories for 8, 16 or 24 hours |
| Profiles | Header, bio, counts, follow/unfollow, "follows you" |
| Messages | Direct and group conversations, requests, replies, reactions, photos, files, voice messages, typing sign |
| Groups and pages | Discover, join or follow, post in them, and manage your own |
| Lists | Make lists of accounts and read their posts |
| Live updates | New posts, notifications and messages without refreshing |
| Settings | Profile, feed, notifications by kind, privacy, hashtags, blocks, content filters, importing follows, blocks and mutes |
| Search | People, hashtags, posts (remote accounts resolved) |
| Notifications | List in the app + **real system notifications** (see below) |
| Languages | Arabic (RTL) and English; follows the device or a choice in Settings |
| Desktop | GNU/Linux and Windows, with keyboard shortcuts and videos played in the app |

## Notifications

HybridSocial servers already send standard **Web Push** (VAPID, RFC 8291). The app uses it directly:

- **Android — UnifiedPush.** With a distributor installed (e.g. [ntfy](https://ntfy.sh)), the app
  registers an endpoint with `/api/v1/push/subscription` and notifications arrive instantly,
  without Google services and without any relay server.
- **Android — Google.** Without a distributor, the same Web Push goes through Google's services
  where the phone has them. Google can't read it, and the app contains no Google library.
- **Android — periodic check.** With neither, or by choice in the settings, WorkManager checks
  `/api/v1/notifications` about every 15 minutes.
- **Desktop.** While the app runs it checks every 2 minutes and shows system notifications.
- **iOS.** Needs APNs and a relay — see [docs/PUSH.md](docs/PUSH.md).

## Build

Requirements: Flutter stable (3.50+), Android SDK; for Linux desktop also
`clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev libmpv-dev`.

```bash
flutter pub get
flutter test
flutter run                      # on a connected device
flutter build apk --release      # Android (signing: android/key.properties)
flutter build linux --release    # Linux desktop
```

CI builds the Linux and Windows packages; iOS and macOS need their own machines and accounts. The steps are in
[docs/PACKAGING.md](docs/PACKAGING.md).

## Project layout

```
lib/core/      API client, models, OAuth, server list, branding, notifications
lib/state/     app state (accounts, active server, preferences)
lib/ui/        screens and widgets
lib/l10n/      Arabic and English texts
servers.json   server list (also fetched live from this repo)
site/          project website
```

## Adding your server to the list

Open a pull request adding your server to [`servers.json`](servers.json), or an issue with its
address. Only servers whose admins agree are listed. When the project's opt-in server directory
exists, the app will read it instead.

## Contributors

- [qfiber](https://github.com/qfiber)
- [SalehGNUTUX](https://github.com/SalehGNUTUX)

## License

[AGPL-3.0](LICENSE), like the platform.
