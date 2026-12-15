import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/core/thread.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/post_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// root ← a ← b ← c ← d, and root ← x.
const _parents = {'root': null, 'a': 'root', 'b': 'a', 'c': 'b', 'd': 'c', 'x': 'root'};

Map<String, dynamic> _json(String id) => {
      'id': id,
      'content': 'text-$id',
      'created_at': '2026-01-01T00:00:00Z',
      'account': {'id': 'u', 'handle': 'u'},
      'parent_id': _parents[id],
      'root_id': id == 'root' ? null : 'root',
      'reply_count': 2,
      if (id == 'root') 'thread_reply_count': 5,
    };

/// Answers like the server: a reply's context has only its direct replies,
/// and its ancestors nearest first.
Api _server({bool rootGone = false}) => Api('example.social', token: 't', client: MockClient((r) async {
      final seg = r.url.pathSegments;
      final id = seg[3];
      if (id == 'root' && rootGone) return http.Response('{}', 404);
      if (seg.last != 'context') return http.Response(jsonEncode(_json(id)), 200);
      final up = <String>[];
      for (var p = _parents[id]; p != null; p = _parents[p]) {
        up.add(p);
      }
      final down = [for (final k in _parents.keys) if (k != 'root' && (id == 'root' || _parents[k] == id)) k];
      return http.Response(
          jsonEncode({
            'ancestors': [for (final k in up) _json(k)],
            'descendants': [for (final k in down) _json(k)],
          }),
          200);
    }));

class _App extends AppState {
  @override
  final Api api = _server();
}

void main() {
  List<String> ids(List<Post> l) => [for (final p in l) p.id];

  test('a post that started a conversation counts all of it', () {
    expect(Post.fromJson(_json('root')).replyCount, 5);
    expect(Post.fromJson(_json('a')).replyCount, 2);
    expect(Post.fromJson(Post.fromJson(_json('root')).toCache()!).replyCount, 5);
  });

  test("a reply's page has the replies at every depth, and starts from the first post", () async {
    final t = await _server().thread(Post.fromJson(_json('b')));
    expect(ids(t.ancestors), ['root', 'a']);
    expect(ids(t.descendants), ['c', 'd']);
  });

  test('when the first post is gone, what is left is still in order', () async {
    final t = await _server(rootGone: true).thread(Post.fromJson(_json('c')));
    expect(ids(t.ancestors), ['root', 'a', 'b']);
    expect(ids(t.descendants), ['d']);
  });

  test('a deleted post in the middle keeps the first one on top', () {
    final all = [for (final k in ['root', 'b', 'd']) Post.fromJson(_json(k))];
    final t = threadAround(Post.fromJson(_json('c')), all);
    expect(ids(t.ancestors), ['root', 'b']);
  });

  testWidgets('from a deep reply, one tap goes to the original, and Back leaves the thread', (t) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        navigatorKey: nav,
        supportedLocales: const [Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Scaffold(body: Text('feed')),
      ),
    ));
    for (final id in ['root', 'a', 'c']) {
      nav.currentState!.push(PostScreen.route(id));
      await t.pumpAndSettle();
    }
    expect(t.takeException(), isNull);
    // Opened at the reply itself, not at the top of the conversation.
    expect(find.textContaining('text-c', findRichText: true), findsWidgets);
    expect(find.textContaining('text-root', findRichText: true).hitTestable(), findsNothing);

    await t.tap(find.text('Original post'));
    await t.pumpAndSettle();
    expect(find.textContaining('text-root', findRichText: true).hitTestable(), findsWidgets);
    expect(find.text('Original post'), findsNothing);

    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.text('feed'), findsOneWidget);
  });
}
