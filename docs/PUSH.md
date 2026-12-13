# Push notifications

## How it works today (0.1)

The server sends **Web Push** (VAPID, RFC 8291 `aes128gcm`) to any subscription stored through
`POST /api/v1/push/subscription` (`subscription.endpoint`, `subscription.keys.p256dh`,
`subscription.keys.auth`). The payload is JSON: `{title, body, tag, data}`.

| Platform | Path | Server change needed |
|---|---|---|
| Android with a UnifiedPush distributor (ntfy, NextPush, Sunup…) | distributor → app, decrypted by the UnifiedPush library | none |
| Android without a distributor | WorkManager polls `/api/v1/notifications` every ~15 min | none |
| Linux / Windows / macOS | timer polls every 2 min while the app runs | none |
| iOS | **not yet** — see below | relay |

Each account is registered as its own UnifiedPush *instance* (`accountId@domain`), so several
accounts on several servers each get their own endpoint. Signing out deletes the subscription
on the server (`DELETE /api/v1/push/subscription?endpoint=…`).

## For the maintainer: iOS (and optional FCM on Android)

Apple only delivers through APNs, so Web Push needs a small **relay**:

1. The app registers with APNs and gets a device token.
2. It subscribes on the server with an endpoint pointing at the relay, e.g.
   `https://push.hybridsocial.example/apns/<device-token>`, plus its own p256dh/auth keys.
3. The relay receives the encrypted Web Push, forwards it to APNs as a *mutable-content*
   notification, and a Notification Service Extension in the app decrypts it.

This is the design Mastodon's official app uses. What it needs from the project:

- an Apple Developer account, APNs key (`.p8`), Team ID, bundle ID `com.qfiber.hybridsocial`;
- the relay deployed on project infrastructure (it never sees plaintext);
- the Notification Service Extension target added in Xcode (needs a Mac).

The same relay can also forward to **FCM** for Android users who prefer Google delivery
(Firebase project + `google-services.json`). Until then iOS users get notifications only while
the app is open.
