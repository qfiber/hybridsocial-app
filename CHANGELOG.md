# Changelog

## 0.1.0-alpha.1 — 2026-12-13 (test build, unstable)

First version of the official app (Flutter: Android, iOS, Linux, Windows, macOS).

- Server list (bundled + `servers.json` from this repo), search, custom server with a live
  server card drawn in that server's colours; warns for non-HybridSocial servers.
- Sign-in with OAuth 2 + PKCE on the server's own page; several accounts on several servers;
  tokens in the system keychain; refresh before the 60-day expiry and on 401.
- The whole app takes the server's published theme (colours, logo, dark-mode policy, radius,
  density); switching account switches the look.
- Home / Local / Federated timelines, hashtags, bookmarks, threads, profiles, search.
- Reply, boost, the 7 platform reactions, bookmark, delete, copy link; compose with up to 4
  media + descriptions, content warning, visibility, server character limit.
- Notifications list; system notifications through UnifiedPush (Web Push, no Google, no
  relay), WorkManager check every ~15 min without a distributor, 2-min check on desktop.
- Arabic (RTL) and English; settings as tiles (accounts, appearance, notifications,
  bookmarks, server, about).
