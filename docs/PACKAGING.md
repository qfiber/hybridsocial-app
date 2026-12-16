# Packaging

Version is set in `pubspec.yaml` (`version: 0.1.0-beta.3+7` → name `0.1.0-beta.3`, build `7`).
Raise the build number (`+N`) on every store upload.

## Built and published from Linux (by the contributors)

| Target | Command | Output |
|---|---|---|
| Android APK | `flutter build apk --release --split-per-abi` | `build/app/outputs/flutter-apk/*.apk` |
| Android App Bundle (Play Store) | `flutter build appbundle --release` | `build/app/outputs/bundle/release/app-release.aab` |
| Linux | `flutter build linux --release` | `build/linux/x64/release/bundle/` (packed as tar.gz / AppImage) |

Android release signing reads `android/key.properties` (git-ignored):

```properties
storePassword=…
keyPassword=…
keyAlias=hybridsocial
storeFile=/absolute/path/to/hybridsocial-release.jks
```

**Every release is signed with the same key.** The key used since alpha.1 was adopted as the
official one on 2026-12-16 (RSA 4096, valid until 2054). Its file name, alias and certificate name
still say "test": changing the certificate would make a different signer. Android installs an
update only if its signer matches, so losing the key means a new app. It is kept outside the
repository, with backups.

Certificate SHA-256, to check an APK with `apksigner verify --print-certs`:

```
46:2E:3F:FA:8C:8C:69:CF:F4:2D:41:DC:16:02:36:81:5C:2E:ED:D3:0D:44:88:50:69:2C:C9:C5:B6:A0:36:8B
```

## Needs the maintainer (other machines / accounts)

| Target | Needs | Steps |
|---|---|---|
| iOS / App Store | Mac with Xcode, Apple Developer account | `open ios/Runner.xcworkspace` → set Team, bundle ID `com.qfiber.hybridsocial`, add URL scheme `com.qfiber.hybridsocial` (OAuth callback, already in Info.plist) → `flutter build ipa` |
| macOS | Mac with Xcode, Developer ID for notarization | enable *Outgoing connections* in both entitlements files, then `flutter build macos` and notarize |
| Windows | Windows 10/11 with Visual Studio (C++ workload) | `flutter build windows --release`; pack with MSIX (`dart run msix:create`) or Inno Setup |
| Play Store listing | Google Play developer account | upload the `.aab`, store texts in Arabic and English |
| F-Droid | none (free) | the app has no proprietary dependencies; open a request at fdroiddata |

### OAuth redirect URIs

The app registers itself on each server with:

- `com.qfiber.hybridsocial://oauth` — Android, iOS, macOS
- `http://localhost:43823/callback` — Linux, Windows (system browser comes back to a short-lived
  local server)

No server configuration is needed; the server accepts both forms.
