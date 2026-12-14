// Data models for the HybridSocial API.
//
// The server speaks its own JSON shape (handle, display_name, avatar_url,
// content_html, boost_count …) and also keeps Mastodon names in places
// (acct, reblogs_count, favourited …). Every parser here accepts both, so
// the app keeps working if the server adds or renames a Mastodon alias.

String? _s(dynamic v) => v is String && v.isNotEmpty ? v : null;
int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('$v') ?? 0);
bool _b(dynamic v) => v == true;
DateTime _d(dynamic v) => DateTime.tryParse('${v ?? ''}')?.toLocal() ?? DateTime.now();

class Account {
  final String id;
  final String handle; // local part, or user@domain for remote accounts
  final String? displayName;
  final String? avatarUrl;
  final String? headerUrl;
  final String? bioHtml;
  final String? url;
  final String? domain;
  final bool isLocked;
  final bool isBot;
  final bool isVerified;
  final String type; // user | bot | group | page
  final int? followersCount;
  final int? followingCount;
  final int postCount;

  Account({
    required this.id,
    required this.handle,
    this.displayName,
    this.avatarUrl,
    this.headerUrl,
    this.bioHtml,
    this.url,
    this.domain,
    this.isLocked = false,
    this.isBot = false,
    this.isVerified = false,
    this.type = 'user',
    this.followersCount,
    this.followingCount,
    this.postCount = 0,
  });

  String get name => (displayName?.trim().isNotEmpty ?? false) ? displayName!.trim() : handle;

  /// "@handle" for local accounts, "@handle@domain" for remote ones.
  String get acct {
    if (handle.contains('@') || domain == null) return '@$handle';
    return '@$handle@$domain';
  }

  factory Account.fromJson(Map<String, dynamic> j) => Account(
        id: '${j['id']}',
        handle: _s(j['acct']) ?? _s(j['handle']) ?? _s(j['username']) ?? '',
        displayName: _s(j['display_name']),
        avatarUrl: _s(j['avatar_url']) ?? _s(j['avatar']),
        headerUrl: _s(j['header_url']) ?? _s(j['header']),
        bioHtml: _s(j['bio_html']) ?? _s(j['note']) ?? _s(j['bio']),
        url: _s(j['url']),
        domain: _s(j['domain']),
        isLocked: _b(j['is_locked']) || _b(j['locked']),
        isBot: _b(j['is_bot']) || _b(j['bot']),
        isVerified: _b(j['is_verified']),
        type: _s(j['type']) ?? 'user',
        followersCount: j['followers_count'] == null ? null : _i(j['followers_count']),
        followingCount: j['following_count'] == null ? null : _i(j['following_count']),
        postCount: _i(j['post_count'] ?? j['statuses_count']),
      );
}

class Media {
  final String id;
  final String type; // image | video | gifv | audio | unknown
  final String url;
  final String? previewUrl;
  final String? description;
  final double? aspect;

  Media({required this.id, required this.type, required this.url, this.previewUrl, this.description, this.aspect});

  bool get isImage => type == 'image' || type == 'gifv';

  factory Media.fromJson(Map<String, dynamic> j) {
    double? aspect;
    final orig = (j['meta'] is Map) ? (j['meta']['original'] ?? j['meta']['small']) : null;
    if (orig is Map && orig['width'] != null && orig['height'] != null) {
      final w = _i(orig['width']), h = _i(orig['height']);
      if (w > 0 && h > 0) aspect = w / h;
    }
    return Media(
      id: '${j['id']}',
      type: _s(j['type']) ?? 'unknown',
      url: _s(j['url']) ?? _s(j['remote_url']) ?? '',
      previewUrl: _s(j['preview_url']),
      description: _s(j['description']),
      aspect: aspect,
    );
  }
}

class Post {
  final String id;
  final String? url;
  final String contentHtml;
  final String? spoilerText;
  final bool sensitive;
  final String visibility;
  final DateTime createdAt;
  final DateTime? editedAt;
  final Account account;
  final List<Media> media;
  final Post? quote;
  final String? parentId;
  int replyCount;
  int boostCount;
  int reactionCount;
  bool isBoosted;
  bool isBookmarked;
  String? myReaction;

  /// When the timeline row is a boost, the account that boosted it.
  final Account? boostedBy;

  Post({
    required this.id,
    this.url,
    required this.contentHtml,
    this.spoilerText,
    this.sensitive = false,
    this.visibility = 'public',
    required this.createdAt,
    this.editedAt,
    required this.account,
    this.media = const [],
    this.quote,
    this.parentId,
    this.replyCount = 0,
    this.boostCount = 0,
    this.reactionCount = 0,
    this.isBoosted = false,
    this.isBookmarked = false,
    this.myReaction,
    this.boostedBy,
  });

  /// The JSON this post was parsed from, kept so the feed can be stored
  /// in the local database and parsed again the same way.
  Map<String, dynamic>? raw;

  factory Post.fromJson(Map<String, dynamic> j) => _parse(j)..raw = j;

  /// [raw] with the counters and toggles the user may have changed since.
  Map<String, dynamic>? toCache() {
    final r = raw;
    if (r == null) return null;
    final out = Map<String, dynamic>.of(r);
    var target = out;
    if (out['reblog'] is Map) {
      target = Map<String, dynamic>.of((out['reblog'] as Map).cast());
      out['reblog'] = target;
    }
    target
      ..['reply_count'] = replyCount
      ..['replies_count'] = replyCount
      ..['boost_count'] = boostCount
      ..['reblogs_count'] = boostCount
      ..['reaction_count'] = reactionCount
      ..['favourites_count'] = reactionCount
      ..['is_boosted'] = isBoosted
      ..['reblogged'] = isBoosted
      ..['is_bookmarked'] = isBookmarked
      ..['bookmarked'] = isBookmarked
      ..['current_user_reaction'] = myReaction
      ..['favourited'] = myReaction != null;
    return out;
  }

  static Post _parse(Map<String, dynamic> j) {
    // Mastodon-style boost: the row wraps the original in `reblog`.
    final reblog = j['reblog'];
    if (reblog is Map<String, dynamic>) {
      final inner = Post.fromJson(reblog);
      return inner._withBooster(Account.fromJson(j['account']));
    }
    final html = _s(j['content_html']) ?? _s(j['content']) ?? '';
    return Post(
      id: '${j['id']}',
      url: _s(j['url']) ?? _s(j['uri']),
      contentHtml: html,
      spoilerText: _s(j['spoiler_text']),
      sensitive: _b(j['sensitive']),
      visibility: _s(j['visibility']) ?? 'public',
      createdAt: _d(j['created_at']),
      editedAt: j['edited_at'] == null ? null : _d(j['edited_at']),
      account: Account.fromJson((j['account'] as Map).cast<String, dynamic>()),
      media: ((j['media_attachments'] as List?) ?? [])
          .whereType<Map>()
          .map((m) => Media.fromJson(m.cast<String, dynamic>()))
          .toList(),
      quote: j['quote'] is Map ? Post.fromJson((j['quote'] as Map).cast<String, dynamic>()) : null,
      parentId: _s(j['parent_id']) ?? _s(j['in_reply_to_id']),
      replyCount: _i(j['reply_count'] ?? j['replies_count']),
      boostCount: _i(j['boost_count'] ?? j['reblogs_count']),
      reactionCount: _i(j['reaction_count'] ?? j['favourites_count']),
      isBoosted: _b(j['is_boosted']) || _b(j['reblogged']),
      isBookmarked: _b(j['is_bookmarked']) || _b(j['bookmarked']),
      myReaction: _s(j['current_user_reaction']) ?? (_b(j['favourited']) ? 'like' : null),
      boostedBy: j['boosted_by'] is Map ? Account.fromJson((j['boosted_by'] as Map).cast<String, dynamic>()) : null,
    );
  }

  Post _withBooster(Account by) => Post(
        id: id,
        url: url,
        contentHtml: contentHtml,
        spoilerText: spoilerText,
        sensitive: sensitive,
        visibility: visibility,
        createdAt: createdAt,
        editedAt: editedAt,
        account: account,
        media: media,
        quote: quote,
        parentId: parentId,
        replyCount: replyCount,
        boostCount: boostCount,
        reactionCount: reactionCount,
        isBoosted: isBoosted,
        isBookmarked: isBookmarked,
        myReaction: myReaction,
        boostedBy: by,
      );
}

class AppNotification {
  final String id;
  final String type;
  final DateTime createdAt;
  final bool read;
  final Account? account;
  final Post? post;
  final String? reaction;

  AppNotification({
    required this.id,
    required this.type,
    required this.createdAt,
    this.read = false,
    this.account,
    this.post,
    this.reaction,
  });

  factory AppNotification.fromJson(Map<String, dynamic> j) {
    final p = j['post'] ?? j['status'];
    return AppNotification(
      id: '${j['id']}',
      type: _s(j['type']) ?? 'admin',
      createdAt: _d(j['created_at']),
      read: _b(j['read']),
      account: j['account'] is Map ? Account.fromJson((j['account'] as Map).cast<String, dynamic>()) : null,
      post: p is Map ? Post.fromJson(p.cast<String, dynamic>()) : null,
      reaction: _s(j['reaction_type']) ?? _s(j['emoji']),
    );
  }
}

class Relationship {
  final bool following;
  final bool requested;
  final bool followedBy;
  final bool blocking;
  final bool muting;

  Relationship({this.following = false, this.requested = false, this.followedBy = false, this.blocking = false, this.muting = false});

  factory Relationship.fromJson(Map<String, dynamic> j) => Relationship(
        following: _b(j['following']),
        requested: _b(j['requested']),
        followedBy: _b(j['followed_by']),
        blocking: _b(j['blocking']),
        muting: _b(j['muting']),
      );
}

/// The server's visual identity as published in `/api/v1/instance` → `theme`.
/// Only keys the operator has set are present; everything else is null and
/// the app keeps its own default for it.
class ServerTheme {
  final Map<String, String> raw;
  ServerTheme(this.raw);

  factory ServerTheme.fromJson(dynamic j) {
    if (j is! Map) return ServerTheme(const {});
    final m = <String, String>{};
    j.forEach((k, v) {
      if (v is String && v.isNotEmpty) m['$k'] = v;
    });
    return ServerTheme(m);
  }

  String? operator [](String k) => raw[k];
  String? get logoUrl => raw['logo_url'];
  String? get darkLogoUrl => raw['dark_logo_url'];
  String? get faviconUrl => raw['favicon_url'];
  String get mode => raw['mode'] ?? 'auto';
  bool get isEmpty => raw.isEmpty;

  Map<String, dynamic> toJson() => raw;
}

/// What the app needs to know about a server, from `/api/v1/instance`.
class ServerInfo {
  final String domain;
  final String title;
  final String? description;
  final String? thumbnail;
  final bool registrationsOpen;
  final int maxPostLength;
  final String? vapidKey;
  final ServerTheme theme;
  final List<String> languages;
  final int? users;

  ServerInfo({
    required this.domain,
    required this.title,
    this.description,
    this.thumbnail,
    this.registrationsOpen = false,
    this.maxPostLength = 500,
    this.vapidKey,
    required this.theme,
    this.languages = const [],
    this.users,
  });

  factory ServerInfo.fromJson(String domain, Map<String, dynamic> j) {
    final cfg = (j['configuration'] is Map) ? j['configuration'] as Map : const {};
    final statuses = (cfg['statuses'] is Map) ? cfg['statuses'] as Map : const {};
    final urls = (j['urls'] is Map) ? j['urls'] as Map : const {};
    final pleroma = (j['pleroma'] is Map) ? j['pleroma'] as Map : const {};
    final meta = (pleroma['metadata'] is Map) ? pleroma['metadata'] as Map : const {};
    final stats = (j['stats'] is Map) ? j['stats'] as Map : const {};
    final thumb = j['thumbnail'];
    return ServerInfo(
      domain: domain,
      title: _s(j['title']) ?? domain,
      description: _s(j['short_description']) ?? _s(j['description']),
      thumbnail: (thumb is String ? _s(thumb) : (thumb is Map ? _s(thumb['url']) : null)) ?? _s(j['og_image_url']),
      registrationsOpen: _b(j['registrations']) || _b(j['registrations_open']) ||
          (j['registrations'] is Map && _b(j['registrations']['enabled'])),
      maxPostLength: _i(j['max_toot_chars'] ?? statuses['max_characters'] ?? j['max_post_length'] ?? 500),
      vapidKey: _s(j['vapid_public_key']) ?? _s(pleroma['vapid_public_key']) ?? _s(meta['vapid_public_key']) ?? _s((j['vapid'] is Map) ? j['vapid']['public_key'] : null) ?? _s(urls['vapid']),
      theme: ServerTheme.fromJson(j['theme']),
      languages: ((j['languages'] as List?) ?? []).map((e) => '$e').toList(),
      users: stats['user_count'] == null ? null : _i(stats['user_count']),
    );
  }
}

/// One page of results plus the cursor for the next one (from the Link header).
class ResultPage<T> {
  final List<T> items;
  final String? nextMaxId;
  ResultPage(this.items, this.nextMaxId);
}
