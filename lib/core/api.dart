import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'models.dart';
import 'social.dart';
import 'thread.dart';
import 'upload.dart';

/// Thrown for any non-2xx answer. [message] is the server's own text when it
/// sent one, so the UI can show it as is.
class ApiException implements Exception {
  final int status;
  final String message;

  /// The server's whole answer, for the few errors that carry more.
  final Map<String, dynamic> body;
  ApiException(this.status, this.message, [this.body = const {}]);

  /// The server's name for the error, such as "dm.not_allowed".
  String get code => body['error'] is String ? body['error'] as String : '';
  bool get unauthorized => status == 401;
  @override
  String toString() => message;
}

/// True when the server gave no answer, so trying again later makes sense.
bool noAnswer(Object e) =>
    (e is ApiException && e.status == 0) ||
    e is TimeoutException ||
    e is http.ClientException ||
    e is SocketException ||
    e is TlsException ||
    e is HttpException;

const appUserAgent = 'HybridSocial-App/0.1.0-beta';

/// Talks to one HybridSocial server. Pass [token] for authenticated calls.
///
/// Every request carries `X-API-Compat: native`: the server would otherwise
/// answer an OAuth app token in Mastodon's shape, and the official app wants
/// the platform's own fields (reactions, groups, pages).
class Api {
  final String domain;
  final String? token;
  final http.Client _http;

  /// One for all, so that connections are used again.
  static final _shared = http.Client();

  /// An event stream's own client: closing it is what ends the stream.
  http.Client? _streaming;

  Api(this.domain, {this.token, http.Client? client}) : _http = client ?? _shared;

  Uri uri(String path, [Map<String, String>? query]) =>
      Uri.https(domain, path, (query == null || query.isEmpty) ? null : query);

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'User-Agent': appUserAgent,
        'X-API-Compat': 'native',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  /// The servers that gave no answer to the last request.
  static final unreachable = ValueNotifier<Set<String>>(const {});

  void _reached(bool yes) {
    if (unreachable.value.contains(domain) != yes) return;
    unreachable.value = yes ? ({...unreachable.value}..remove(domain)) : {...unreachable.value, domain};
  }

  Future<http.Response> _send(Future<http.Response> Function() f) async {
    http.Response r;
    try {
      r = await f().timeout(const Duration(seconds: 30));
      _reached(true);
    } catch (e) {
      if (noAnswer(e)) _reached(false);
      if (e is! SocketException && e is! HttpException) rethrow;
      throw ApiException(0, e is SocketException ? e.message : (e as HttpException).message);
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return r;
    throw _error(r);
  }

  ApiException _error(http.Response r) {
    var body = const <String, dynamic>{};
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map) body = j.cast();
    } catch (_) {}
    return ApiException(r.statusCode, _errorText(r), body);
  }

  String _errorText(http.Response r) {
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map) {
        final e = j['error_description'] ?? j['error'] ?? j['message'] ?? j['errors'];
        if (e is String) return e;
        if (e is Map && e['message'] is String) return e['message'];
        if (e != null) return '$e';
      }
    } catch (_) {}
    return 'HTTP ${r.statusCode}';
  }

  dynamic _json(http.Response r) => r.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));

  Future<dynamic> get(String path, [Map<String, String>? q]) async =>
      _json(await _send(() => _http.get(uri(path, q), headers: _headers)));

  /// With [key], sending the same again doesn't do it twice (posts and messages).
  Future<dynamic> post(String path, [Object? body, String? key]) async => _json(await _send(() => _http.post(uri(path),
      headers: {..._headers, 'Content-Type': 'application/json', 'Idempotency-Key': ?key}, body: jsonEncode(body ?? {}))));

  Future<dynamic> put(String path, [Object? body]) async => _json(await _send(() => _http.put(uri(path),
      headers: {..._headers, 'Content-Type': 'application/json'}, body: jsonEncode(body ?? {}))));

  Future<dynamic> patch(String path, [Object? body]) async => _json(await _send(() => _http.patch(uri(path),
      headers: {..._headers, 'Content-Type': 'application/json'}, body: jsonEncode(body ?? {}))));

  Future<dynamic> delete(String path, [Map<String, String>? q, Object? body]) async => _json(await _send(() => _http.delete(uri(path, q),
      headers: {..._headers, if (body != null) 'Content-Type': 'application/json'}, body: body == null ? null : jsonEncode(body))));

  /// Opens one of the server's event streams (`/api/v1/streaming/…`). The
  /// caller closes it with [close], which ends this client.
  Future<Stream<List<int>>> openStream(String path) async {
    final client = _streaming = identical(_http, _shared) ? http.Client() : _http;
    final r = await client
        .send(http.Request('GET', uri(path))..headers.addAll({..._headers, 'Accept': 'text/event-stream', 'Cache-Control': 'no-cache'}))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) {
      r.stream.listen((_) {}, onError: (_) {}).cancel();
      throw ApiException(r.statusCode, 'HTTP ${r.statusCode}');
    }
    return r.stream;
  }

  void close() => _streaming?.close();

  /// GET a list. The server answers either a bare array (Link header holds the
  /// cursor) or `{data, next_cursor}`; both come back as a [Page].
  Future<ResultPage<T>> list<T>(String path, T Function(Map<String, dynamic>) parse,
      {Map<String, String>? query, String? maxId, int limit = 20}) async {
    final q = {...?query, 'limit': '$limit', if (maxId != null) 'max_id': maxId};
    final r = await _send(() => _http.get(uri(path, q), headers: _headers));
    final body = _json(r);
    List raw;
    String? next = _linkNext(r.headers['link']);
    if (body is List) {
      raw = body;
    } else if (body is Map && body['data'] is List) {
      raw = body['data'];
      next = (body['next_cursor'] as String?) ?? next;
    } else {
      raw = const [];
    }
    final items = <T>[];
    for (final e in raw) {
      if (e is Map) {
        try {
          items.add(parse(e.cast<String, dynamic>()));
        } catch (_) {
          // One malformed row (a federated post with odd data) must not
          // hide the whole page.
        }
      }
    }
    // Some endpoints send neither a Link header nor a cursor: a full page
    // then means "maybe more", continued from the last row's id.
    if (next == null && raw.length >= limit && raw.last is Map && raw.last['id'] != null) {
      next = '${raw.last['id']}';
    }
    if (items.isEmpty) next = null;
    return ResultPage(items, next);
  }

  static String? _linkNext(String? link) {
    if (link == null) return null;
    for (final part in link.split(',')) {
      if (part.contains('rel="next"')) {
        final m = RegExp(r'<([^>]+)>').firstMatch(part);
        if (m == null) continue;
        final u = Uri.tryParse(m.group(1)!);
        return u?.queryParameters['max_id'];
      }
    }
    return null;
  }

  Future<ComposeLimits>? _limits;

  /// The most bytes this account may send of a file of this [kind]; null when
  /// the server doesn't say.
  Future<int?> _maxBytes(String kind) async {
    try {
      final l = await (_limits ??= composeLimits());
      final mb = kind.startsWith('image/') ? l.imageMb : l.videoMb;
      return mb == null ? null : mb << 20;
    } catch (_) {
      _limits = null; // the server still enforces its own
      return null;
    }
  }

  /// Uploads one file to /api/v1/media, made smaller or converted first where
  /// it needs it and the system can ([fitMedia]). [cancel] stops it, which
  /// throws [http.RequestAbortedException].
  Future<Media> uploadMedia(String filePath, {String? description, void Function(UploadStep)? onProgress, Future<void>? cancel}) async {
    final stop = Completer<void>();
    var cancelled = false;
    void abort() {
      if (!stop.isCompleted) stop.complete();
    }

    cancel?.whenComplete(() {
      cancelled = true;
      abort();
    }).ignore();

    final original = File(filePath);
    var kind = await mediaKind(original);
    File? copy;
    Timer? patience;
    try {
      if (kind != null) {
        // Nobody's limit is below a megabyte.
        final max = await original.length() > 1 << 20 ? await _maxBytes(kind) : null;
        copy = await fitMedia?.call(original, kind: kind, maxBytes: max, onPercent: (p) => onProgress?.call(UploadStep(p, 100, preparing: true)), cancel: cancel);
        if (cancelled) throw http.RequestAbortedException();
        if (copy != null) kind = await mediaKind(copy);
        final size = await (copy ?? original).length();
        // Told now, not after sending it all.
        if (max != null && kind != unknownMedia && size > max) {
          throw ApiException(413, 'media.file_too_large', {'error': 'media.file_too_large', 'max_mb': max >> 20, 'size_mb': (size / (1 << 20)).toStringAsFixed(1)});
        }
      }

      var stalled = false;
      void wait(Duration d) {
        patience?.cancel();
        patience = Timer(d, () {
          stalled = true;
          abort();
        });
      }

      var shown = -1;
      final req = UploadRequest(uri('/api/v1/media'), abortTrigger: stop.future, onSent: (sent, total) {
        // However slow the network: only one that stands still is given up on.
        wait(Duration(minutes: sent >= total ? 5 : 2));
        final step = UploadStep(sent, total);
        if (step.percent == shown) return;
        shown = step.percent;
        onProgress?.call(step);
      })
        ..headers.addAll(_headers)
        ..files.add(await http.MultipartFile.fromPath(
          'file',
          (copy ?? original).path,
          filename: copy == null ? null : '${original.uri.pathSegments.last.replaceFirst(RegExp(r'\.[^.]*$'), '')}.${kind!.split('/').last}',
          contentType: kind == null ? null : http.MediaType.parse(kind),
        ));
      if (description != null && description.isNotEmpty) req.fields.addAll({'description': description, 'alt_text': description});
      wait(const Duration(minutes: 2));
      final r = await Future.any([
        _http.send(req).then(http.Response.fromStream),
        stop.future.then<http.Response>((_) => throw stalled ? TimeoutException('upload') : http.RequestAbortedException()),
      ]);
      if (r.statusCode < 200 || r.statusCode >= 300) {
        final e = _error(r);
        // A proxy in front of the server has its own limit, and doesn't say it.
        throw r.statusCode == 413 && e.body['max_mb'] == null ? ApiException(413, e.message, const {'error': 'media.too_large_for_server'}) : e;
      }
      return Media.fromJson((_json(r) as Map).cast<String, dynamic>());
    } finally {
      patience?.cancel();
      copy?.delete().ignore();
    }
  }

  // ---- Instance ---------------------------------------------------------

  Future<ServerInfo> instance() async {
    final j = await get('/api/v1/instance');
    final info = ServerInfo.fromJson(domain, (j as Map).cast<String, dynamic>());
    if (info.vapidKey != null) return info;
    try {
      final v = await get('/api/v1/push/vapid_key');
      final key = v is Map ? (v['public_key'] ?? v['vapid_key'] ?? v['key']) as String? : null;
      if (key != null) {
        return ServerInfo(
          domain: info.domain,
          title: info.title,
          description: info.description,
          thumbnail: info.thumbnail,
          registrationsOpen: info.registrationsOpen,
          maxPostLength: info.maxPostLength,
          vapidKey: key,
          theme: info.theme,
          languages: info.languages,
          users: info.users,
          rules: info.rules,
        );
      }
    } catch (_) {}
    return info;
  }

  /// Name of the server software from NodeInfo, e.g. "hybridsocial".
  Future<String?> software() async {
    final wk = await get('/.well-known/nodeinfo');
    final links = (wk is Map ? wk['links'] : null) as List?;
    final href = links?.whereType<Map>().map((l) => l['href'] as String?).whereType<String>().lastOrNull;
    if (href == null) return null;
    final u = Uri.parse(href);
    if (u.host != domain) return null;
    final ni = await get(u.path);
    return (ni is Map && ni['software'] is Map) ? ni['software']['name'] as String? : null;
  }

  // ---- Accounts ---------------------------------------------------------

  Future<Account> me() async => Account.fromJson((await get('/api/v1/accounts/verify_credentials') as Map).cast());
  Future<Account> account(String id) async => Account.fromJson((await get('/api/v1/accounts/$id') as Map).cast());

  Future<Relationship> relationship(String id) async {
    final j = await get('/api/v1/accounts/relationships', {'id[]': id});
    if (j is List && j.isNotEmpty) return Relationship.fromJson((j.first as Map).cast());
    if (j is Map) return Relationship.fromJson(j.cast());
    return Relationship();
  }

  /// How the account stands with each of [ids].
  Future<Map<String, Relationship>> relationships(Iterable<String> ids) async {
    if (ids.isEmpty) return const {};
    final j = await get('/api/v1/accounts/relationships', {'ids': ids.join(',')});
    return {
      for (final r in (j is List ? j : const []))
        if (r is Map) '${r['id']}': Relationship.fromJson(r.cast()),
    };
  }

  Future<Relationship> follow(String id, bool on) async =>
      Relationship.fromJson((await post('/api/v1/accounts/$id/${on ? 'follow' : 'unfollow'}') as Map).cast());

  /// An account's posts. [filter]: all, posts (no replies), replies (only
  /// replies), boosts (what it boosted), media, direct or pinned. Servers
  /// from before 2026-12 ignore `only_replies`/`only_boosts` and send all.
  Future<ResultPage<Post>> accountPosts(String id, {String? maxId, String filter = 'all'}) =>
      list('/api/v1/accounts/$id/statuses', Post.fromJson,
          maxId: maxId,
          query: switch (filter) {
            // Boosts as well, as on the website since server 2026.12.
            'posts' => {'exclude_replies': 'true', 'include_boosts': 'true'},
            'replies' => {'only_replies': 'true'},
            'boosts' => {'only_boosts': 'true'},
            'media' => {'only_media': 'true'},
            'direct' => {'only_direct': 'true'},
            'pinned' => {'pinned': 'true'},
            _ => null,
          });

  /// Posts the signed-in account reacted to (the profile's Reactions tab).
  Future<ResultPage<Post>> favourites({String? maxId}) => list('/api/v1/favourites', Post.fromJson, maxId: maxId);

  // ---- Timelines --------------------------------------------------------

  /// The web's feeds (frontend/src/routes/(app)/home and explore):
  /// home tabs latest / foryou / top, explore tabs local / global / trending.
  Future<ResultPage<Post>> timeline(String kind, {String? maxId}) {
    switch (kind) {
      case 'foryou':
        return list('/api/v1/timelines/home', Post.fromJson, query: {'algorithm': 'true'}, maxId: maxId);
      case 'top':
        return list('/api/v1/timelines/home', Post.fromJson, query: {'algorithm': 'trending'}, maxId: maxId);
      case 'local':
        return list('/api/v1/timelines/public', Post.fromJson, query: {'local': 'true'}, maxId: maxId);
      case 'global' || 'public':
        return list('/api/v1/timelines/global', Post.fromJson, maxId: maxId);
      case 'community':
        return list('/api/v1/timelines/community', Post.fromJson, maxId: maxId);
      case 'trending':
        return list('/api/v1/timelines/trending', Post.fromJson, maxId: maxId);
      case 'bookmarks':
        return list('/api/v1/bookmarks', Post.fromJson, maxId: maxId);
      default:
        return list('/api/v1/timelines/home', Post.fromJson, maxId: maxId);
    }
  }

  /// The video feed. [sort]: trending, newest or oldest; [all] adds clips that
  /// aren't vertical, [federated] those nobody on this server has boosted.
  Future<ResultPage<Post>> streams({String sort = 'trending', bool all = false, bool federated = false, String query = '', String? maxId}) =>
      list('/api/v1/timelines/streams', Post.fromJson, maxId: maxId, query: {
        'orientation': all ? 'all' : 'portrait',
        if (sort != 'trending') 'sort': sort,
        if (federated) 'include_federated': 'true',
        if (query.trim().isNotEmpty) 'q': query.trim(),
      });

  /// Sent when a clip starts ([watched] 0) and when it ends.
  Future<void> reportView(String id, {required double watched, required double total, bool completed = false, bool replayed = false}) =>
      post('/api/v1/statuses/$id/view', {
        'watch_duration': watched,
        'total_duration': total,
        'completed': completed,
        'replayed': replayed,
        'source': 'streams_feed',
      });

  /// Changes one of the account's preferences; the server keeps the others.
  Future<void> setPreference(String key, Object value) => patch('/api/v1/accounts/update_credentials', {
        'preferences': {key: value},
      });

  // ---- Stories ------------------------------------------------------------

  /// The stories of the account and of those it follows, grouped by author.
  Future<List<StoryGroup>> stories() async {
    final j = await get('/api/v1/stories');
    return [
      for (final g in (j is Map ? j['groups'] as List? : null) ?? const [])
        if (g is Map && g['identity'] is Map) StoryGroup.fromJson(g.cast()),
    ];
  }

  Future<void> createStory({required String mediaId, String caption = '', int hours = 24}) => post('/api/v1/stories', {
        'media_id': mediaId,
        if (caption.trim().isNotEmpty) 'caption': caption.trim(),
        'duration_hours': hours,
      });

  Future<void> deleteStory(String id) => delete('/api/v1/stories/$id');
  Future<void> viewStory(String id) => post('/api/v1/stories/$id/view');

  /// One reaction per account; null takes it back.
  Future<void> reactToStory(String id, String? emoji) =>
      emoji == null ? delete('/api/v1/stories/$id/reactions') : post('/api/v1/stories/$id/reactions', {'emoji': emoji});

  /// Who saw one of the account's own stories, latest first.
  Future<List<(Account, DateTime)>> storyViewers(String id) async {
    final j = await get('/api/v1/stories/$id/viewers');
    return [
      for (final v in (j is Map ? j['viewers'] as List? : null) ?? const [])
        if (v is Map && v['account'] is Map)
          (Account.fromJson((v['account'] as Map).cast()), DateTime.tryParse('${v['viewed_at']}')?.toLocal() ?? DateTime.now()),
    ];
  }

  Future<int> unreadNotifications() async {
    final j = await get('/api/v1/notifications/unread_count');
    return j is Map ? (j['count'] is int ? j['count'] as int : int.tryParse('${j['count']}') ?? 0) : 0;
  }

  // [uri] encodes the path itself: encoding a tag here too would break Arabic ones.
  Future<ResultPage<Post>> hashtag(String tag, {String? maxId}) =>
      list('/api/v1/timelines/tag/$tag', Post.fromJson, maxId: maxId);

  Future<({bool following, bool muted})> tagStatus(String tag) async {
    final j = await get('/api/v1/accounts/tags/$tag/status');
    return (following: j is Map && j['following'] == true, muted: j is Map && j['muted'] == true);
  }

  Future<void> followTag(String tag, bool on) => on
      ? post('/api/v1/accounts/followed_tags', {'name': tag})
      : delete('/api/v1/accounts/followed_tags/$tag');

  Future<void> muteTag(String tag, bool on) {
    final path = '/api/v1/accounts/muted_tags/$tag';
    return on ? post(path) : delete(path);
  }

  // ---- Posts ------------------------------------------------------------

  Future<Post> getPost(String id) async => Post.fromJson((await get('/api/v1/statuses/$id') as Map).cast());

  /// Up to 100 posts at once; those that are gone or hidden are left out.
  Future<List<Post>> postsByIds(List<String> ids) async {
    final j = await post('/api/v1/statuses/by_ids', {'ids': ids});
    return [for (final p in (j is List ? j : const [])) if (p is Map) Post.fromJson(p.cast())];
  }

  /// The server's own page ([slug]: about, terms or privacy) as HTML; null when
  /// it hasn't published one.
  Future<String?> sitePage(String slug) async {
    final j = await get('/api/v1/pages/site/$slug');
    final d = j is Map ? j['data'] : null;
    if (d is! Map || d['published'] != true) return null;
    final html = '${d['body_html'] ?? ''}'.trim();
    return html.isEmpty ? null : html;
  }

  /// With [image], only the replies to that image of the post.
  Future<({List<Post> ancestors, List<Post> descendants})> context(String id, {String? image}) async {
    final j = (await get('/api/v1/statuses/$id/context', {'media_id': ?image}) as Map);
    // Tombstones stand for deleted posts and have no author or text.
    List<Post> parse(dynamic l) => [
          for (final e in (l as List?) ?? const [])
            if (e is Map && e['tombstone'] == null && e['account'] is Map) Post.fromJson(e.cast()),
        ];
    return (ancestors: parse(j['ancestors']), descendants: parse(j['descendants']));
  }

  /// The whole conversation around [post]. Asked about a reply, the server
  /// sends only its direct replies, and its ancestors nearest first; asked
  /// about the first post it sends everything, so that is what is loaded.
  Future<({List<Post> ancestors, List<Post> descendants})> thread(Post post) async {
    final root = post.rootId;
    if (root != null && root != post.id) {
      try {
        final (first, rest) = await (getPost(root), context(root)).wait;
        return threadAround(post, [first, ...rest.descendants]);
      } catch (_) {
        // The first post is deleted or not ours to read: take what there is.
      }
    }
    final own = await context(post.id);
    return (ancestors: threadAround(post, own.ancestors).ancestors, descendants: own.descendants);
  }

  /// A new post, as the web composer sends it (PostComposer.svelte):
  /// a poll is `post_type: poll` with `options`, `multiple_choice` and
  /// `expires_at`, not Mastodon's `poll {}`. Returns null for a scheduled
  /// post, which the server answers with a scheduled-status object.
  Future<Post?> createPost({
    required String content,
    String visibility = 'public',
    String? spoiler,
    bool sensitive = false,
    String? parentId,
    String? quoteId,
    List<String> mediaIds = const [],
    List<String> mediaTypes = const [],
    PostTarget? target,
    List<String>? pollOptions,
    bool pollMultiple = false,
    Duration? pollDuration,
    DateTime? scheduledAt,
    Duration? expiresIn,
    bool? markdown,
  }) =>
      sendPost(
        postBody(
          content: content,
          visibility: visibility,
          spoiler: spoiler,
          sensitive: sensitive,
          parentId: parentId,
          quoteId: quoteId,
          target: target,
          pollOptions: pollOptions,
          pollMultiple: pollMultiple,
          pollDuration: pollDuration,
          scheduledAt: scheduledAt,
          expiresIn: expiresIn,
          markdown: markdown,
        ),
        mediaIds: mediaIds,
        mediaTypes: mediaTypes,
      );

  /// A post without its media. `poll_seconds` counts from when it is sent.
  static Map<String, dynamic> postBody({
    required String content,
    String visibility = 'public',
    String? spoiler,
    bool sensitive = false,
    String? parentId,
    String? quoteId,
    PostTarget? target,
    List<String>? pollOptions,
    bool pollMultiple = false,
    Duration? pollDuration,
    DateTime? scheduledAt,
    Duration? expiresIn,
    bool? markdown,
    String? image,
    String? language,
  }) => {
      'language': ?language,
      'content': content,
      'status': content, // Mastodon name, harmless if ignored
      'visibility': visibility,
      if (sensitive || (spoiler != null && spoiler.isNotEmpty)) 'sensitive': true,
      if (spoiler != null && spoiler.isNotEmpty) 'spoiler_text': spoiler,
      if (parentId != null) ...{'parent_id': parentId, 'in_reply_to_id': parentId},
      if (parentId != null && image != null) 'target_media_id': image,
      if (target?.groupId != null) 'group_id': target!.groupId,
      if (target?.pageId != null) 'page_id': target!.pageId,
      if (quoteId != null) 'quote_id': quoteId,
      if (pollOptions != null) ...{
        'post_type': 'poll',
        'options': pollOptions,
        'multiple_choice': pollMultiple,
        'poll_seconds': (pollDuration ?? const Duration(days: 1)).inSeconds,
      },
      if (scheduledAt != null) 'scheduled_at': scheduledAt.toUtc().toIso8601String(),
      if (expiresIn != null) 'expires_in': expiresIn.inSeconds,
      if (markdown == false) 'markdown': false,
    };

  /// Sends what [postBody] made. Returns null for a scheduled post.
  Future<Post?> sendPost(Map<String, dynamic> body, {List<String> mediaIds = const [], List<String> mediaTypes = const [], String? key}) async {
    final poll = body['poll_seconds'];
    final j = await post(
        '/api/v1/statuses',
        {
          for (final e in body.entries)
            if (e.key != 'poll_seconds') e.key: e.value,
          if (poll is int) 'expires_at': DateTime.now().add(Duration(seconds: poll)).toUtc().toIso8601String(),
          if (mediaIds.isNotEmpty) ...{'media_ids': mediaIds, 'post_type': ?_mediaPostType(mediaTypes, '${body['content']}')},
        },
        key);
    if (j is Map && j['account'] is Map) return Post.fromJson(j.cast());
    return null;
  }

  /// As the web composer: all videos go to Streams, all audio is an audio
  /// post, and other media without a caption must say it is one, or the
  /// server asks for text.
  static String? _mediaPostType(List<String> types, String content) {
    if (types.isNotEmpty && types.every((t) => t == 'audio')) return 'audio';
    if (types.isNotEmpty && types.every((t) => t == 'video')) return 'video_stream';
    return content.trim().isEmpty ? 'media' : null;
  }

  /// What this account may do when posting (its tier), from /auth/me.
  Future<ComposeLimits> composeLimits() async {
    final j = await get('/api/v1/auth/me');
    return ComposeLimits.fromJson(j is Map ? j.cast() : const {});
  }

  /// The raw answers behind [Capabilities]; a part that fails is left out.
  Future<Map<String, dynamic>> capabilities() async {
    Future<dynamic> part(String path) => get(path).catchError((_) => null);
    final r = await Future.wait([part('/api/v1/auth/me'), part('/api/v1/instance/info'), part('/api/v1/premium_reactions'), part('/api/v1/instance')]);
    final me = r[0], info = r[1], instance = r[3];
    return {
      // Only what is used: this is cached, and /auth/me also has the email.
      if (me is Map) 'me': {'preferences': me['preferences'], 'limits': me['limits'], 'default_visibility': me['default_visibility']},
      if (info is Map) 'info': {'translation_enabled': info['translation_enabled']},
      if (r[2] is Map) 'reactions': r[2],
      if (instance is Map && instance['configuration'] is Map) 'instance': {'everyone_mention': (instance['configuration'] as Map)['everyone_mention']},
    };
  }

  /// Hashtags that complete what is typed after "#".
  Future<List<String>> suggestTags(String q) async {
    final j = await get('/api/v1/search', {'q': q, 'type': 'hashtags', 'limit': '6'});
    return [for (final t in (j is Map ? j['hashtags'] as List? : null) ?? const []) t is Map ? '#${t['name']}' : '#$t'];
  }

  /// The server's own emojis: (shortcode, image url).
  Future<List<(String, String)>> customEmojis() async {
    final j = await get('/api/v1/custom_emojis');
    return [
      for (final e in (j is List ? j : const []))
        if (e is Map && e['shortcode'] != null) ('${e['shortcode']}', '${e['url'] ?? e['image_url'] ?? ''}'),
    ];
  }

  /// Saves the composer's text as a server draft (new, or [id] updated).
  Future<String?> saveDraft(Map<String, dynamic> body, {String? id}) async {
    final j = id == null ? await post('/api/v1/drafts', body) : await put('/api/v1/drafts/$id', body);
    return j is Map ? j['id']?.toString() : null;
  }

  Future<List<Draft>> drafts() async {
    final j = await get('/api/v1/drafts');
    return [for (final d in (j is Map ? j['drafts'] as List? : null) ?? const []) if (d is Map) Draft.fromJson(d.cast())];
  }

  Future<void> deleteDraft(String id) => delete('/api/v1/drafts/$id');

  Future<List<ScheduledPost>> scheduledPosts() async {
    final j = await get('/api/v1/scheduled_statuses');
    return [for (final p in (j is List ? j : const [])) if (p is Map) ScheduledPost.fromJson(p.cast())];
  }

  Future<void> updateScheduled(String id, {required String content, DateTime? at}) => put('/api/v1/scheduled_statuses/$id',
      {'content': content, if (at != null) 'scheduled_at': at.toUtc().toIso8601String()});

  Future<void> deleteScheduled(String id) => delete('/api/v1/scheduled_statuses/$id');

  Future<Media> media(String id) async => Media.fromJson((await get('/api/v1/media/$id') as Map).cast());

  /// The groups this account has joined.
  Future<ResultPage<GroupSummary>> myGroups() => list('/api/v1/groups', GroupSummary.fromJson, query: {'filter': 'member'}, limit: 100);

  Future<void> setMediaDescription(String id, String alt) => put('/api/v1/media/$id', {'alt_text': alt, 'description': alt});

  Future<void> deletePost(String id) => delete('/api/v1/statuses/$id');

  Future<Post?> _postAction(String path, [Object? body]) async {
    final j = await post(path, body);
    return j is Map && j['id'] != null && j['account'] is Map ? Post.fromJson(j.cast()) : null;
  }

  // Routes as in the backend router: undo is DELETE on the same path
  // (there is no /unboost or /unreact), and a reaction is sent as `type`.
  Future<Post?> boost(String id, bool on) async {
    if (on) return _postAction('/api/v1/statuses/$id/boost');
    await delete('/api/v1/statuses/$id/boost');
    return null;
  }

  Future<Post?> bookmark(String id, bool on) async {
    if (on) return _postAction('/api/v1/statuses/$id/bookmark');
    await delete('/api/v1/statuses/$id/bookmark');
    return null;
  }

  Future<Post?> react(String id, String type) => _postAction('/api/v1/statuses/$id/react', {'type': type});
  Future<Post?> unreact(String id) async {
    await delete('/api/v1/statuses/$id/react');
    return null;
  }

  /// A reaction to one image of a post; null takes it back.
  Future<void> reactToImage(String id, String image, String? type) => type == null
      ? delete('/api/v1/statuses/$id/react', null, {'target_media_id': image})
      : post('/api/v1/statuses/$id/react', {'type': type, 'target_media_id': image});

  /// Thread notifications off / on (the ⋯ menu's "mute conversation").
  Future<void> mutePost(String id, bool on) =>
      on ? post('/api/v1/statuses/$id/mute') : delete('/api/v1/statuses/$id/mute');

  Future<void> pinPost(String id, bool on) =>
      on ? post('/api/v1/statuses/$id/pin') : delete('/api/v1/statuses/$id/pin');

  /// Who reacted, by type, most first.
  Future<List<({String type, int count, List<Account> accounts})>> reactionsOf(String id) async {
    final j = await get('/api/v1/statuses/$id/reactions');
    return [
      for (final g in (j is List ? j : const []))
        if (g is Map)
          (
            type: '${g['type']}',
            count: g['count'] is int ? g['count'] as int : 0,
            accounts: [for (final a in (g['accounts'] as List?) ?? const []) if (a is Map) Account.fromJson(a.cast())],
          ),
    ];
  }

  /// Translated text of a post, in [lang] (an ISO code such as "ar").
  Future<String> translate(String id, String lang) async {
    final j = await post('/api/v1/statuses/$id/translate', {'target_lang': lang});
    return j is Map ? '${j['content'] ?? ''}' : '';
  }

  /// Earlier versions of an edited post, oldest first: (content, when).
  Future<List<({String content, DateTime? at})>> history(String id) async {
    final j = await get('/api/v1/statuses/$id/history');
    return [
      for (final r in (j is List ? j : const []))
        if (r is Map)
          (
            content: '${r['content_html'] ?? r['content'] ?? ''}',
            at: DateTime.tryParse('${r['edited_at'] ?? r['created_at']}')?.toLocal(),
          ),
    ];
  }

  Future<Post> editPost(String id, {required String content, String? spoiler, List<String>? mediaIds}) async {
    final j = await put('/api/v1/statuses/$id', {
      'content': content,
      'status': content,
      'sensitive': spoiler != null && spoiler.isNotEmpty,
      'spoiler_text': spoiler ?? '',
      if (mediaIds != null) 'media_ids': mediaIds,
    });
    return Post.fromJson((j as Map).cast());
  }

  // ---- Polls ------------------------------------------------------------

  /// Choices are 0-based option indices; the answer is the updated poll.
  Future<Poll?> vote(String pollId, List<int> choices) async =>
      Poll.fromJson(await post('/api/v1/polls/$pollId/votes', {'choices': choices}));

  Future<List<Account>> pollVoters(String pollId) async {
    final j = await get('/api/v1/polls/$pollId/voters');
    final l = j is Map ? j['voters'] : j;
    return [for (final a in (l is List ? l : const [])) if (a is Map) Account.fromJson(a.cast())];
  }

  // ---- Moderation (by the user) -----------------------------------------

  Future<void> blockAccount(String id, bool on) => post('/api/v1/accounts/$id/${on ? 'block' : 'unblock'}');
  /// Without [lasting], until it is unmuted.
  Future<void> muteAccount(String id, bool on, {Duration? lasting}) => post('/api/v1/accounts/$id/${on ? 'mute' : 'unmute'}',
      on && lasting != null ? {'expires_at': DateTime.now().add(lasting).toUtc().toIso8601String()} : null);

  /// Hides what the account boosts, and keeps its own posts.
  Future<void> muteBoosts(String id, bool on) => post('/api/v1/accounts/$id/${on ? 'mute_boosts' : 'unmute_boosts'}');
  Future<void> blockDomain(String domain) => post('/api/v1/accounts/domain_blocks', {'domain': domain});

  /// Follows, blocks or mutes ([kind]) many accounts; the server goes through
  /// them after it has answered.
  Future<void> importAccounts(String kind, List<String> accounts) => post('/api/v1/import', {'type': kind, 'data': accounts.join('\n')});

  /// Report categories the server accepts.
  static const reportCategories = ['spam', 'harassment', 'hate_speech', 'illegal', 'misinformation', 'other'];

  Future<void> report({
    required String accountId,
    String? postId,
    required String category,
    String description = '',
    bool forward = false,
    bool blockToo = false,
  }) =>
      post('/api/v1/reports', {
        'reported_id': accountId,
        'account_id': accountId,
        if (postId != null) ...{'target_type': 'post', 'target_id': postId, 'status_ids': [postId]},
        'category': category,
        'description': description,
        'comment': description,
        'forward': forward,
        'block_account': blockToo,
      });

  // ---- Notifications ----------------------------------------------------

  /// [types] filters by type, as the web's tabs do (e.g. follow,follow_request).
  Future<ResultPage<AppNotification>> notifications({String? maxId, List<String>? types}) =>
      list('/api/v1/notifications', AppNotification.fromJson,
          maxId: maxId, query: types == null ? null : {'types': types.join(',')});

  Future<void> markRead(String id) => post('/api/v1/notifications/$id/read');

  Future<AppNotification> notification(String id) async => AppNotification.fromJson(((await get('/api/v1/notifications/$id')) as Map).cast());

  Future<List<AppNotification>> notificationsSince(String? sinceId) async {
    final j = await get('/api/v1/notifications', {'limit': '30', if (sinceId != null) 'since_id': sinceId});
    final raw = j is List ? j : (j is Map && j['data'] is List ? j['data'] as List : const []);
    return raw.whereType<Map>().map((e) => AppNotification.fromJson(e.cast())).toList();
  }

  Future<void> markAllRead() => post('/api/v1/notifications/clear');

  // ---- Search -----------------------------------------------------------

  Future<({List<Account> accounts, List<Post> posts, List<String> tags, List<Group> groups})> search(String q) async {
    final j = await get('/api/v2/search', {'q': q, 'resolve': 'true', 'limit': '20'}).catchError(
        (_) => get('/api/v1/search', {'q': q, 'resolve': 'true', 'limit': '20'}));
    final m = (j as Map);
    List<Map<String, dynamic>> l(String k) => ((m[k] as List?) ?? []).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    return (
      accounts: l('accounts').map(Account.fromJson).toList(),
      posts: (l('statuses').isNotEmpty ? l('statuses') : l('posts')).map(Post.fromJson).toList(),
      tags: ((m['hashtags'] as List?) ?? []).map((t) => t is Map ? '${t['name']}' : '$t').toList(),
      groups: [for (final g in l('groups')) Group.fromJson(g)],
    );
  }

  // ---- Push -------------------------------------------------------------

  Future<void> pushSubscribe(String endpoint, String p256dh, String auth) => post('/api/v1/push/subscription', {
        'subscription': {
          'endpoint': endpoint,
          'keys': {'p256dh': p256dh, 'auth': auth},
        },
        'data': {
          'alerts': {
            'mention': true, 'follow': true, 'favourite': true, 'reblog': true, 'poll': true, 'status': true, //
          },
        },
      });

  Future<void> pushUnsubscribe(String endpoint) => delete('/api/v1/push/subscription', {'endpoint': endpoint});
}
