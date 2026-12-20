import 'dart:convert';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/device_notes.dart';
import 'package:hybridsocial/core/live.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/core/social.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/badges.dart';
import 'package:hybridsocial/ui/history_screen.dart';
import 'package:hybridsocial/ui/lists_screen.dart';
import 'package:hybridsocial/ui/post_screen.dart';
import 'package:hybridsocial/ui/profile_screen.dart';
import 'package:hybridsocial/ui/settings_screen.dart';
import 'package:hybridsocial/ui/timeline.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _post(String id, {String by = 'amal', String? text}) => {
      'id': id,
      'content': text ?? 'text of $id',
      'created_at': '2026-01-01T00:00:00Z',
      'visibility': 'public',
      'account': {'id': by, 'handle': by},
    };

class _App extends AppState {
  /// Method and path of each request, with what was sent.
  final sent = <(String, Map)>[];
  String text = 'before';

  @override
  late final Api api = Api('example.social', token: 't', client: MockClient((r) async {
    final p = r.url.path.replaceFirst('/api/v1/', '');
    sent.add(('${r.method} $p', r.body.isEmpty ? {} : jsonDecode(r.body) as Map));
    if (p == 'streaming/hashtag/linux') return http.Response('event: update\ndata: ${jsonEncode(_post('new'))}\n\n', 200);
    if (p == 'streaming/post/p1') {
      text = 'after';
      return http.Response('event: edit\ndata: {"id":"p1"}\n\n', 200);
    }
    final Object body = switch (p) {
      'accounts/amal' => {
          'id': 'amal',
          'handle': 'amal',
          'display_name': 'Amal',
          'is_verified': true,
          'badges': [
            {'type': 'admin', 'label': 'Admin'},
            {'type': 'verified_l1', 'label': 'Verified'},
            {'type': 'verified_l3', 'label': 'Verified Pro'},
          ],
        },
      'accounts/relationships' => [{'id': 'amal', 'following': true}],
      'timelines/tag/Linux' => [_post('old')],
      'timelines/list/l1' => [_post('first')],
      'lists/l1/accounts' => [{'id': 'amal', 'handle': 'amal'}],
      'statuses/p1' => _post('p1', text: text),
      'statuses/p1/context' => {'ancestors': [], 'descendants': []},
      'statuses/by_ids' => [_post('p1')],
      'pages/site/terms' => {'data': {'slug': 'terms', 'published': true, 'body_html': '<p>Be kind.</p>'}},
      'pages/site/privacy' => {'data': {'slug': 'privacy', 'published': false, 'body_html': ''}},
      _ => [],
    };
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  }));

  Iterable<Map> bodies(String request) => [for (final (r, b) in sent) if (r == request) b];
}

void main() {
  late _App app;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
  });

  Future<void> settle(WidgetTester t, [int times = 10]) async {
    for (var i = 0; i < times; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> open(WidgetTester t, Widget page) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(locale: const Locale('en'), supportedLocales: S.supported, localizationsDelegates: GlobalMaterialLocalizations.delegates, home: page),
    ));
    await settle(t);
  }

  Finder post(String text) => find.textContaining(text, findRichText: true);

  test('badges: each role once, the highest level only, and no second mark', () {
    Account who(List<String> types) => Account.fromJson({
          'id': 'a',
          'handle': 'a',
          'is_verified': true,
          'badges': [for (final x in types) {'type': x}],
        });
    final a = who(['owner', 'verified_l2', 'owner', 'verified_l1', 'bot']).shownBadges;
    expect([for (final b in a.badges) b.type], ['owner', 'bot', 'verified_l2']);
    expect(a.verified, isFalse);
    final b = who(['admin']).shownBadges;
    expect((b.badges.length, b.verified), (1, true));
    expect(AccountBadges.label(S('en'), const AccountBadge('admin', 'Admin of Gardeners')), contains('Gardeners'));
    expect(AccountBadges.label(S('ar'), const AccountBadge('admin', 'Admin')), 'مدير');
    expect(AccountBadges.label(S('en'), const AccountBadge('friend', 'Friend')), 'Friend');
  });

  testWidgets('a profile shows its badges, mutes for a time and hides boosts', (t) async {
    await open(t, const ProfileScreen(accountId: 'amal'));
    expect(find.byType(SvgPicture), findsNWidgets(2));
    expect(find.byTooltip('Admin'), findsOneWidget);
    expect(find.byTooltip('Verified Pro'), findsOneWidget);

    Future<void> choose(String text) async {
      await t.tap(find.byTooltip('More'));
      await settle(t);
      await t.tap(find.text(text));
      await settle(t);
    }

    await choose('Mute @amal');
    expect(app.bodies('POST accounts/amal/mute'), isEmpty);
    await t.tap(find.text('For 1 day'));
    await settle(t);
    final until = DateTime.parse('${app.bodies('POST accounts/amal/mute').single['expires_at']}');
    expect(until.difference(DateTime.now()).inMinutes, closeTo(24 * 60, 2));

    await t.pump(const Duration(seconds: 5)); // the "done" message goes
    await choose('Hide boosts by @amal');
    expect(app.bodies('POST accounts/amal/mute_boosts'), hasLength(1));
    await t.pump(const Duration(seconds: 5));
    await choose('Show boosts by @amal');
    expect(app.bodies('POST accounts/amal/unmute_boosts'), hasLength(1));
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('a new post with an open hashtag shows by itself', (t) async {
    await open(t, const TagScreen(tag: 'Linux'));
    expect(post('text of old'), findsWidgets);
    await settle(t, 30);
    expect(post('text of new'), findsWidgets);
    final asked = app.sent.length;
    // Nothing is asked for once the page is left.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));
    expect(app.sent.length, asked);
  });

  testWidgets("a list shows its members' new posts, and no one else's", (t) async {
    await open(t, const ListScreen(list: UserList(id: 'l1', name: 'Friends')));
    app.live
      ..emit(LiveEvent('update', _post('mine')))
      ..emit(LiveEvent('update', _post('other', by: 'badr')));
    await settle(t);
    expect(post('text of mine'), findsWidgets);
    expect(post('text of other'), findsNothing);
  });

  testWidgets('an open post changes when its author edits it', (t) async {
    await open(t, const PostScreen(postId: 'p1'));
    await settle(t);
    expect(post('after'), findsWidgets);
    expect(post('before'), findsNothing);
    expect((await SeenPosts.read(app.active!)).single.$1, 'p1');
  });

  testWidgets('the history shows a day and can be cleared', (t) async {
    final now = DateTime.now();
    SharedPreferences.setMockInitialValues({
      'seen:${app.active!.key}': jsonEncode([
        ['p1', now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch],
        ['gone', now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch],
        ['old', now.subtract(const Duration(hours: 30)).millisecondsSinceEpoch],
      ]),
    });
    await open(t, const HistoryPage());
    expect(app.bodies('POST statuses/by_ids').single['ids'], ['p1', 'gone']);
    expect(post('text of p1'), findsWidgets);
    expect(find.textContaining('1 posts could not be shown'), findsOneWidget);
    await t.tap(find.byTooltip('Clear history'));
    await settle(t);
    await t.tap(find.text('Clear history').last);
    await settle(t);
    expect(find.text('Nothing here yet.'), findsOneWidget);
    expect(await SeenPosts.read(app.active!), isEmpty);
  });

  test('a guest leaves no history', () async {
    final guest = Session(domain: 'example.social', token: '', accountId: '', handle: '');
    await SeenPosts.mark(guest, 'p1');
    expect(await SeenPosts.read(guest), isEmpty);
  });

  testWidgets("the server's own pages open in the app", (t) async {
    await open(t, const SitePageScreen(slug: 'terms'));
    expect(post('Be kind.'), findsWidgets);
    await t.pumpWidget(const SizedBox());
    await open(t, const SitePageScreen(slug: 'privacy'));
    expect(find.textContaining('not published'), findsOneWidget);
  });

  test('new posts say their language once one is chosen', () {
    expect(Api.postBody(content: 'x').containsKey('language'), isFalse);
    expect(Api.postBody(content: 'x', language: 'ar')['language'], 'ar');
    final caps = Capabilities.fromJson({'me': {'preferences': {'default_language': 'ar'}}});
    expect(caps.language, 'ar');
    expect(const Capabilities().language, isNull);
  });
}
