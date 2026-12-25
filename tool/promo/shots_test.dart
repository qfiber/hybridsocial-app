// Screenshots of the app for the promotional video, drawn with its real fonts
// and sample content. Not part of the test suite: run by .github/workflows/promo.yml
//   flutter test tool/promo/shots_test.dart --dart-define=SHOTS=build/promo/shots
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/groups_screen.dart';
import 'package:hybridsocial/ui/home_shell.dart';
import 'package:hybridsocial/ui/messages_screen.dart';
import 'package:hybridsocial/ui/notifications_screen.dart';
import 'package:hybridsocial/ui/profile_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _out = String.fromEnvironment('SHOTS', defaultValue: 'build/promo/shots');
final _now = DateTime.now().toUtc();
String _ago(int minutes) => _now.subtract(Duration(minutes: minutes)).toIso8601String();

/// Sample people and posts, in each language.
class _Words {
  final Map<String, String> names;
  final List<(String, String, int, List<(String, int)>, int, int)> posts; // author, text, minutes ago, reactions, replies, boosts
  final List<(String, String)> chat; // from, text
  final String group, groupAbout, bio;
  const _Words(this.names, this.posts, this.chat, this.group, this.groupAbout, this.bio);
}

const _ar = _Words(
  {'salma': 'سلمى العلوي', 'youssef': 'يوسف بنعلي', 'linux': 'مجتمع لينكس العربي', 'nour': 'نور الهدى', 'me': 'صالح'},
  [
    ('salma', '<p>صباح الخير من الرباط ☀️ أول يوم في العطلة… من يقترح عليّ كتابًا جميلًا؟ 📚</p><p><a href="#">#قراءة</a> <a href="#">#كتب</a></p>', 4, [('love', 31), ('like', 18), ('care', 6)], 12, 4),
    ('linux', '<p>صدر الإصدار الجديد من توزيعتنا المفضلة 🐧 أسرع، وأخفّ، ويدعم العربية من أول تشغيل.</p><p>ما الميزة التي كنتم تنتظرونها؟</p><p><a href="#">#لينكس</a> <a href="#">#برمجيات_حرة</a></p>', 26, [('wow', 42), ('like', 27), ('love', 9)], 23, 17),
    ('youssef', '<p>رحلة الأمس إلى جبال الأطلس 🏔️ الطريق طويل لكن المنظر يستحق كل خطوة.</p>', 58, [('love', 64), ('wow', 12)], 9, 6),
    ('nour', '<p>تجربة التطبيق الجديد على الحاسوب وعلى الهاتف معًا 💜 كل شيء متزامن.</p>', 95, [('like', 15), ('lol', 3)], 4, 1),
  ],
  [('nour', 'مرحبًا! هل وصلتك صور الرحلة؟ 😊'), ('me', 'نعم، رائعة جدًا! أرسل لك رسالة صوتية الآن 🎙️'), ('nour', 'بانتظارها 💜'), ('me', 'سنلتقي يوم السبت إن شاء الله')],
  'محبّو القراءة', 'نتبادل الكتب والاقتراحات كل أسبوع',
  'مطوّر برمجيات حرة 🐧 أكتب عن لينكس والتقنية بالعربية',
);

const _en = _Words(
  {'salma': 'Salma Alaoui', 'youssef': 'Youssef Benali', 'linux': 'Linux Community', 'nour': 'Nour', 'me': 'Saleh'},
  [
    ('salma', '<p>Good morning from Rabat ☀️ First day of the holidays… any good book to recommend? 📚</p><p><a href="#">#reading</a> <a href="#">#books</a></p>', 4, [('love', 31), ('like', 18), ('care', 6)], 12, 4),
    ('linux', '<p>The new release of our favourite distribution is out 🐧 Faster, lighter, and right-to-left ready from the first boot.</p><p>Which feature were you waiting for?</p><p><a href="#">#linux</a> <a href="#">#FreeSoftware</a></p>', 26, [('wow', 42), ('like', 27), ('love', 9)], 23, 17),
    ('youssef', '<p>Yesterday\'s trip to the Atlas mountains 🏔️ A long road, but the view was worth every step.</p>', 58, [('love', 64), ('wow', 12)], 9, 6),
    ('nour', '<p>Trying the new app on my computer and my phone at once 💜 Everything stays in sync.</p>', 95, [('like', 15), ('lol', 3)], 4, 1),
  ],
  [('nour', 'Hi! Did you get the trip photos? 😊'), ('me', 'Yes, they\'re great! Sending you a voice message now 🎙️'), ('nour', 'Can\'t wait 💜'), ('me', 'See you on Saturday')],
  'Book Lovers', 'We swap books and ideas every week',
  'Free software developer 🐧 Writing about Linux and tech',
);

Map<String, dynamic> _who(_Words w, String id) => {
      'id': id, 'handle': id == 'linux' ? 'linux_ar' : id, 'display_name': w.names[id], 'bio': id == 'me' ? w.bio : '',
      'followers_count': 1280, 'following_count': 312, 'statuses_count': 486, 'created_at': '2025-03-01T00:00:00Z',
    };

Map<String, dynamic> _postJson(_Words w, int i) {
  final p = w.posts[i];
  return {
    'id': 'p$i', 'content_html': p.$2, 'visibility': 'public', 'created_at': _ago(p.$3), 'account': _who(w, p.$1),
    'reactions': [for (final r in p.$4) {'name': r.$1, 'count': r.$2}],
    'reaction_count': p.$4.fold<int>(0, (a, r) => a + r.$2), 'replies_count': p.$5, 'reblogs_count': p.$6,
  };
}

class _App extends AppState {
  final _Words w;
  _App(this.w) {
    active = Session(domain: 'bassam.social', token: 't', accountId: 'me', handle: 'saleh');
    caps = const Capabilities(voice: true);
  }

  Object? _answer(http.Request r) {
    final p = r.url.path.replaceFirst('/api/v1/', '');
    final posts = [for (var i = 0; i < w.posts.length; i++) _postJson(w, i)];
    final conversation = {
      'id': 'c1', 'type': 'direct', 'accepted': true, 'created_by_id': 'nour', 'encryption_status': 'at_rest', 'unread_count': 0, 'updated_at': _ago(2),
      'participants': [for (final x in ['me', 'nour']) {..._who(w, x), 'id': 'row-$x', 'identity_id': x}],
      'last_message': {'content': w.chat.last.$2, 'sender_id': 'me', 'created_at': _ago(2)},
    };
    final group = {'id': 'g1', 'name': w.group, 'description': w.groupAbout, 'visibility': 'public', 'join_policy': 'open', 'member_count': 248, 'is_member': true, 'role': 'member', 'created_at': '2025-03-01T00:00:00Z'};
    return switch (p) {
      'auth/me' => {..._who(w, 'me'), 'preferences': {}},
      'accounts/me' => _who(w, 'me'),
      'accounts/me/statuses' => posts.reversed.toList(),
      'timelines/home' || 'timelines/public' || 'timelines/group/g1' => posts,
      'conversations' => [conversation],
      'conversations/c1' => conversation,
      'conversations/c1/messages' => [
          for (var i = w.chat.length - 1; i >= 0; i--)
            {'id': 'm$i', 'conversation_id': 'c1', 'content': w.chat[i].$2, 'sender': _who(w, w.chat[i].$1), 'media_attachments': [], 'reactions': i == 0 ? [{'emoji': 'love', 'count': 1, 'accounts': [{'id': 'me'}]}] : [], 'delivery_status': w.chat[i].$1 == 'me' ? 'read' : null, 'created_at': _ago(12 - i * 3)},
        ],
      'groups' => [group],
      'groups/g1' => group,
      'notifications' => [
          for (final (i, kind) in const ['reaction', 'follow', 'mention', 'boost', 'reply'].indexed)
            {'id': 'n$i', 'type': kind, 'created_at': _ago(3 + i * 9), 'account': _who(w, const ['salma', 'youssef', 'nour', 'linux', 'salma'][i]), if (kind != 'follow') 'status': _postJson(w, 3), if (kind == 'reaction') 'reaction': 'love'},
        ],
      'stories' => {'groups': []},
      _ => [],
    };
  }

  @override
  Api get api => Api('bassam.social', token: 't', client: MockClient((r) async => http.Response.bytes(utf8.encode(jsonEncode(_answer(r))), 200)));
}

Future<void> _fonts() async {
  Future<void> load(String family, Future<ByteData> data) async => (FontLoader(family)..addFont(data)).load();
  await load('Manrope', rootBundle.load('assets/fonts/Manrope.ttf'));
  await load('Rubik', rootBundle.load('assets/fonts/Rubik.ttf'));
  await load('packages/material_symbols_icons/MaterialSymbolsOutlined', rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsOutlined.ttf'));
  await load('packages/material_symbols_icons/MaterialSymbolsRounded', rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf'));
  try {
    await load('MaterialIcons', rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  } catch (_) {}
  for (final f in ['/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf']) {
    if (File(f).existsSync()) await load('Noto Color Emoji', Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
}

void main() {
  final key = GlobalKey();

  Future<void> shoot(WidgetTester t, String name, Widget page, {required _Words w, required String lang, Size size = const Size(390, 844), Future<void> Function()? then}) async {
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'theme_pref': 'dark'});
    final app = _App(w);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: RepaintBoundary(
        key: key,
        // The app's own theme (fonts, colours), dark like the video.
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: app.branding.dark(), themeMode: ThemeMode.dark, locale: Locale(lang), supportedLocales: S.supported, localizationsDelegates: GlobalMaterialLocalizations.delegates, home: page),
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    if (then != null) {
      await then();
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }
    t.takeException();
    await t.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$_out/$lang-$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(png!.buffer.asUint8List());
    });
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 12));
  }

  setUpAll(_fonts);

  for (final (lang, w) in [('ar', _ar), ('en', _en)]) {
    testWidgets('$lang: home', (t) => shoot(t, 'home', const HomeShell(), w: w, lang: lang));
    testWidgets('$lang: reactions', (t) => shoot(t, 'reactions', const HomeShell(), w: w, lang: lang, then: () async {
          final semantics = t.ensureSemantics();
          await t.pump();
          final like = find.bySemanticsLabel(S(lang)('like'));
          if (like.evaluate().isNotEmpty) {
            final gesture = await t.startGesture(t.getCenter(like.first));
            await t.pump(const Duration(milliseconds: 700));
            for (var i = 0; i < 6; i++) {
              await t.pump(const Duration(milliseconds: 100));
            }
            // Held, so the dial stays open for the picture.
            addTearDown(gesture.up);
          }
          semantics.dispose();
        }));
    testWidgets('$lang: chat', (t) => shoot(t, 'chat', const ChatScreen(id: 'c1'), w: w, lang: lang));
    testWidgets('$lang: inbox', (t) => shoot(t, 'inbox', const MessagesScreen(), w: w, lang: lang));
    testWidgets('$lang: group', (t) => shoot(t, 'group', const GroupScreen(id: 'g1'), w: w, lang: lang));
    testWidgets('$lang: profile', (t) => shoot(t, 'profile', const ProfileScreen(accountId: 'me'), w: w, lang: lang));
    testWidgets('$lang: notifications', (t) => shoot(t, 'notifications', const NotificationsScreen(), w: w, lang: lang));
    testWidgets('$lang: desktop', (t) => shoot(t, 'desktop', const HomeShell(), w: w, lang: lang, size: const Size(1280, 800)));
  }
}
