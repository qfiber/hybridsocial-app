import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/groups_screen.dart';
import 'package:hybridsocial/ui/home_shell.dart';
import 'package:hybridsocial/ui/messages_screen.dart';
import 'package:hybridsocial/ui/notifications_screen.dart';
import 'package:hybridsocial/ui/profile_screen.dart';
import 'package:hybridsocial/ui/streams_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _post(String id) => {
      'id': id,
      'content': 'text of $id',
      'created_at': '2026-01-01T00:00:00Z',
      'visibility': 'public',
      'account': {'id': 'amal', 'handle': 'amal'},
    };

class _App extends AppState {
  @override
  late final Api api = Api('example.social', token: 't', client: MockClient((r) async {
    final p = r.url.path.replaceFirst('/api/v1/', '');
    final Object body = switch (p) {
      'accounts/amal' => {'id': 'amal', 'handle': 'amal', 'display_name': 'Amal', 'bio': 'About me. ' * 30},
      'accounts/amal/statuses' => [
          if (r.url.queryParameters['only_replies'] == null && r.url.queryParameters['only_media'] == null)
            for (var i = 0; i < 12; i++) _post('p$i')
          else
            {..._post('r1'), 'parent_id': 'x'},
        ],
      'groups/g1' => {'id': 'g1', 'name': 'Gardeners', 'description': 'About plants', 'visibility': 'public', 'join_policy': 'open', 'member_count': 2, 'is_member': true, 'role': 'member', 'created_at': '2026-01-01T00:00:00Z'},
      'timelines/group/g1' => [for (var i = 0; i < 12; i++) _post('g$i')],
      'groups/g1/members' => [for (final m in ['amal', 'badr']) {'id': m, 'role': 'member', 'account': {'id': m, 'handle': m}}],
      'stories' => {'groups': []},
      _ => [],
    };
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  }));
}

void main() {
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> open(WidgetTester t, Widget page) async {
    t.view.physicalSize = const Size(360, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(locale: const Locale('en'), supportedLocales: S.supported, localizationsDelegates: GlobalMaterialLocalizations.delegates, home: page),
    ));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 12));
  }

  Finder tab(String name) => find.bySemanticsLabel(name).last;

  testWidgets('a section does not stay in the tab it was opened from', (t) async {
    await open(t, const HomeShell());
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await settle(t);
    }

    await tap(tab('Streams'));
    expect(find.byType(StreamsView), findsOneWidget);
    await tap(tab('More'));
    await tap(find.text('Messages'));
    expect(find.byType(MessagesScreen), findsOneWidget);
    expect(find.byType(StreamsView), findsNothing);

    await tap(tab('Home'));
    expect(find.byType(MessagesScreen), findsNothing);
    await tap(tab('Streams'));
    expect(find.byType(StreamsView), findsOneWidget);
    expect(find.byType(MessagesScreen), findsNothing);

    // Another one from here: back goes to Streams, not to the messages.
    await tap(tab('More'));
    await tap(find.text('Notifications'));
    expect(find.byType(NotificationsScreen), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(StreamsView), findsOneWidget);
    expect(find.byType(NotificationsScreen, skipOffstage: false), findsNothing);
    expect(find.byType(MessagesScreen, skipOffstage: false), findsNothing);

    // One opened from another lies over it.
    await tap(tab('More'));
    await tap(find.text('Messages'));
    await tap(tab('More'));
    await tap(find.text('Notifications'));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(MessagesScreen), findsOneWidget);
    await tap(find.byType(BackButton));
    expect(find.byType(StreamsView), findsOneWidget);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets("a profile's tabs stay at the top, and from one to the next", (t) async {
    await open(t, const ProfileScreen(accountId: 'amal'));
    expect(find.textContaining('About me', findRichText: true).hitTestable(), findsWidgets);
    final start = t.getTopLeft(find.text('Replies')).dy;
    await t.drag(find.byType(CustomScrollView).first, const Offset(0, -1200));
    await settle(t);
    final top = t.getTopLeft(find.text('Replies')).dy;
    expect(top, lessThan(120));
    expect(top, lessThan(start));
    expect(find.text('Replies').hitTestable(), findsOneWidget);
    await t.tap(find.text('Replies'));
    await settle(t);
    expect(find.textContaining('text of r1', findRichText: true), findsWidgets);
    expect(find.text('Replies').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets("a group's tabs too, with its members", (t) async {
    await open(t, const GroupScreen(id: 'g1'));
    await t.drag(find.byType(CustomScrollView).first, const Offset(0, -1200));
    await settle(t);
    final members = find.text(S('en')('membersTab'));
    expect(t.getTopLeft(members).dy, lessThan(120));
    await t.tap(members);
    await settle(t);
    expect(find.text('@badr'), findsOneWidget);
    expect(t.getTopLeft(members).dy, lessThan(120));
    await t.drag(find.byType(CustomScrollView).first, const Offset(0, 900));
    await settle(t);
    expect(find.text('About plants').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await close(t);
  });
}
