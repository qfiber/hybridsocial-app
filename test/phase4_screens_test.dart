import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_test/flutter_test.dart' as ft show group;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/feed_db.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/filters.dart';
import 'package:hybridsocial/core/live.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/core/outbox.dart';
import 'package:hybridsocial/core/social.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/import_screen.dart';
import 'package:hybridsocial/ui/explore_screen.dart';
import 'package:hybridsocial/ui/home_shell.dart';
import 'package:hybridsocial/ui/account_settings.dart';
import 'package:hybridsocial/ui/compose_screen.dart';
import 'package:hybridsocial/ui/group_manage.dart';
import 'package:hybridsocial/ui/groups_screen.dart';
import 'package:hybridsocial/ui/lists_screen.dart';
import 'package:hybridsocial/ui/media_viewer.dart';
import 'package:hybridsocial/ui/messages_screen.dart';
import 'package:hybridsocial/ui/post_actions.dart';
import 'package:hybridsocial/ui/pages_screen.dart';
import 'package:hybridsocial/ui/settings_screen.dart';
import 'package:hybridsocial/ui/notifications_screen.dart';
import 'package:hybridsocial/ui/timeline.dart';
import 'package:hybridsocial/ui/waiting_screen.dart';
import 'package:hybridsocial/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _at = '2026-01-01T10:00:00Z';
Map<String, dynamic> _who(String id) => {'id': id, 'handle': id, 'display_name': 'Name of $id', 'bio': ''};
Map<String, dynamic> _message(String id, String from, String text) =>
    {'id': id, 'conversation_id': 'c1', 'content': text, 'sender': _who(from), 'media_attachments': [], 'reactions': [], 'delivery_status': from == 'me' ? 'sent' : null, 'created_at': _at};
Map<String, dynamic> _postJson(String id, String text) => {'id': id, 'content_html': '<p>$text</p>', 'visibility': 'public', 'created_at': _at, 'account': _who('amal')};
Map<String, dynamic> _conversation({bool accepted = true}) => {
      'id': 'c1', 'type': 'direct', 'accepted': accepted, 'created_by_id': 'amal', 'encryption_status': 'at_rest', 'unread_count': 1, 'updated_at': _at,
      'participants': [for (final x in ['me', 'amal']) {..._who(x), 'id': 'row-$x', 'identity_id': x}],
      'last_message': {'content': 'hello', 'sender_id': 'amal', 'created_at': _at},
    };
final _group = {
  'id': 'g1', 'name': 'A group with quite a long name to wrap', 'description': 'About it', 'visibility': 'public', 'join_policy': 'screening', 'federation_mode': 'local_only',
  'member_count': 3, 'is_member': true, 'role': 'owner', 'created_at': _at,
};
final _page = {
  'id': 'p1', 'handle': 'news', 'display_name': 'News', 'bio': 'All of it', 'followers_count': 4, 'is_following': false, 'viewer_role': 'owner', 'organization': {'owner_id': 'me', 'website': 'news.example', 'category': 'Media'}, 'created_at': _at,
};

class _App extends AppState {
  final sent = <http.Request>[];
  bool accepted = true, offline = false;
  _App() {
    active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
    caps = const Capabilities(voice: true);
  }

  Object? _answer(http.Request r) {
    final p = r.url.path.replaceFirst('/api/v1/', '');
    if (offline) throw const SocketException('Failed host lookup');
    if (r.method != 'GET') {
      if (p == 'conversations/c1/messages') return _message('m9', 'me', '${(jsonDecode(r.body) as Map)['content']}');
      if (p.endsWith('/reactions')) return {'reactions': [{'emoji': 'love', 'count': 1, 'accounts': [{'id': 'me'}]}]};
      return {};
    }
    return switch (p) {
      'auth/me' => {..._who('me'), 'profile_fields': [{'name': 'Site', 'value': 'x'}], 'limits': {'profile_fields': 4}, 'is_locked': true, 'allow_group_invites': 'anyone', 'preferences': {}, 'roles': ['admin']},
      'instance/info' => {'notification_digest_enabled': true},
      'notification_preferences' => {'follow': {'email': true, 'push': true, 'in_app': true}, 'moderation_queue': {'email': true, 'push': false, 'in_app': false}},
      'dm_preferences' => {'allow_dms_from': 'followers', 'allow_group_dms': true},
      'accounts/filters' => [{'id': 'f1', 'phrase': 'spoiler', 'action': 'warn', 'whole_word': true, 'context': ['home', 'public']}, {'id': 'f2', 'phrase': '#muted', 'action': 'hide', 'whole_word': true, 'context': ['home']}],
      'accounts/followed_tags' => [{'name': 'linux'}],
      'accounts/domain_blocks' => [{'domain': 'bad.example'}],
      'accounts/follow_requests' => [{'id': 'r1', 'account': _who('amal')}],
      'notifications' => [{'id': 'n1', 'type': 'follow', 'created_at': _at, 'account': _who('amal')}],
      'lists' => [{'id': 'l1', 'name': 'Friends', 'member_count': 2}],
      'lists/l1/accounts' => {'data': [_who('amal')]},
      'conversations' => [_conversation(accepted: accepted)],
      'conversations/c1' => _conversation(accepted: accepted),
      'conversations/c1/messages' => [_message('m2', 'me', 'my answer'), _message('m1', 'amal', 'hello')],
      'groups' => [_group],
      'groups/g1' => _group,
      'groups/g1/members' => [for (final (i, r) in const ['owner', 'member'].indexed) {'id': 'gm$i', 'role': r, 'account': _who(i == 0 ? 'me' : 'amal'), 'restrictions': i == 0 ? [] : ['post']}],
      'groups/g1/screening' => {'questions': [{'text': 'Why?'}], 'min_account_age_days': 2, 'require_profile_image': false},
      'pages' => [_page],
      'pages/p1' => _page,
      'pages/p1/roles' => [{'id': 'owner:me', 'role': 'owner', 'identity': _who('me')}, {'id': 'x', 'role': 'editor', 'identity': _who('amal')}],
      'pages/invites' => [{'id': 'i1', 'page_id': 'p1', 'status': 'pending', 'inviter': _who('amal')}],
      'timelines/group/g1' || 'pages/p1/statuses' || 'timelines/list/l1' => [_postJson('1', 'a post with a spoiler'), _postJson('2', 'a plain post')],
      _ => [],
    };
  }

  @override
  Api get api => Api('example.social', token: 't', client: MockClient((r) async {
        sent.add(r);
        return http.Response.bytes(utf8.encode(jsonEncode(_answer(r))), 200);
      }));
  Iterable<String> did(String method) => sent.where((r) => r.method == method).map((r) => r.url.path.replaceFirst('/api/v1/', ''));
}

/// `group` is a sample group in these tests.
void feedTests(void Function() body) => ft.group('the feed', body);

void main() {
  late _App app;

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> open(WidgetTester t, Widget page, {String lang = 'en'}) async {
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(locale: Locale(lang), supportedLocales: S.supported, localizationsDelegates: GlobalMaterialLocalizations.delegates, home: page),
    ));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 12));
  }

  setUp(() => app = _App());

  final group = Group.fromJson(_group);
  final pages = <String, (Widget, String)>{
    'profile': (const ProfileEditPage(), 'Display name'),
    'notifications': (const NotificationPrefsPage(), 'In-app'),
    'privacy': (const PrivacyPage(), 'Lock account'),
    'tags': (const TagsPage(), '#linux'),
    'blocks': (const BlocksPage(), 'You have not blocked anyone.'),
    'requests': (const FollowRequestsPage(), 'Name of amal'),
    'filters': (const FiltersPage(), 'spoiler'),
    'filter': (const FilterEditPage(), 'Whole word'),
    'settings': (const SettingsScreen(), 'Import accounts'),
    'import': (const ImportPage(), 'exported from another server'),
    'account on the website': (const AccountOnWebPage(), 'website of example.social'),
    'lists': (const ListsScreen(), 'Friends'),
    'list members': (const ListMembersScreen(id: 'l1'), 'Name of amal'),
    'inbox': (const MessagesScreen(), 'Name of amal'),
    'new message': (const NewMessageScreen(), 'New message'),
    'chat': (const ChatScreen(id: 'c1'), 'my answer'),
    'groups': (const GroupsScreen(), 'My groups'),
    'group': (const GroupScreen(id: 'g1'), 'Manage'),
    'new group': (const GroupCreateScreen(), 'Create'),
    'manage group': (GroupManageScreen(group: group), 'Join requests'),
    'pages': (const PagesScreen(), 'News'),
    'page': (const SocialPageScreen(id: 'p1'), 'Post as the page'),
    'new page': (const PageFormScreen(), 'Handle'),
    'manage page': (PageManageScreen(page: SocialPage.fromJson(_page)), 'Managers'),
  };
  for (final e in pages.entries) {
    testWidgets('${e.key} opens on a phone, in both languages', (t) async {
      await open(t, e.value.$1);
      expect(find.textContaining(e.value.$2), findsWidgets);
      expect(t.takeException(), isNull);
      await close(t);
      await open(t, e.value.$1, lang: 'ar');
      expect(t.takeException(), isNull);
      expect(find.textContaining('settings.'), findsNothing, reason: 'a text without a translation');
      expect(find.textContaining('dm.'), findsNothing);
      await close(t);
    });
  }

  // Accessibility (roadmap phase 6): what a screen reader needs, fingers'
  // room, contrast, and the largest text sizes.
  final reachable = <String, Widget>{
    for (final e in pages.entries) e.key: e.value.$1,
    'compose': const ComposeScreen(),
    'notifications page': const NotificationsScreen(),
    'about': const AboutPage(),
  };
  for (final e in reachable.entries) {
    testWidgets('${e.key}: every button has a name a screen reader can say', (t) async {
      final semantics = t.ensureSemantics();
      await open(t, e.value);
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
      await close(t);
    });
    testWidgets('${e.key}: buttons are big enough for a finger', (t) async {
      final semantics = t.ensureSemantics();
      await open(t, e.value);
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      semantics.dispose();
      await close(t);
    });
    testWidgets('${e.key}: text stands out from its background', (t) async {
      final semantics = t.ensureSemantics();
      await open(t, e.value);
      await expectLater(t, meetsGuideline(textContrastGuideline));
      semantics.dispose();
      await close(t);
    });
    for (final lang in ['en', 'ar']) {
      testWidgets('${e.key}: fits with the largest text ($lang)', (t) async {
        t.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        // The whole report, with the widget at fault, not only the first line.
        final errors = <FlutterErrorDetails>[];
        final report = FlutterError.onError;
        FlutterError.onError = errors.add;
        await open(t, e.value, lang: lang);
        FlutterError.onError = report;
        expect(errors.map((x) => '${x.exception}\n${x.informationCollector?.call().join('\n')}'), isEmpty);
        await close(t);
      });
    }
  }

  testWidgets('a chat: sending, live messages, typing, reactions', (t) async {
    await open(t, const ChatScreen(id: 'c1'));
    expect(app.did('POST'), contains('conversations/c1/read'));
    await t.enterText(find.byType(TextField), 'new one');
    await t.pump();
    await t.tap(find.byTooltip('Send message'));
    await settle(t);
    expect(find.text('new one'), findsOneWidget);
    expect(app.did('POST'), containsAll(['conversations/c1/typing', 'conversations/c1/messages']));

    // The same message again over the stream changes nothing.
    app.live.emit(LiveEvent('chat.new_message', _message('m9', 'me', 'new one')));
    app.live.emit(LiveEvent('chat.typing', const {'conversation_id': 'c1', 'identity_id': 'amal'}));
    await settle(t);
    expect(find.text('new one'), findsOneWidget);
    expect(find.text('Name of amal is typing…'), findsOneWidget);
    app.live.emit(LiveEvent('chat.new_message', _message('m10', 'amal', 'live one')));
    app.live.emit(LiveEvent('chat.new_message', {..._message('x', 'amal', 'elsewhere'), 'conversation_id': 'other'}));
    await settle(t);
    expect(find.text('live one'), findsOneWidget);
    expect(find.text('elsewhere'), findsNothing);
    expect(find.textContaining('typing'), findsNothing);

    // One tick, two, then two in color: on every message of one's own.
    Iterable<String> ticks() => t.widgetList<DeliveryTicks>(find.byType(DeliveryTicks)).map((w) => w.state);
    final mine = ticks().length;
    expect(mine, greaterThan(1));
    expect(ticks().toSet(), {'sent'});
    app.live.emit(LiveEvent('chat.delivered', const {'conversation_id': 'c1', 'message_id': 'm9', 'status': 'delivered'}));
    await settle(t);
    expect(ticks().where((s) => s == 'delivered').length, 1);
    app.live.emit(LiveEvent('chat.read', const {'conversation_id': 'c1', 'identity_id': 'me'}));
    await settle(t);
    expect(ticks(), isNot(contains('read')), reason: 'reading it oneself says nothing about the other');
    app.live.emit(LiveEvent('chat.read', const {'conversation_id': 'c1', 'identity_id': 'amal'}));
    await settle(t);
    expect(ticks(), List.filled(mine, 'read'));

    await t.longPress(find.text('live one'));
    await settle(t);
    await t.tap(find.text('Reply'));
    await settle(t);
    expect(find.text('Replying to Name of amal'), findsOneWidget);
    await close(t);
  });

  testWidgets('without a connection a message and a post wait, and can be changed', (t) async {
    final dir = Directory.systemTemp.createTempSync('outbox');
    Outbox.openAt(dir);
    final account = app.active!.key;
    await open(t, const ChatScreen(id: 'c1'));
    app.offline = true;
    await t.enterText(find.byType(TextField), 'later');
    await t.pump();
    await t.tap(find.byTooltip('Send message'));
    await settle(t);
    expect(find.text('later'), findsOneWidget);
    expect(find.text('Waiting for a connection'), findsOneWidget);
    expect(Outbox.items(account).single.data, {'conversation': 'c1', 'content': 'later'});
    await t.tap(find.text('later'));
    await settle(t);
    expect(find.text('Send now'), findsOneWidget);
    await close(t);

    await open(t, ComposeScreen(initialText: 'a post', replyTo: Post.fromJson(_postJson('p9', 'first'))));
    await t.enterText(find.byType(TextField).first, 'a post');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Reply').evaluate().isEmpty ? find.byType(FilledButton).last : find.widgetWithText(FilledButton, 'Reply'));
    await settle(t);
    final post = Outbox.items(account).last;
    expect((post.kind, post.text, post.thread, post.data['parent_id']), ('post', 'a post', 'post:p9', 'p9'));
    await close(t);

    await open(t, const WaitingScreen());
    expect(find.text('a post'), findsOneWidget);
    await close(t);

    // Changed and sent: the one that waited is replaced.
    app.offline = false;
    await open(t, ComposeScreen.forWaiting(post));
    expect(find.text('a post'), findsOneWidget);
    await t.tap(find.byType(FilledButton).last);
    await settle(t);
    expect(app.did('POST'), contains('statuses'));
    expect(Outbox.items(account).map((i) => i.text), ['later']);
    await close(t);
    Outbox.clearAccount(account);
    dir.deleteSync(recursive: true);
  });

  testWidgets('a comment without a connection waits under its post, then is sent', (t) async {
    final dir = Directory.systemTemp.createTempSync('outbox');
    Outbox.openAt(dir);
    final account = app.active!.key;
    final post = Post.fromJson(_postJson('p9', 'first'));
    await open(t, Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => showCommentsSheet(c, post), child: const Text('comments')))));
    app.offline = true;
    await t.tap(find.text('comments'));
    await settle(t);
    expect(find.textContaining('Check your connection'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'nice');
    await t.pump();
    await t.tap(find.byTooltip('Reply'));
    await settle(t);
    expect(find.textContaining('Failed host lookup'), findsNothing);
    expect(find.text('Waiting for a connection'), findsOneWidget);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    final kept = Outbox.items(account).single;
    expect((kept.kind, kept.text, kept.thread, kept.data['parent_id']), ('post', 'nice', 'post:p9', 'p9'));
    // Sent from elsewhere: it leaves the list and the replies load again.
    app.offline = false;
    app.sent.clear();
    Outbox.remove(kept.id);
    await settle(t);
    expect(find.text('Waiting for a connection'), findsNothing);
    expect(app.did('GET').any((p) => p.contains('p9')), isTrue);
    await close(t);
    dir.deleteSync(recursive: true);
  });

  testWidgets('a video without a connection says so, and offers the browser only when there is one', (t) async {
    final was = Player.reachable;
    addTearDown(() => Player.reachable = was);
    for (final there in [false, true]) {
      Player.reachable = (_) async => there;
      await open(t, Scaffold(body: Player(key: ValueKey(there), url: 'https://example.social/a.mp4')));
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('No connection'), there ? findsNothing : findsOneWidget);
      expect(find.text('Open in browser'), there ? findsOneWidget : findsNothing);
      await t.tap(find.text('Retry'));
      await settle(t);
      expect(find.text('Retry'), findsOneWidget);
      await close(t);
    }
  });

  testWidgets('opening the notifications marks them as read, as on the website', (t) async {
    var seen = 0;
    await open(t, NotificationsScreen(onSeen: () => seen++));
    expect(app.did('POST'), contains('notifications/clear'));
    expect(seen, 1);
    await t.tap(find.text('Mark all as read'));
    await settle(t);
    expect(seen, 2);
    await close(t);
    expect(seen, 3); // and once more on leaving, for what came meanwhile
  });

  testWidgets('messages and notifications open without a connection', (t) async {
    final dir = Directory.systemTemp.createTempSync('outbox');
    Outbox.openAt(dir);
    final screens = <(Widget, String)>[
      (const MessagesScreen(), 'hello'),
      (const ChatScreen(id: 'c1'), 'my answer'),
      (const NotificationsScreen(), 'Name of amal'),
    ];
    for (final offline in [false, true]) {
      app.offline = offline;
      for (final (page, text) in screens) {
        await open(t, Column(children: [Expanded(child: page), const Material(child: OfflineStrip('example.social'))]));
        expect(find.textContaining(text), findsWidgets, reason: '$page, offline: $offline');
        expect(find.textContaining("Can't reach the server"), offline ? findsOneWidget : findsNothing);
        await close(t);
      }
    }
    Api.unreachable.value = const {};
    dir.deleteSync(recursive: true);
  });

  testWidgets('what is being written is kept, until it is sent or discarded', (t) async {
    final dir = Directory.systemTemp.createTempSync('outbox');
    Outbox.openAt(dir);
    final account = app.active!.key;
    await open(t, const ChatScreen(id: 'c1'));
    await t.enterText(find.byType(TextField), 'half a message');
    await close(t);
    await open(t, const ChatScreen(id: 'c1'));
    expect(find.text('half a message'), findsOneWidget);
    await t.tap(find.byTooltip('Send message'));
    await settle(t);
    expect(Outbox.chatDraft(account, 'chat:c1'), '');
    await close(t);

    await open(t, const ComposeScreen());
    await t.enterText(find.byType(TextField).first, 'half a post');
    await t.pump(const Duration(seconds: 2));
    final left = Outbox.items(account).single;
    expect((left.text, left.why), ('half a post', 'editing'));
    await close(t); // the app is closed

    await open(t, ComposeScreen.forWaiting(left));
    await t.enterText(find.byType(TextField).first, 'a whole post');
    await t.pump(const Duration(seconds: 2));
    expect(Outbox.items(account).single.text, 'a whole post');
    await t.tap(find.byType(FilledButton).last);
    await settle(t);
    expect(app.did('POST').last, 'statuses');
    expect(Outbox.items(account), isEmpty);
    await close(t);
    dir.deleteSync(recursive: true);
  });

  testWidgets('a message request isn\'t marked as read, and asks', (t) async {
    app.accepted = false;
    await open(t, const ChatScreen(id: 'c1'));
    expect(app.did('POST'), isEmpty);
    expect(find.byType(TextField), findsNothing);
    await t.tap(find.text('Accept'));
    await settle(t);
    expect(app.did('POST'), contains('conversations/c1/accept'));
    await close(t);
  });

  testWidgets('the profile is saved with its fields', (t) async {
    await open(t, const ProfileEditPage());
    await t.enterText(find.widgetWithText(TextField, 'Display name'), 'New name');
    await t.pump();
    await t.tap(find.text('Save profile'));
    await settle(t);
    final body = jsonDecode(app.sent.lastWhere((r) => r.method == 'PATCH').body) as Map;
    expect(body['display_name'], 'New name');
    expect(body['profile_fields'], [{'name': 'Site', 'value': 'x'}]);
    expect(find.text('All changes saved'), findsOneWidget);
    await close(t);
  });

  testWidgets('a filtered post is covered, or gone', (t) async {
    app.filters = [ContentFilter(phrase: 'spoiler')];
    await open(t, Scaffold(body: PostList(place: 'home', load: (m) => app.api.listTimeline('l1', maxId: m))));
    expect(find.text('Filtered: spoiler'), findsOneWidget);
    expect(find.textContaining('a plain post', findRichText: true), findsWidgets);
    await t.tap(find.text('Show anyway'));
    await settle(t);
    expect(find.textContaining('with a spoiler', findRichText: true), findsWidgets);
    await close(t);
    app.filters = [ContentFilter(phrase: 'spoiler', hide: true)];
    await open(t, Scaffold(body: PostList(place: 'home', load: (m) => app.api.listTimeline('l1', maxId: m))));
    expect(find.textContaining('spoiler', findRichText: true), findsNothing);
    await close(t);
    // A profile or the bookmarks: no place, no filter.
    await open(t, Scaffold(body: PostList(load: (m) => app.api.listTimeline('l1', maxId: m))));
    expect(find.textContaining('with a spoiler', findRichText: true), findsWidgets);
    await close(t);
  });

  testWidgets('live posts go on top, or wait for a reader further down', (t) async {
    final key = GlobalKey<PagedListState<Post>>();
    await open(t, Scaffold(body: PostList(listKey: key, load: (m) async => ResultPage([for (var i = 0; i < 12; i++) Post.fromJson(_postJson('p$i', 'number $i'))], null))));
    key.currentState!.addLive(Post.fromJson(_postJson('new1', 'first live')));
    key.currentState!.addLive(Post.fromJson(_postJson('new1', 'first live')));
    await settle(t);
    expect(find.textContaining('first live', findRichText: true), findsWidgets);
    expect(find.textContaining('New posts'), findsNothing);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await settle(t);
    key.currentState!.addLive(Post.fromJson(_postJson('new2', 'second live')));
    key.currentState!.addLive(Post.fromJson(_postJson('new3', 'third live')));
    await settle(t);
    expect(find.textContaining('(2)'), findsOneWidget);
    key.currentState!.removeLive('new3');
    await settle(t);
    await t.tap(find.textContaining('(1)'));
    await settle(t);
    expect(find.textContaining('second live', findRichText: true), findsWidgets);
    await close(t);
  });

  testWidgets('the app asks once at launch, only for what shows, and not in the background', (t) async {
    await open(t, const HomeShell());
    final asked = [for (final r in app.sent) r.url.path.replaceFirst('/api/v1/', '')];
    expect(asked.where((p) => p == 'conversations'), hasLength(1));
    expect(asked.where((p) => p.startsWith('timelines/')), hasLength(1), reason: '$asked');
    expect(find.byType(ExploreView, skipOffstage: false), findsNothing);

    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.pump(const Duration(seconds: 1));
    app.sent.clear();
    await t.pump(const Duration(minutes: 11));
    expect(app.sent, isEmpty);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(t);
    final again = [for (final r in app.sent) r.url.path.replaceFirst('/api/v1/', '')];
    expect(again, contains('conversations'));
    await close(t);
  });

  feedTests(() {
    late Directory dir;
    final built = <String>{};
    final made = <String>[];
    setUp(() {
      dir = Directory.systemTemp.createTempSync('feed');
      FeedDb.openAt('${dir.path}/f.sqlite');
      built.clear();
      made.clear();
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Post row(String id) => Post.fromJson(_postJson(id, 'number $id'));
    double height(String id) => 80.0 + id.hashCode % 5 * 40;
    Widget feed(GlobalKey<PagedListState<Post>> key, {Widget? header}) => Scaffold(
          body: PagedList<Post>(
            key: key,
            idOf: PostList.idOf,
            header: header,
            load: (m) async {
              final from = m == null ? 200 : int.parse(m) - 1;
              return ResultPage([for (var i = from; i > from - 40; i--) row('$i')], '${from - 39}');
            },
            store: FeedStore(key: 'a|home', encode: (p) => (p.id, p.toCache()!), decode: Post.fromJson, idOf: PostList.idOf),
            itemBuilder: (_, p, _) {
              built.add(p.id);
              return _Row(p.id, height(p.id), made.add);
            },
          ),
        );
    String onTop(WidgetTester t) {
      for (final e in find.byType(_Row).evaluate()) {
        final r = t.getRect(find.byWidget(e.widget));
        if (r.top <= 0 && r.bottom > 0) return '${(e.widget as _Row).id} ${r.top.round()}';
      }
      return 'header';
    }

    testWidgets('opens where it was left without building what is above', (t) async {
      for (final header in [null, const SizedBox(height: 130)]) {
        await open(t, feed(GlobalKey(), header: header));
        for (var i = 0; i < 6; i++) {
          await t.drag(find.byType(CustomScrollView), const Offset(0, -1500));
          await settle(t);
        }
        await t.pump(const Duration(seconds: 1));
        final at = onTop(t);
        expect(at, isNot('header'));
        await close(t);

        built.clear();
        final key = GlobalKey<PagedListState<Post>>();
        await open(t, feed(key, header: header));
        expect(onTop(t), at);
        expect(built, isNot(contains('200')));
        expect(built.length, lessThan(45));

        // Up to the very top, by hand, and the header is there.
        for (var i = 0; i < 12; i++) {
          await t.drag(find.byType(CustomScrollView), const Offset(0, 1500));
          await settle(t);
        }
        expect(built, contains('200'));
        expect(t.getRect(find.byWidgetPredicate((w) => w is _Row && w.id == '200')).top, header == null ? 0 : 130);
        key.currentState!.addLive(row('201'));
        await settle(t);
        expect(t.getRect(find.byWidgetPredicate((w) => w is _Row && w.id == '201')).top, header == null ? 0 : 130);
        await close(t);
        FeedDb.clearAccount('a');
      }
    });

    testWidgets('keeps its place when rows go, and its cards when others come', (t) async {
      final key = GlobalKey<PagedListState<Post>>();
      await open(t, feed(key));
      made.clear();
      key.currentState!.addLive(row('201'));
      key.currentState!.addLive(row('202'));
      await settle(t);
      expect(made, unorderedEquals(['201', '202']), reason: 'the cards that were there are kept');
      expect(t.getRect(find.byWidgetPredicate((w) => w is _Row && w.id == '202')).top, 0);

      await t.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await settle(t);
      await t.pump(const Duration(seconds: 1));
      await close(t);
      final again = GlobalKey<PagedListState<Post>>();
      await open(t, feed(again));
      final top = onTop(t).split(' ').first;
      again.currentState!.removeLive(top);
      await settle(t);
      // The next one, or the one after when that is shorter than what was scrolled past.
      expect(int.parse(onTop(t).split(' ').first), inInclusiveRange(int.parse(top) - 2, int.parse(top) - 1));
      again.currentState!.scrollToTop();
      await settle(t);
      expect(t.getRect(find.byWidgetPredicate((w) => w is _Row && w.id == '202')).top, 0);
      await close(t);
    });
  });
}

/// A row of a known height, which says when its state is made.
class _Row extends StatefulWidget {
  final String id;
  final double height;
  final void Function(String id) onMade;
  const _Row(this.id, this.height, this.onMade);
  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  @override
  void initState() {
    super.initState();
    widget.onMade(widget.id);
  }

  @override
  Widget build(BuildContext context) => SizedBox(height: widget.height, child: Text(widget.id));
}
