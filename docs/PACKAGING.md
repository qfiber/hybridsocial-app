# Packaging

Version is set in `pubspec.yaml` (`version: 0.1.0-alpha.1+1` → name `0.1.0-alpha.1`, build `1`).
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

**The key must belong to the project.** The Play Store ties the app ID
`com.qfiber.hybridsocial` to the first key used; losing it means a new app ID. Alpha test builds
are signed with a separate test key and say so in the release notes.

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
