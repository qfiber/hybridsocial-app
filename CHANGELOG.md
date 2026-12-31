# Changelog

## 0.1.0-beta.21 — 2026-12-31

- Android: instant notifications through Google's services, on phones without a UnifiedPush app such as ntfy. Google
  can't read them. The settings choose between Google, UnifiedPush and the check every 15 minutes. Accounts already
  signed in stay as they are until you choose.
- Import accounts: a page in the settings follows, blocks or mutes the accounts of a CSV file exported from another
  server, after telling how many it holds.
- Android: a notification you had already seen no longer comes back when the app is closed and opened again, and new
  ones no longer wait for the app to be opened after it was closed with the back button.

## 0.1.0-beta.20 — 2026-12-28

- When a moderator marks your post as sensitive, the notification says so and opens the reason, with a way to appeal.
- A notification when a moderator decides on your appeal; it opens their answer.
- GNU/Linux: signing in through the browser works again; since the app keeps to one window, it never got the answer.
- GNU/Linux: the window is no longer black when it comes back from the tray on Wayland.
- GNU/Linux: quitting from the tray no longer crashes with the NVIDIA driver.

## 0.1.0-beta.19 — 2026-12-26

- The server's rules: a page in the settings shows them, in the app's language where the server has a translation.
  Every account accepts them once on each device before Home opens, those already signed in too; declining signs out.
- The new HybridSocial logo: the app's icon on every system, the welcome screen, the About page and the website.
- Android: the system's navigation bar has the colour of the app above it, light or dark, instead of black.
- Text fields follow what is written in them: Arabic, Hebrew and Persian start from the right, other languages from the
  left, whatever the app's language. Only the message box did so before.
- The settings are always shown as the list; the choice between four looks is gone.
- "Check for updates" and "Check now" in the About page.

## 0.1.0-beta.18 — 2026-12-25

- Five reactions, as on the website: 👍 ❤️ 😡 😢 😂. 🤯 and 🥰 are gone, and the server shows those already left as 👍.
  The premium ones still come from the server. The reaction tray on a computer now puts five to a row.

## 0.1.0-beta.17 — 2026-12-25

- On a computer, an icon in the tray by the clock: a click shows or hides the window, and its menu has "Show or
  hide" and "Quit". On GNU/Linux it is a StatusNotifierItem (KDE Plasma, Xfce, Cinnamon, MATE, Budgie, LXQt, and
  GNOME with the AppIndicator extension), or the older XEmbed tray where a panel has only that; on Windows it sits in
  the notification area. A setting, "When the window is closed", chooses between hiding the app there (the
  default), minimizing it to the taskbar and quitting; where the desktop has no tray, closing minimizes instead.
- One window: starting the app again from the menu brings back the window already open, also from the tray,
  instead of opening a second one (GNU/Linux and Windows). A clicked notification brings the window forward too.
- Pictures can be saved: the full-screen viewer has a download button, for pictures, videos and sounds alike.
- Thirteen languages to choose from in the settings, as on the website: Arabic and English in full, and Hebrew,
  Spanish, French, German, Japanese, Chinese, Korean, Portuguese, Russian, Persian and Turkish showing English
  until their translations come from the website (tool/l10n/import_web.dart brings them in). Hebrew and Persian run
  right to left. A device language the app doesn't offer now opens it in English rather than Arabic.
- Streams on a computer: some clips showed small in the middle of their frame, because the player told a 9:16 clip
  as nearly square at the start. The frame now takes the picture's own size, and the server's when it knows it.
- The reaction tray on a computer puts seven to a row: the seven reactions alone on the first, premium ones under
  them. Reactions are drawn from the colour emoji font by name, so a plain system font can't draw them in black and
  white.

## 0.1.0-beta.16 — 2026-12-25

- Voice messages: a long press on the microphone button now also offers "Send voice messages as soon as recording
  stops", off by default. When on, stopping a recording sends it straight away, without listening to it first (offline,
  it waits in the outbox). The same switch is in the settings, beside noise reduction, and is saved on this device.
  The long press works on every system now, not only on Android.
- GNU/Linux: accounts stay signed in. The keyring plugin kept every key in one entry and rewrote it whole on each
  save; a read that came back empty (its schema name pointed at freed memory) then wiped the accounts, so the app
  asked to sign in through the browser at every start. The app now keeps each key in its own keyring entry through
  libsecret, and brings over what the old entry still holds. One more sign-in may be needed after updating.
- On a computer, closing the window minimizes the app to the taskbar, where it keeps running and notifying; its
  taskbar button brings it back and minimizes it again. A setting ("Closing the window minimizes it to the
  taskbar", in the posting and reading settings) makes closing quit instead.
- Emoji are drawn from the system's colour emoji font on GNU/Linux and Windows; some (❤ 😂 😢 😡) came from a plain
  font in black and white.

## 0.1.0-beta.15 — 2026-12-24

Accessibility, checked on every main screen in both languages:
- Buttons are at least 48 points for a finger: the reaction, comment, boost and share buttons under a post, the
  feed tabs, the settings style chooser and the button that changes the profile picture.
- A screen reader names every button: the voice message button, and a post's author picture, which now says the
  author's name instead of an initial and stands in for the name beside it.
- At the largest text size nothing spills out: a button at the end of a row wraps its words, the inbox shrinks
  the time and unread count, page invitations put their buttons under each other, and "Mark all as read" becomes
  its icon, which says the words to a long press.

## 0.1.0-beta.14 — 2026-12-24

- Pages: who runs a page can pin, edit and delete the page's posts from the post menu, as on the website. The
  pin row says where it pins: "Pin on <page>", "Pin in <group>".
- A profile's Posts tab shows its boosts too, as the website does since server 2026.12.
- **Updates from inside the app** (About page), for the copies not from a store: stable and test versions, each
  with its own switch, both on until the first stable version, when the app offers to keep only stable ones.
  A download that breaks off goes on from where it stopped. A file is installed only if its SHA-256 matches the
  release's SHA256SUMS.txt; on Android also only the same app, signed with the same key, and newer, after
  Android asks. GNU/Linux: the AppImage replaces itself, a .deb goes through the package manager after the
  password. Windows: the installer runs quietly and starts the app again; the portable copy gets the file.
- On a computer: resting the mouse on the like button opens a row of reactions to click, as on the website;
  a long press still opens the dial. Pictures and files can be dragged onto the composer or the message
  box, or pasted into them with Ctrl+V (⌘V), such as a screenshot.

## 0.1.0-beta.13 — 2026-12-22

New, with the server's version 2026.12:
- Writing @الكل or @everyone notifies all your followers on the server, when it allows it: typing "@"
  offers it. Its notification has its own switch, and is listed under mentions.
- A new message can be notified by push, without its text, with its own switch in the settings.
  Tapping it opens the conversation; a notification about a page opens the page.
- Push notifications are worded in the app's language, not the server's English.
- Story tiles show a dash for each story, in the brand's colour until seen and grey after, and a
  video story's still instead of its author's picture. One's own tile says "Your story".

## 0.1.0-beta.12 — 2026-12-20 (test build, unstable)

New:
- An upload shows how far it is, in percent and megabytes, and can be cancelled. The composer tells
  the largest picture and video your account may send.
- Pictures, videos and sounds can be looked at or played before they are sent, also while they are
  uploading. Posts can carry sound files, where the account allows it.
- Each message you send shows whether it was sent (one tick), has arrived (two) or was read (two in
  color), not only the last one.
- Android: pictures and videos above that limit are made smaller instead of being refused, and videos
  in other formats (HEVC, MKV, AVI…) are converted to MP4, which plays everywhere.
- Voice messages and other sounds show their waveform on GNU/Linux, Windows, iPhone and Mac too. An
  iPhone or Mac can't read what most browsers record (WebM), and keeps the plain line for those.

Fixed:
- Videos were held to the limit for pictures, because the app didn't tell the server what they are.
- A failed upload says why. A slow one is no longer given up on after five minutes.
- Mac: the app asks to use the microphone, which it needs to record a voice message.

## 0.1.0-beta.11 — 2026-12-20 (test build, unstable)

New:
- Moderation status, in Settings: what moderators removed, why, and how long until it is deleted for
  good. Each can be appealed, and shows how the appeal went. Its notification opens this page.
- Verification, in Settings: ask for a verified badge, by review or with vouches, and follow the
  request. The answer's notification has its own text and opens this page.
- A profile's menu can vouch for who someone is, and a profile with vouches shows how many.
- A page's owner and admins can give it a logo, a cover and a colour, which its page then shows.
- The server's staff can see deleted groups and pages and restore them.

## 0.1.0-beta.10 — 2026-12-20 (test build, unstable)

New:
- Muting asks for how long: an hour, a day, 7 or 30 days, or until you unmute. A profile's menu can
  hide that person's boosts and keep their own posts.
- Profiles and posts show the website's badges: the account's role and its level of verification.
- An open hashtag or group shows new posts by itself, a list those of the members you follow, and an
  open post its author's edits.
- History, in Settings: the posts you opened, reacted to or answered in the last 24 hours. Kept on
  this device only, and can be cleared.
- The server's about, terms and privacy pages open in the app, from Server information.
- A posting language can be chosen in Appearance, as on the website.

Fixed:
- iPhone: the app opens at once, and asks to send notifications only after signing in.

## 0.1.0-beta.9 — 2026-12-19 (test build, unstable)

New:
- Images in a post can be reacted to and commented on one by one, in the viewer. A comment about one
  image says which, and opens it.
- Comments complete @names and #hashtags as you type, like posts. "@" alone offers the people you
  follow, and each suggestion shows the picture and name.
- Explore shows the trending hashtags, people to follow and new members above the trending posts.
- A profile shows which of its followers you follow.
- A new account is offered a picture, a name, a bio and people to follow. It can be skipped, and
  shows once, on the app or the website.
- Streams: what lies over a clip fades away after 3 seconds of playing, and stays away from one clip
  to the next. A tap or the mouse brings it back, without pausing the clip. A paused clip keeps it.
  The time under the ring is always among it.
- Holding a video, or the right mouse button on it, opens a volume slider, in posts and in Streams.
  The level is kept for both, on this device.
- Streams can move on to the next clip by itself when one ends. Off until its button is tapped, and
  kept on this device.

Improved:
- The tabs of a profile and of a group stay at the top while scrolling, also from one tab to the next.

Fixed:
- Messages, notifications and the other sections no longer stay in the tab they were opened from:
  Home, Explore and Streams show their own page again, and going back returns to the tab before.

## 0.1.0-beta.8 — 2026-12-19 (test build, unstable)

New:
- Profiles: tap the followers or following count to see the list, which keeps loading as you scroll.
- A tapped system notification opens the post, conversation, group or profile it is about, in the
  account it belongs to, also when the app was closed.
- Links to profiles, mentions, groups and pages open in the app, remote profiles included.
- Android: HybridSocial is in the share menu. Shared text, links, photos and videos open a new post,
  from the account you choose; a link to a profile or post opens it.
- Search shows groups.
- The server team's announcements show above Home, and a dismissed one stays dismissed.
- Videos in posts have a bar with play and pause, the time, a seek bar and a mute button, above
  the phone's own buttons (a volume slider too on computers).

Improved:
- Noise reduction for voice messages records through the phone's processing for calls, which also
  takes out echo and keeps the voice at an even level.

## 0.1.0-beta.7 — 2026-12-18 (test build, unstable)

New:
- Noise reduction for voice messages on Android, on by default: hold the microphone button or open
  the display settings to turn it off. It uses the phone's own, where there is one.
- A comment written in the comments sheet without a connection is kept and sent later, as posts
  already were.

Fixed:
- Opening the notifications marks them as read and clears the count at once, as on the website.
  The count no longer counts what arrives while they are open, and a failed "mark all as read" says so.
- A video that can't load without a connection says so and offers to try again, instead of opening
  the browser. The same goes for voice messages and Streams.
- Network errors are in the app's language instead of "Failed host lookup".

## 0.1.0-beta.6 — 2026-12-17 (test build, unstable)

New:
- Without a connection: posts, replies, messages, reactions, boosts, bookmarks and follows are
  kept on the device and sent when the connection returns. On Android that also happens in the
  background. What the server refuses stays, with its reason, to change, send or delete.
- Recent conversations and the latest notifications can be read without a connection. The copies
  are encrypted, and signing out deletes them.
- The composer saves as you write and offers to continue if the app was closed.
- Voice messages and audio posts show a waveform, with a tap or a drag to seek, and a recording
  can be heard before it is sent. Platforms other than Android show a flat line for now.
- Settings has links to the website's account and security pages.

Faster:
- The feed reopens at the post that was being read and keeps its cards when new posts arrive.
- Fewer requests at launch, smaller images in memory, and less work in the background.

Fixed:
- A lost connection no longer signs the account out.
- Only web and mail links open outside the app, and unencrypted pushes are dropped.
- Signing out clears cached images and posts, and Android no longer backs up the app's data.
- Images inside text follow the "load remote media" setting.
- Linux: cached images and voice recordings are in a folder only the user can read.
- Windows: a current libmpv.

## 0.1.0-beta.5 — 2026-12-16 (test build, unstable)

New:
- Looking around a server before signing up happens inside the app: its public feeds, Streams,
  profiles and search. Whatever takes an account asks to sign in or sign up, and leaving goes
  back to where you were. Other Mastodon-compatible servers still open on the web.
- Wide videos, in Streams and opened from posts: a button turns them across the phone, also when
  its rotation is locked, and another turns back. The video goes on without loading again.
- Explore: the Shared tab, with the posts people of the server boosted, where the server has it.

Fixed:
- Desktop, Streams: the mouse wheel turns one clip at a time and no longer stops between two,
  also from the empty margins.
- Linux: sign-in links could go to the installed package instead of the AppImage in use.
- A server's card could cut off a long error.

## 0.1.0-beta.4 — 2026-12-16 (test build, unstable)

Phase 5, platforms: the first desktop builds.
- GNU/Linux: a .deb (Debian 12, Ubuntu 24.04 and newer) and an AppImage for other distributions.
- Windows 10 and 11, 64-bit: an installer that needs no administrator, and a portable zip. They
  are not signed, so Windows warns before the first start.
- Videos, stories and voice messages play inside the app on both, through libmpv.
- Keyboard: F5 or Ctrl+R for what is new, Ctrl+N to write, Esc to go back, up and down between
  clips, M for their sound, left and right between pictures and stories. The mouse's back button
  works, lists can be dragged with the mouse, and the wheel scrolls from the empty margins too.
- Signing in opens the browser and comes back to the app through its own link, as on phones.
- Accounts are kept in the system keyring. A Linux system without one gets a file that only its
  user can read, after saying so; a locked keyring can be unlocked and tried again.

New:
- Before signing up, a server's card has a link to look around its public posts on the web.
- Local feed: several posts in a row by one person are folded after the first ones, with a button
  to show the rest, as on the web. How many stay is the server's setting.

Changed:
- Settings: quieter cards and icons, in a style you pick at the top of the page: the server's
  colour (the default), a list that describes each section, simple, or coloured (one soft colour
  for each group).
- Settings › Appearance: mode and language are both at the top, folded, each showing the current
  choice. Opening one folds the other.

Fixed:
- Linux: the app ended at once where there was no keyring, or where unlocking it was refused.
- The counter in the media viewer read "2 / 1" for the first of two in Arabic.

## 0.1.0-beta.3 — 2026-12-16 (test build, unstable)

Phase 4 of matching the web app: the sections that still opened the website.
- Messages: conversations and groups, message requests, replies, six reactions, photos, files,
  voice messages, the typing sign, and new messages as they arrive. Chat from a profile or a
  post opens here now.
- Groups: yours and others to discover, a group's posts, media, members and details, joining or
  asking to join, posting in it, and running it (details, roles, restrictions, join requests,
  invites, screening, reports).
- Pages: all pages, following one, posting in its name, its managers and invites, and invitations
  to manage one.
- Lists: make, rename and delete them, choose their members, and read their posts.
- Live updates: new posts come in by themselves, with a "new posts" bar if you are further down
  the feed; notifications and message counts too. The connection closes in the background.
- Settings: edit the profile (pictures, fields), feed preferences, a choice of in-app, push and
  email for each kind of notification, privacy, followed and muted hashtags, blocked and muted
  accounts and servers, content filters, and follow requests.
- Content filters hide a post or cover it with a warning. Whole-word matching works in Arabic.
- The app asks for the microphone only when you record a voice message. A recording or file that
  fails to upload is kept, with a button to try again.

Admin, payments, developer tools, and account security still open the website.

Signing: the key the test builds have used since alpha.1 is now the app's official key. This
version installs over the earlier ones, and later versions will install over it.

## 0.1.0-beta.2 — 2026-12-15 (test build, unstable)

The first public beta; beta.1 was a build for trying out Streams only.

Phase 3 of matching the web app (media):
- Streams is now in the app: one vertical clip to a screen, starting by itself and muted as on
  the web, with the sound choice kept for every clip. The ring around the sound button shows the
  progress and seeks. Trending / Newest / Oldest, search, clips of every shape, and clips from
  the fediverse. React, comment, boost and the ⋯ menu are on the clip; its text opens from the bar.
- Autoplay follows your account's preference on the web, and changes it.
- A clip pauses when you leave the tab or open a page over it, and the screen stays on only
  while one plays. Views are counted as on the web.
- Stories: a strip of tiles over the Home feed, yours first, with a ring on those not seen yet.
  Pictures stay for five seconds and videos for their length; tap the sides to go on or back,
  hold to keep one still. React with six emojis; on your own, see who viewed it or delete it.
- New story: a photo or video from the phone, a caption, and 8, 16 or 24 hours.

Fixed:
- Switching accounts kept showing the previous account's pages and posts; it now starts afresh.
- Settings › Appearance: the names of the modes were broken in the middle of words.
- The comment count on a post that started a conversation counts all of it, not only the
  direct replies (the server's `thread_reply_count`).
- Opening a reply shows the replies under it at every depth, and what it answers in order,
  from the original post down. The page opens at the reply itself; scroll up for the rest.
- A bar on a reply's page leads straight back to the original post; Back from there leaves
  the conversation instead of going through every reply opened on the way.

## 0.1.0-alpha.5 — 2026-12-15 (test build, unstable)

Phase 2b of matching the web app:
- Replies under a post are nested with connector lines, with "show more replies" below the
  fifth level, or a flat list, oldest first, as your Replies preference on the web says. The
  same in the comments sheet. Sending a reply from a post's page shows it at once.
- Premium reactions: on a second arc of the reaction dial when your tier allows them, and
  drawn properly (emoji or image) wherever reactions show.
- ⋯ menu: share to a group, download video, chat with the author (opens the web for now),
  and "not interested", which hides the post on this device. Translate shows only if the
  server has translation on.
- Drafts and Scheduled are now pages in the app: resume a draft with its media, poll, group
  and the post it answers; change a scheduled post's text or time; delete either. A draft is
  deleted once published.
- Hashtag page: follow and mute the hashtag.

Fixed:
- Arabic (and other non-Latin) hashtag pages asked the server for the wrong tag.
- Photos without text were refused, and videos posted from the app did not reach Streams.
- "Edit" was missing from your own posts on servers with no edit deadline.

## 0.1.0-alpha.4 — 2026-12-14 (test build, unstable)

Phase 2 of matching the web app (interactions):
- Long-press like opens the web's radial reaction dial: slide to an emoji and lift.
- Tapping the reactions summary lists who reacted, by type.
- The full ⋯ menu as on the web: display on original instance, quote, share, copy link,
  bookmark, mute conversation notifications, translate, pin, edit, edit history, delete;
  for others' posts mention, mute, block, block domain and report (category, details,
  forward to their server, block too).
- Polls in posts: vote with a 5-second undo, results with bars, voters list.
- Comments open in a bottom sheet with a reply box, as on the web; replies locked shown.
- Notifications as on the web: tabs All / Mentions / Replies / Follows / Reactions, rows with
  a coloured type badge (or the reaction's emoji), post snippet or thumbnail, unread dot;
  opening one marks it read.
- Profile as on the web: banner, round avatar over it, follow / message / ⋯ (mute, block,
  report), location, join date, profile fields, compact counts; tabs Posts (pinned first) /
  Replies / Media, and Direct / Reactions on your own profile.
- Composer rebuilt after the web's: your avatar beside the text, @ and # suggestions, media
  with ALT text dialog and upload on pick, polls (2 up to your tier's limit, duration,
  multiple choice), schedule and self-delete when your tier allows them, emoji picker with
  the server's own emojis, MD and NSFW toggles, visibility menu, save draft, character count
  from your tier, and a "discard this post?" check on close. Polls are sent as the server
  expects (`post_type: poll`).
- Smoother scrolling: "show more" is decided while laying out, so a post no longer changes
  height after it appears (the feed jumped when scrolling back up); link-preview images
  have a fixed height; images and avatars are decoded at the size shown; posts are
  prepared a screen ahead.
- Profile: Posts shows your posts only (no replies); Replies shows only replies.
- Profile: a Boosts tab. Boosts and Replies use the server's `only_boosts` / `only_replies`
  filters (qfiber/hybridsocial, pending review); on an older server Replies falls back to
  filtering on the device and Boosts says the server needs updating.
- Boosts in Home now show the boosted post and who boosted it: the native API's
  `{type: "boost", account, post}` entries were not understood before.
- The bottom bar stays when opening a post, profile, hashtag, notifications or settings, as
  on the web: each tab keeps its own pages, tapping the open tab goes back to its first page,
  and Back steps back inside the tab, then to Home. The composer and the media viewer still
  take the whole screen; the bar hides while the keyboard is open.

## 0.1.0-alpha.3 — 2026-12-14 (test build, unstable)

Phase 1 of matching the web app (look and layout, from the web's source):
- Shell as on the web: top bar with the server logo, search, bell (unread badge) and avatar
  menu (light/dark/system, profile, settings, account switcher, add account, sign out);
  icons-only bottom bar Home / Explore / "+" / Streams / More, with the More sheet.
  Sections not in the app yet (messages, lists, groups, pages, scheduled, drafts, streams)
  open on the website for now.
- The web's fonts (Manrope, Rubik for Arabic), round avatars, its icons (Material Symbols
  and the web's own SVG line icons), cards with radius 14 in the web's colours.
- Post card rebuilt to the web's layout: avatar at the start corner, pinned / trending
  reason / follow chip, edited and last-reply markers, group/page chip, reply-to line,
  hashtags as chips (trailing ones removed from the text), link previews and YouTube
  posters, NSFW cover, media grid rules, reactions summary, actions in the web's order.
- Feeds: Home tabs Latest / For You / Top; Explore tabs Local / Global / Trending
  (Global now uses `/timelines/global`, as the web).
- Fixes: undo boost/bookmark/reaction (DELETE), reactions sent as `type`, endless list
  spinner, video and audio play in the app.
- Notifications: reactions, replies and boosts were missing (the server sends their post
  as a preview without its author) and the list kept loading; the logo sits at the start.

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
