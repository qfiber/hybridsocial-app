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

/// A role (owner, admin, moderator, editor, bot) or a level of verification
/// (verified_l0 to verified_l3).
class AccountBadge {
  final String type;
  final String? label;
  const AccountBadge(this.type, [this.label]);
}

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
    this.location,
    this.fields = const [],
    this.createdAt,
    this.badges = const [],
  });

  final String? location;
  final List<AccountBadge> badges;

  /// As the website picks them (badges.ts): every role once, then the highest
  /// level only. A level says "verified" by itself, so the mark then goes.
  ({List<AccountBadge> badges, bool verified}) get shownBadges {
    final seen = <String>{};
    final roles = <AccountBadge>[];
    AccountBadge? level;
    for (final b in badges) {
      if (b.type.startsWith('verified_l')) {
        if (level == null || b.type.compareTo(level.type) > 0) level = b;
      } else if (seen.add('${b.type}:${b.label}')) {
        roles.add(b);
      }
    }
    return (badges: [...roles, ?level], verified: isVerified && level == null);
  }

  /// Profile fields (name, value), shown under the bio.
  final List<(String, String)> fields;
  final DateTime? createdAt;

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
        location: _s(j['location']),
        fields: [
          for (final f in (j['profile_fields'] as List?) ?? (j['fields'] as List?) ?? const [])
            if (f is Map && _s(f['name']) != null) (f['name'] as String, '${f['value'] ?? ''}'),
        ],
        createdAt: j['created_at'] == null ? null : DateTime.tryParse('${j['created_at']}')?.toLocal(),
        badges: [
          for (final b in (j['badges'] is List ? j['badges'] as List : const []))
            if (b is Map && _s(b['type']) != null) AccountBadge(b['type'] as String, _s(b['label'])),
        ],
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

/// A photo or video followers can see for 8, 16 or 24 hours.
class Story {
  final String id;
  final String? caption;
  final String mediaUrl;

  /// A picture of a video story; null for older stories and pictures.
  final String? previewUrl;
  final bool isVideo;

  /// The viewer has seen it.
  final bool viewed;
  final int hours;
  final DateTime publishedAt, expiresAt;
  final int viewCount;
  final bool isOwn;

  /// The account's own reaction; changes as it is given and taken back.
  String? reaction;

  Story({
    required this.id,
    required this.mediaUrl,
    required this.publishedAt,
    required this.expiresAt,
    this.caption,
    this.previewUrl,
    this.viewed = false,
    this.isVideo = false,
    this.hours = 24,
    this.viewCount = 0,
    this.isOwn = false,
    this.reaction,
  });

  /// How much of its life is left, from 1 to 0.
  double get left => hours <= 0 ? 0 : (expiresAt.difference(DateTime.now()).inSeconds / (hours * 3600)).clamp(0.0, 1.0);

  factory Story.fromJson(Map<String, dynamic> j) {
    final m = j['media'] is Map ? j['media'] as Map : const {};
    return Story(
      id: '${j['id']}',
      caption: _s(j['caption']),
      mediaUrl: _s(m['url']) ?? '',
      previewUrl: _s(m['preview_url']),
      viewed: _b(j['viewed']),
      isVideo: '${m['content_type']}'.startsWith('video/'),
      hours: j['duration_hours'] == null ? 24 : _i(j['duration_hours']),
      publishedAt: _d(j['published_at']),
      expiresAt: _d(j['expires_at']),
      viewCount: _i(j['view_count']),
      isOwn: _b(j['is_own']),
      reaction: _s(j['user_reaction']),
    );
  }
}

/// One author's stories, oldest first.
class StoryGroup {
  final Account author;
  final List<Story> stories;
  final bool allViewed, isSelf;
  StoryGroup({required this.author, required this.stories, this.allViewed = false, this.isSelf = false});

  factory StoryGroup.fromJson(Map<String, dynamic> j) => StoryGroup(
        author: Account.fromJson((j['identity'] as Map).cast()),
        stories: [for (final s in (j['stories'] as List?) ?? const []) if (s is Map) Story.fromJson(s.cast())],
        allViewed: _b(j['all_viewed']),
        isSelf: _b(j['is_self']),
      );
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

  /// The post that started the conversation; null when this is that post.
  final String? rootId;

  /// The whole conversation for a post that started one, else direct replies.
  int replyCount;
  int boostCount;
  int reactionCount;
  bool isBoosted;
  bool isBookmarked;
  String? myReaction;

  /// Notifications for this thread muted (`is_muted`).
  bool isMuted;
  bool isPinned;
  Poll? poll;

  /// Until when the author may still edit it (`edit_expires_at`).
  final DateTime? editExpiresAt;

  /// When the timeline row is a boost, the account that boosted it.
  final Account? boostedBy;

  /// What the web's post card shows beyond the basics.
  final PostMeta meta;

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
    this.rootId,
    this.replyCount = 0,
    this.boostCount = 0,
    this.reactionCount = 0,
    this.isBoosted = false,
    this.isBookmarked = false,
    this.myReaction,
    this.isMuted = false,
    this.isPinned = false,
    this.poll,
    this.editExpiresAt,
    this.boostedBy,
    this.meta = const PostMeta(),
  });

  /// No deadline means it can always be edited.
  bool get canEdit => editExpiresAt == null || editExpiresAt!.isAfter(DateTime.now());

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
      ..['thread_reply_count'] = replyCount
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
      ..['favourited'] = myReaction != null
      ..['is_muted'] = isMuted
      ..['is_pinned'] = isPinned
      ..['poll'] = poll?.toJson();
    if (meta.imageReplies.isNotEmpty) target['media_reply_counts'] = meta.imageReplies;
    if (meta.imageReactions.isNotEmpty) target['media_reaction_counts'] = meta.imageReactions;
    return out;
  }

  static Post _parse(Map<String, dynamic> j) {
    // Mastodon-style boost: the row wraps the original in `reblog`.
    // The native API's boost entry: {type: boost, account, post}.
    final reblog = j['reblog'] ?? (j['type'] == 'boost' ? j['post'] : null);
    if (reblog is Map) {
      final inner = Post.fromJson(reblog.cast<String, dynamic>());
      return inner._withBooster(Account.fromJson((j['account'] as Map).cast<String, dynamic>()));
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
      rootId: _s(j['root_id']),
      replyCount: _i(j['thread_reply_count'] ?? j['reply_count'] ?? j['replies_count']),
      boostCount: _i(j['boost_count'] ?? j['reblogs_count']),
      reactionCount: _i(j['reaction_count'] ?? j['favourites_count']),
      isBoosted: _b(j['is_boosted']) || _b(j['reblogged']),
      isBookmarked: _b(j['is_bookmarked']) || _b(j['bookmarked']),
      myReaction: _s(j['current_user_reaction']) ?? (_b(j['favourited']) ? 'like' : null),
      isMuted: _b(j['is_muted']) || _b(j['muted']),
      isPinned: _b(j['is_pinned']) || _b(j['pinned']),
      poll: Poll.fromJson(j['poll']),
      editExpiresAt: j['edit_expires_at'] == null ? null : DateTime.tryParse('${j['edit_expires_at']}'),
      boostedBy: j['boosted_by'] is Map ? Account.fromJson((j['boosted_by'] as Map).cast<String, dynamic>()) : null,
      meta: PostMeta.fromJson(j),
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
        rootId: rootId,
        replyCount: replyCount,
        boostCount: boostCount,
        reactionCount: reactionCount,
        isBoosted: isBoosted,
        isBookmarked: isBookmarked,
        myReaction: myReaction,
        isMuted: isMuted,
        isPinned: isPinned,
        poll: poll,
        editExpiresAt: editExpiresAt,
        boostedBy: by,
        meta: meta,
      );
}

/// A poll inside a post (the server's Mastodon-shaped `poll`).
class Poll {
  final String id;
  final DateTime? expiresAt;
  final bool expired, multiple, voted;
  final int votesCount;
  final int? votersCount;
  final List<int> ownVotes;
  final List<(String, int)> options;

  const Poll({
    required this.id,
    this.expiresAt,
    this.expired = false,
    this.multiple = false,
    this.voted = false,
    this.votesCount = 0,
    this.votersCount,
    this.ownVotes = const [],
    this.options = const [],
  });

  bool get closed => expired || (expiresAt != null && expiresAt!.isBefore(DateTime.now()));

  static Poll? fromJson(dynamic j) {
    if (j is! Map || j['id'] == null) return null;
    final opts = <(String, int)>[
      for (final o in (j['options'] as List?) ?? const [])
        if (o is Map) (_s(o['title']) ?? _s(o['text']) ?? '', _i(o['votes_count'])),
    ];
    return Poll(
      id: '${j['id']}',
      expiresAt: j['expires_at'] == null ? null : DateTime.tryParse('${j['expires_at']}')?.toLocal(),
      expired: _b(j['expired']),
      multiple: _b(j['multiple']),
      voted: _b(j['voted']),
      votesCount: _i(j['votes_count']),
      votersCount: j['voters_count'] == null ? null : _i(j['voters_count']),
      ownVotes: [for (final v in (j['own_votes'] as List?) ?? const []) _i(v)],
      options: opts,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'expires_at': expiresAt?.toUtc().toIso8601String(),
        'expired': expired,
        'multiple': multiple,
        'voted': voted,
        'votes_count': votesCount,
        'voters_count': votersCount,
        'own_votes': ownVotes,
        'options': [for (final o in options) {'title': o.$1, 'votes_count': o.$2}],
      };
}

/// A link preview (`card`).
class LinkCard {
  final String url;
  final String? title, description, image, provider;
  const LinkCard({required this.url, this.title, this.description, this.image, this.provider});

  static LinkCard? fromJson(dynamic j) {
    if (j is! Map || _s(j['url']) == null) return null;
    return LinkCard(
      url: j['url'],
      title: _s(j['title']),
      description: _s(j['description']),
      image: _s(j['image']),
      provider: _s(j['provider_name']),
    );
  }

  /// YouTube video id, for a poster with a play button instead of a card.
  String? get youtubeId {
    final u = Uri.tryParse(url);
    if (u == null) return null;
    if (u.host.endsWith('youtu.be')) return u.pathSegments.firstOrNull;
    if (u.host.contains('youtube.com')) {
      if (u.queryParameters['v'] != null) return u.queryParameters['v'];
      final seg = u.pathSegments;
      if (seg.length >= 2 && (seg[0] == 'shorts' || seg[0] == 'embed' || seg[0] == 'live')) return seg[1];
    }
    return null;
  }
}

Map<String, int> _counts(dynamic v) => {if (v is Map) for (final e in v.entries) '${e.key}': _i(e.value)};

/// Post fields the web card uses (frontend/src/lib/api/types.ts Post).
class PostMeta {
  /// Hashtags, shown as chips under the body.
  final List<String> tags;
  final LinkCard? card;

  /// Reactions by type, most first: (type, count).
  final List<(String, int)> reactions;

  /// Why the post is in Trending: a tag, or "account".
  final String? trendingTag;
  final bool trendingAccount;

  /// false only in Trending, when the viewer doesn't follow the author:
  /// the card then shows a Follow chip.
  final bool? viewerFollowsAuthor;
  final String? groupName, pageName;
  final DateTime? lastActivityAt, expiresAt;
  final bool isPinned, repliesLocked;

  /// The viewer may edit, delete and pin it for the page that posted it
  /// (`page.can_edit`): a page's post has the page as its author.
  final bool pageCanEdit;

  /// Where pinning puts it: profile, group or page.
  final String pinScope;

  /// Who this replies to, from `mentions` (acct without the @).
  final String? replyToAcct;

  /// For a reply to one image of a post: the image, and its place from 1.
  final String? imageId;
  final int? imageNumber;

  /// Replies and reactions to each of the post's own images, by media id.
  /// They change as the viewer answers or reacts.
  final Map<String, int> imageReplies, imageReactions;

  const PostMeta({
    this.tags = const [],
    this.card,
    this.reactions = const [],
    this.trendingTag,
    this.trendingAccount = false,
    this.viewerFollowsAuthor,
    this.groupName,
    this.pageName,
    this.pageCanEdit = false,
    this.pinScope = 'profile',
    this.lastActivityAt,
    this.expiresAt,
    this.isPinned = false,
    this.repliesLocked = false,
    this.replyToAcct,
    this.imageId,
    this.imageNumber,
    this.imageReplies = const {},
    this.imageReactions = const {},
  });

  factory PostMeta.fromJson(Map<String, dynamic> j) {
    final reactions = <(String, int)>[];
    for (final r in (j['reactions'] as List?) ?? const []) {
      if (r is Map && _s(r['name']) != null && _i(r['count']) > 0) reactions.add((r['name'], _i(r['count'])));
    }
    reactions.sort((a, b) => b.$2.compareTo(a.$2));
    final tr = j['trending_reason'];
    final replyTo = _s(j['in_reply_to_account_id']);
    String? replyAcct;
    if (replyTo != null) {
      for (final m in (j['mentions'] as List?) ?? const []) {
        if (m is Map && '${m['id']}' == replyTo) replyAcct = _s(m['acct']) ?? _s(m['username']);
      }
    }
    return PostMeta(
      tags: [
        for (final t in (j['tags'] as List?) ?? const [])
          if (t is Map && _s(t['name']) != null) t['name'] as String else if (t is String && t.isNotEmpty) t,
      ],
      card: LinkCard.fromJson(j['card']),
      reactions: reactions,
      trendingTag: tr is Map && tr['type'] == 'tag' ? _s(tr['tag']) : null,
      trendingAccount: tr is Map && tr['type'] == 'account',
      viewerFollowsAuthor: j['viewer_follows_author'] is bool ? j['viewer_follows_author'] as bool : null,
      groupName: j['group'] is Map ? _s(j['group']['name']) : null,
      pageName: j['page'] is Map ? _s(j['page']['name']) : null,
      pageCanEdit: j['page'] is Map && j['page']['can_edit'] == true,
      pinScope: switch (j['pin_scope']) { 'group' => 'group', 'page' => 'page', 'profile' => 'profile', _ => j['group'] is Map ? 'group' : j['page'] is Map ? 'page' : 'profile' },
      lastActivityAt: j['last_activity_at'] == null ? null : DateTime.tryParse('${j['last_activity_at']}')?.toLocal(),
      expiresAt: j['expires_at'] == null ? null : DateTime.tryParse('${j['expires_at']}')?.toLocal(),
      isPinned: _b(j['is_pinned']),
      repliesLocked: j['replies_locked_at'] != null,
      replyToAcct: replyAcct,
      imageId: _s(j['target_media_id']),
      imageNumber: j['target_media_index'] is int ? j['target_media_index'] as int : null,
      imageReplies: _counts(j['media_reply_counts']),
      imageReactions: _counts(j['media_reaction_counts']),
    );
  }
}

class AppNotification {
  final String id;
  final String type;
  final DateTime createdAt;
  bool read;
  final Account? account;
  final Post? post;
  final String? reaction;

  /// What it is about when that isn't a post: a group, a page, a conversation.
  final String? targetType, targetId;

  AppNotification({
    this.targetType,
    this.targetId,
    required this.id,
    required this.type,
    required this.createdAt,
    this.read = false,
    this.account,
    this.post,
    this.reaction,
  });

  /// The server's own JSON, to keep on the device.
  Map<String, dynamic>? raw;

  factory AppNotification.fromJson(Map<String, dynamic> j) => _parse(j)..raw = j;

  static AppNotification _parse(Map<String, dynamic> j) {
    // The live stream calls the account "actor".
    if (j['account'] is! Map && j['actor'] is Map) j = {...j, 'account': j['actor']};
    final p = j['post'] ?? j['status'];
    // The server's native shape sends only a preview of the post
    // ({id, content, media_attachments}) without its author; for replies,
    // mentions and reactions the author is the notification's actor. A post
    // that still can't be read must not drop the whole notification.
    Post? post;
    if (p is Map) {
      final m = <String, dynamic>{for (final e in p.entries) '${e.key}': e.value};
      if (m['account'] is! Map && j['account'] is Map) m['account'] = j['account'];
      try {
        post = Post.fromJson(m);
      } catch (_) {}
    }
    return AppNotification(
      id: '${j['id']}',
      type: _s(j['type']) ?? 'admin',
      createdAt: _d(j['created_at']),
      read: _b(j['read']),
      account: j['account'] is Map ? Account.fromJson((j['account'] as Map).cast<String, dynamic>()) : null,
      post: post,
      reaction: _s(j['reaction_type']) ?? _s(j['emoji']),
      targetType: _s(j['target_type']),
      targetId: _s(j['target_id']),
    );
  }
}

class Relationship {
  final bool following;
  final bool requested;
  final bool followedBy;
  final bool blocking;
  final bool muting;

  /// Null from servers that don't say.
  final bool? mutingBoosts;

  Relationship({this.following = false, this.requested = false, this.followedBy = false, this.blocking = false, this.muting = false, this.mutingBoosts});

  factory Relationship.fromJson(Map<String, dynamic> j) => Relationship(
        following: _b(j['following']),
        requested: _b(j['requested']),
        followedBy: _b(j['followed_by']),
        blocking: _b(j['blocking']),
        muting: _b(j['muting']),
        mutingBoosts: j['muting_boosts'] is bool ? j['muting_boosts'] as bool : null,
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
/// One of a server's rules. [text] and [hint] are in the server's own words;
/// [translations] has both by language code.
class ServerRule {
  final String text, hint;
  final Map<String, dynamic> translations;
  const ServerRule(this.text, {this.hint = '', this.translations = const {}});

  factory ServerRule.fromJson(Map j) => ServerRule(
        _s(j['text']) ?? '',
        hint: _s(j['hint']) ?? '',
        translations: j['translations'] is Map ? (j['translations'] as Map).cast() : const {},
      );

  String? _in(String lang, String part) => translations[lang] is Map ? _s(translations[lang][part]) : null;
  String textIn(String lang) => _in(lang, 'text') ?? text;
  String hintIn(String lang) => _in(lang, 'hint') ?? hint;
}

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

  /// Posts in a row by one author shown before the rest are folded, in the
  /// local feed (an admin's setting); 0 for never.
  final int foldRunsAfter;

  /// Whether Explore has the feed of posts this server's people boosted.
  final bool communityFeed;
  final List<ServerRule> rules;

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
    this.foldRunsAfter = 0,
    this.communityFeed = false,
    this.rules = const [],
  });

  factory ServerInfo.fromJson(String domain, Map<String, dynamic> j) {
    final cfg = (j['configuration'] is Map) ? j['configuration'] as Map : const {};
    final statuses = (cfg['statuses'] is Map) ? cfg['statuses'] as Map : const {};
    final urls = (j['urls'] is Map) ? j['urls'] as Map : const {};
    final pleroma = (j['pleroma'] is Map) ? j['pleroma'] as Map : const {};
    final meta = (pleroma['metadata'] is Map) ? pleroma['metadata'] as Map : const {};
    final stats = (j['stats'] is Map) ? j['stats'] as Map : const {};
    final feeds = (cfg['feeds'] is Map) ? cfg['feeds'] as Map : const {};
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
      foldRunsAfter: _i(feeds['collapse_author_runs_after'] ?? 0),
      communityFeed: _b(feeds['community']),
      rules: [
        for (final r in j['rules'] is List ? j['rules'] as List : const [])
          if (r is Map && _s(r['text']) != null) ServerRule.fromJson(r),
      ],
    );
  }
}

/// What this account sees beyond the basics: its preferences and tier (from
/// /auth/me), the server's premium reactions, and whether it translates.
class Capabilities {
  /// `preferences.reply_layout`: replies as a flat list, not nested.
  final bool flatReplies;

  /// `preferences.auto_play_media`: clips in Streams start by themselves.
  final bool autoplay;

  /// The tier may use premium reactions (`limits.custom_emoji`).
  final bool premiumAllowed;
  final bool translation;
  final List<PremiumReaction> premium;

  /// `preferences.compact_mode`: smaller avatars and tighter cards in feeds.
  final bool compact;

  /// `preferences.feed_algorithm`: the tab Home opens on (0 latest, 1 for
  /// you, 2 top).
  final int homeTab;

  /// Who a new post is for unless changed: public, followers or direct.
  final String visibility;

  /// `preferences.default_language`: what new posts are tagged with, if any.
  final String? language;

  /// Voice messages: whether the tier has them, and their longest.
  final bool voice;
  final Duration voiceMax;

  /// Writing @everyone or @الكل notifies the author's followers here.
  final bool everyone;

  /// Has a role on the server, such as moderator. Only decides what to offer:
  /// the server checks each request.
  final bool staff;
  const Capabilities({this.everyone = false, this.staff = false, this.language, this.compact = false, this.homeTab = 0, this.visibility = 'public', this.voice = false, this.voiceMax = const Duration(minutes: 2), this.flatReplies = false, this.autoplay = true, this.premiumAllowed = false, this.translation = false, this.premium = const []});

  /// From the three raw answers; also how they are cached.
  factory Capabilities.fromJson(Map<String, dynamic> j) {
    Map at(dynamic m, String k) => m is Map && m[k] is Map ? m[k] as Map : const {};
    final list = at(j, 'reactions')['premium'];
    final granted = at(j, 'me')['permissions'];
    return Capabilities(
      everyone: at(at(j, 'instance'), 'everyone_mention')['enabled'] == true,
      staff: at(j, 'me')['is_admin'] == true || (granted is List && granted.isNotEmpty),
      language: _s(at(j['me'], 'preferences')['default_language']),
      compact: at(j['me'], 'preferences')['compact_mode'] == true,
      homeTab: switch (at(j['me'], 'preferences')['feed_algorithm']) { 'algorithmic' => 1, 'trending' => 2, _ => 0 },
      visibility: switch (at(j, 'me')['default_visibility']) { 'followers' => 'followers', 'direct' => 'direct', _ => 'public' },
      voice: at(j['me'], 'limits')['audio_allowed'] == true,
      voiceMax: Duration(seconds: at(j['me'], 'limits')['audio_duration'] is num ? _i(at(j['me'], 'limits')['audio_duration']) : 120),
      flatReplies: at(j['me'], 'preferences')['reply_layout'] == 'flat',
      autoplay: at(j['me'], 'preferences')['auto_play_media'] != false,
      premiumAllowed: at(j['me'], 'limits')['custom_emoji'] == true,
      translation: at(j, 'info')['translation_enabled'] == true,
      premium: [
        for (final r in (list is List ? list : const []))
          if (r is Map && _s(r['shortcode']) != null)
            PremiumReaction(r['shortcode'], character: _s(r['character']), imageUrl: _s(r['image_url'])),
      ],
    );
  }
}

/// A reaction from the server's curated premium set, sent by its shortcode.
class PremiumReaction {
  final String shortcode;
  final String? character, imageUrl;
  const PremiumReaction(this.shortcode, {this.character, this.imageUrl});
}

/// A post waiting for its time (`/api/v1/scheduled_statuses`).
class ScheduledPost {
  final String id, content, visibility;
  final String? spoilerText;
  final DateTime? scheduledAt;
  const ScheduledPost({required this.id, this.content = '', this.visibility = 'public', this.spoilerText, this.scheduledAt});

  factory ScheduledPost.fromJson(Map<String, dynamic> j) => ScheduledPost(
        id: '${j['id']}',
        content: _s(j['content']) ?? '',
        visibility: _s(j['visibility']) ?? 'public',
        spoilerText: _s(j['spoiler_text']),
        scheduledAt: DateTime.tryParse('${j['scheduled_at']}')?.toLocal(),
      );
}

/// Where a post goes when not to the profile: a group, or a page.
class PostTarget {
  final String? groupId, pageId;
  final String name;
  const PostTarget.group(String id, this.name)
      : groupId = id,
        pageId = null;
  const PostTarget.page(String id, this.name)
      : groupId = null,
        pageId = id;
}

/// A post saved on the server to finish later (`/api/v1/drafts`).
class Draft {
  final String id, content, visibility;
  final String? spoilerText, parentId, quoteId;
  final bool sensitive, pollMultiple;
  final List<String> mediaIds, pollOptions;
  final PostTarget? target;
  final DateTime? scheduledAt, pollExpiresAt;
  final DateTime updatedAt;
  const Draft({
    required this.id,
    this.content = '',
    this.visibility = 'public',
    this.spoilerText,
    this.parentId,
    this.quoteId,
    this.sensitive = false,
    this.pollMultiple = false,
    this.mediaIds = const [],
    this.pollOptions = const [],
    this.target,
    this.scheduledAt,
    this.pollExpiresAt,
    required this.updatedAt,
  });

  factory Draft.fromJson(Map<String, dynamic> j) {
    String name(String k) => j[k] is Map ? _s(j[k]['name']) ?? '' : '';
    final group = _s(j['group_id']), page = _s(j['page_id']);
    return Draft(
      id: '${j['id']}',
      content: _s(j['content']) ?? '',
      visibility: _s(j['visibility']) ?? 'public',
      spoilerText: _s(j['spoiler_text']),
      parentId: _s(j['parent_id']),
      quoteId: _s(j['quote_id']),
      sensitive: _b(j['sensitive']),
      pollMultiple: _b(j['poll_multiple']),
      mediaIds: [for (final m in (j['media_ids'] as List?) ?? const []) '$m'],
      pollOptions: [for (final o in (j['poll_options'] as List?) ?? const []) '$o'],
      target: group != null
          ? PostTarget.group(group, name('group'))
          : page != null
              ? PostTarget.page(page, name('page'))
              : null,
      scheduledAt: DateTime.tryParse('${j['scheduled_at']}')?.toLocal(),
      pollExpiresAt: DateTime.tryParse('${j['poll_expires_at']}')?.toLocal(),
      updatedAt: _d(j['updated_at']),
    );
  }
}

/// A group the viewer belongs to, as the share sheet lists it.
class GroupSummary {
  final String id, name;
  final String? avatarUrl;
  final int members;
  const GroupSummary({required this.id, required this.name, this.avatarUrl, this.members = 0});

  factory GroupSummary.fromJson(Map<String, dynamic> j) =>
      GroupSummary(id: '${j['id']}', name: _s(j['name']) ?? '', avatarUrl: _s(j['avatar_url']), members: _i(j['member_count']));
}

/// The account tier's posting limits (`limits` in /api/v1/auth/me).
class ComposeLimits {
  final int chars, media, pollOptions;
  final bool schedule, expiry;

  /// The largest files this account may upload, in megabytes; null if not told.
  final int? imageMb, videoMb;

  /// "none", "basic" or "full": whether the MD toggle shows.
  final String markdown;
  final Duration expiryMin, expiryMax;

  const ComposeLimits({
    this.chars = 5000,
    this.media = 4,
    this.pollOptions = 4,
    this.schedule = false,
    this.expiry = false,
    this.imageMb,
    this.videoMb,
    this.markdown = 'basic',
    this.expiryMin = const Duration(minutes: 5),
    this.expiryMax = const Duration(days: 365),
  });

  factory ComposeLimits.fromJson(Map<String, dynamic> j) {
    final l = j['limits'] is Map ? (j['limits'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final b = j['post_expiry_bounds'] is Map ? j['post_expiry_bounds'] as Map : const {};
    return ComposeLimits(
      chars: l['char_limit'] == null ? 5000 : _i(l['char_limit']),
      media: l['media_per_post'] == null ? 4 : _i(l['media_per_post']),
      pollOptions: l['poll_options'] == null ? 4 : _i(l['poll_options']),
      schedule: _b(l['scheduled_posts']),
      expiry: _b(l['post_expiry']),
      imageMb: l['image_size_mb'] == null ? null : _i(l['image_size_mb']),
      videoMb: l['video_size_mb'] == null ? null : _i(l['video_size_mb']),
      markdown: _s(l['markdown']) ?? 'basic',
      expiryMin: Duration(seconds: b['min'] == null ? 300 : _i(b['min'])),
      expiryMax: Duration(seconds: b['max'] == null ? 365 * 86400 : _i(b['max'])),
    );
  }
}

/// One page of results plus the cursor for the next one (from the Link header).
class ResultPage<T> {
  final List<T> items;
  final String? nextMaxId;
  ResultPage(this.items, this.nextMaxId);
}
