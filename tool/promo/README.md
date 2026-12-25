# Promotional video

`.github/workflows/promo.yml` makes the video in Arabic and English, on GitHub:

1. `shots_test.dart` draws screenshots of the real screens (home, chat, inbox, group, profile, notifications,
   the reaction dial and the computer layout) with the app's fonts and theme and sample content in each language.
2. `promo.html` lays out the scenes; `render.mjs` films it frame by frame in Chrome (30 fps, 1920×1080),
   adds generated music (a soft pad and bass) and encodes MP4 with ffmpeg.

Run it from the Actions tab (Promo video → Run workflow), or it runs on a pull request that changes this folder.
The videos are in the run's `promo-video` artifact, the screenshots in `promo-shots`.

To change the words, edit `T` in `promo.html`; the sample posts and messages are `_ar` and `_en` in `shots_test.dart`.
