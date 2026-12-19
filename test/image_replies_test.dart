import 'dart:convert';

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/media_viewer.dart';
import 'package:hybridsocial/ui/post_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _post(String id, {Map<String, dynamic> more = const {}}) => {
      'id': id,
      'content': 'text-$id',
      'created_at': '2026-01-01T00:00:00Z',
      'account': {'id': 'u', 'handle': 'u'},
      ...more,
    };

Map<String, dynamic> _gallery() => _post('p', more: {
      'reply_count': 4,
      'media_attachments': [
        for (final m in ['m1', 'm2']) {'id': m, 'type': 'image', 'url': 'https://example.social/$m.jpg'},
      ],
      'media_reply_counts': {'m2': 1},
      'media_reaction_counts': {'m2': 3},
    });

Map<String, dynamic> _aboutImage(String id) =>
    _post(id, more: {'parent_id': 'p', 'root_id': 'p', 'target_media_id': 'm2', 'target_media_index': 2});

class _App extends AppState {
  final requests = <http.Request>[];
  bool refuse = false;
  @override
  late final Api api = Api('example.social', token: 't', client: MockClient((r) async {
    requests.add(r);
    if (refuse) return http.Response('{"error":"nope"}', 422);
    final Object body = switch ((r.method, r.url.path)) {
      ('GET', '/api/v1/statuses/p/context') => {
          'ancestors': [],
          'descendants': [_aboutImage('r1')],
        },
      ('POST', '/api/v1/statuses') => _aboutImage('r2'),
      _ => {'id': 'x', 'type': 'like'},
    };
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  }));
}

void main() {
  late _App app;
  var n = 0;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // A new account each time: the viewer's own reactions are kept by account.
    app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me${n++}');
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> open(WidgetTester t, Widget child) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: S.supported,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ));
    await settle(t);
  }

  Map<String, dynamic> sent(String method) => jsonDecode(app.requests.lastWhere((r) => r.method == method).body);

  test('counts for each image, and the image a reply is about, are read and kept', () {
    final p = Post.fromJson(_gallery());
    expect(p.meta.imageReplies, {'m2': 1});
    p.meta.imageReplies['m1'] = 2;
    expect(Post.fromJson(p.toCache()!).meta.imageReplies, {'m1': 2, 'm2': 1});
    final r = Post.fromJson(_aboutImage('r1'));
    expect((r.meta.imageId, r.meta.imageNumber), ('m2', 2));
    expect(Post.fromJson(_post('old')).meta.imageId, isNull);
  });

  test('only a reply can be about an image', () {
    expect(Api.postBody(content: 'x', parentId: 'p', image: 'm2')['target_media_id'], 'm2');
    expect(Api.postBody(content: 'x', parentId: 'p').containsKey('target_media_id'), isFalse);
    expect(Api.postBody(content: 'x', image: 'm2').containsKey('target_media_id'), isFalse);
  });

  testWidgets('a reaction goes to the open image, and a second tap takes it back', (t) async {
    final p = Post.fromJson(_gallery());
    await open(t, ImageBar(post: p, image: p.media[1]));
    expect(find.text('3'), findsOneWidget);
    await t.tap(find.byIcon(Icons.thumb_up_outlined));
    await settle(t);
    expect(find.text('4'), findsOneWidget);
    expect(sent('POST'), {'type': 'like', 'target_media_id': 'm2'});
    await t.tap(find.text('4'));
    await settle(t);
    expect(find.text('3'), findsOneWidget);
    expect(sent('DELETE'), {'target_media_id': 'm2'});
    expect(p.reactionCount, 0);
  });

  testWidgets('a refused reaction is undone', (t) async {
    app.refuse = true;
    final p = Post.fromJson(_gallery());
    await open(t, ImageBar(post: p, image: p.media[1]));
    await t.tap(find.byIcon(Icons.thumb_up_outlined));
    await settle(t);
    expect(find.text('3'), findsOneWidget);
    expect(find.byIcon(Icons.thumb_up_outlined), findsOneWidget);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets("an image's comments are its own, and a new one is about it", (t) async {
    final p = Post.fromJson(_gallery());
    await open(t, ImageBar(post: p, image: p.media[1]));
    await t.tap(find.byIcon(Icons.mode_comment_outlined));
    await settle(t);
    expect(find.text('Comments on image 2'), findsOneWidget);
    expect(app.requests.firstWhere((r) => r.url.path.endsWith('/context')).url.queryParameters['media_id'], 'm2');
    // All of them are about this image, so none says so.
    expect(find.text('On image 2'), findsNothing);
    await t.enterText(find.byType(TextField), 'Nice');
    await t.pump();
    await t.tap(find.byTooltip('Reply').last);
    await settle(t);
    expect(sent('POST'), containsPair('target_media_id', 'm2'));
    expect(sent('POST'), containsPair('parent_id', 'p'));
    expect(p.meta.imageReplies['m2'], 2);
    expect(p.replyCount, 5);
  });

  testWidgets('a reply about an image says which', (t) async {
    await open(t, PostCard(post: Post.fromJson(_aboutImage('r1'))));
    expect(find.text('On image 2'), findsOneWidget);
  });
}
