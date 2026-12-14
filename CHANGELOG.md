# Changelog

## 0.1.0-alpha.2 — 2026-12-14 (test build, unstable)

- Server look matches its web app: the web's "hybrid dark model" (brand colours lifted for
  dark, the designed dark surfaces, `dark_*` overrides win), the web's light defaults for
  unset tokens, font, gradient angle, and status colours (a boost now uses `color_success`).
- Post text takes the direction of its own words per paragraph (like `dir="auto"`), so
  Latin-script posts no longer show mirrored punctuation and hashtags in the Arabic UI.
- Long posts fold at ~10 lines with "show more", like the web.
- Feeds (home, local, federated) are kept in a local SQLite database: the app opens on the
  last timeline at the same scroll position; newer posts wait behind a "new posts" button.
  Feeds unused for 7 days are dropped; cleared on sign-out.
- Image cache: at most 7 days or 500 MB, whichever comes first.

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
