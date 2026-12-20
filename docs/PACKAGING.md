# Packaging

Version is set in `pubspec.yaml` (`version: 0.1.0-beta.6+10` → name `0.1.0-beta.6`, build `10`).
Raise the build number (`+N`) on every store upload.

## Built and published from Linux (by the contributors)

| Target | Command | Output |
|---|---|---|
| Android APK | from CI, see below (or `flutter build apk --release --split-per-abi`) | `build/dist/*.apk` |
| Android App Bundle (Play Store) | `flutter build appbundle --release` | `build/app/outputs/bundle/release/app-release.aab` |
| Linux | from CI, see below | `.deb` and AppImage |
| Windows | from CI, see below | installer and portable zip |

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

## Android

The **Android** workflow (`.github/workflows/android.yml`) builds the APKs on GitHub. The official
key isn't there and must not be: the APKs are signed afterwards, on the computer that has it.

```bash
git push origin main:android/<version>     # or: gh workflow run android.yml
gh run download <run id> -n android-unsigned -D /tmp/apks
packaging/android/sign.sh /tmp/apks        # signs, checks the certificate, writes build/dist/
```

## Linux and Windows

The **Desktop** workflow (`.github/workflows/desktop.yml`) builds both, starts each once to see that
it runs, and keeps the packages as the artifacts `linux` and `windows`:

```bash
gh workflow run desktop.yml --ref main
gh run download <run id> -n linux -n windows
```

By hand: `flutter build linux --release && packaging/linux/package.sh`, or on Windows
`flutter build windows --release; packaging/windows/package.ps1` (both write to `build/dist/`).

- **Release Linux packages come from CI only.** They are built in a Debian 12 container, and run on
  systems with the same glibc (2.36) or a newer one; built on a newer system they would leave
  older ones out.
- The AppImage brings libmpv and its libraries and takes GTK from the system. The .deb depends on
  Debian's packages.
- Recording voice messages on Linux runs `parecord` and `ffmpeg`, which the .deb recommends.
- The Windows packages are not signed: SmartScreen warns until they are, which takes a paid
  certificate.
- `linux/runner/CMakeLists.txt` links libgcc_s first, on purpose: Flutter's engine exports an
  unwinder of its own, and without this any C++ exception in a plugin ends the app.
- Two of the plugins' desktop parts are replaced by empty ones in `third_party/`; each says why.

## iOS

The **iOS** workflow (`.github/workflows/ios.yml`) builds `HybridSocial-<version>-ios-unsigned.ipa` on
GitHub's macOS machines, and starts the app once in a simulator:

```bash
gh run download <run id> -n ios-unsigned
```

**It has no signature, and an iPhone refuses to install it as it is.** Unlike Android, a key we make
ourselves is worth nothing there: iOS accepts only certificates that Apple issued.

- **To try it on one's own iPhone:** AltStore or Sideloadly sign the file with the person's own Apple
  account. With a free account it stops after 7 days and has to be signed again.
- **To publish it (TestFlight, App Store):** a paid Apple Developer account. It gives a distribution
  certificate, whose private key (`.p12`) is kept with a backup like the Android one, and a
  provisioning profile for `com.qfiber.hybridsocial`.

Push notifications don't arrive with the app closed until the relay in [PUSH.md](PUSH.md) exists.

## F-Droid

Store texts and the icon are in `fastlane/metadata/android/`, where F-Droid finds them, and a draft
recipe in `packaging/fdroid/`. Before asking for inclusion:

1. The `sqlite3` package downloads a compiled SQLite while building. F-Droid builds everything from
   source, so the recipe has to compile it (the package's `source: source` option).
2. Run the recipe with `fdroid build`, also to see that it can clone this repository, whose object
   IDs are SHA-256.
3. To keep one signer for both downloads, F-Droid must get the same APK byte for byte as the
   release (a reproducible build): same Flutter, JDK and build path. Without it F-Droid signs with
   its own key, and nobody can update from one to the other without removing the app.

The request itself needs a GitLab account and goes to fdroiddata.

## Needs the maintainer (other machines / accounts)

| Target | Needs | Steps |
|---|---|---|
| iOS / App Store | Mac with Xcode, Apple Developer account | `open ios/Runner.xcworkspace` → set Team, bundle ID `com.qfiber.hybridsocial`, add URL scheme `com.qfiber.hybridsocial` (OAuth callback, already in Info.plist) → `flutter build ipa` |
| macOS | Mac with Xcode, Developer ID for notarization | enable *Outgoing connections* in both entitlements files, then `flutter build macos` and notarize |
| Play Store listing | Google Play developer account | upload the `.aab`, store texts in Arabic and English |

### OAuth redirect URIs

The app registers itself on each server with:

- `com.qfiber.hybridsocial://oauth` — every system

No server configuration is needed. On Linux and Windows the app registers this scheme for the user
when signing in; the system then starts it a second time with the link, which is handed to the
waiting one over port 43823 on the loopback interface (`lib/core/desktop_sign_in.dart`). Don't go
back to an `http://localhost` address: the firewall in front of some servers answers 403 to any
sign-in link that has an `http(s)://` address in it.
