// Settings, lists, messages, groups and pages: the data and the calls behind
// the pages that came with phase 4 of the roadmap.
import 'api.dart';
import 'filters.dart';
import 'models.dart';

String? _s(dynamic v) => v is String && v.isNotEmpty ? v : null;
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
DateTime? _t(dynamic v) => DateTime.tryParse('${v ?? ''}')?.toLocal();
Map<String, dynamic> _m(dynamic v) => v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
Account? _a(dynamic v) => v is Map ? Account.fromJson(v.cast()) : null;

/// The rows of an answer, whether a bare list or `{data: […]}`.
List<Map<String, dynamic>> rows(dynamic j) {
  final l = j is List ? j : (j is Map && j['data'] is List ? j['data'] as List : const []);
  return [for (final e in l) if (e is Map) e.cast<String, dynamic>()];
}

// ---- Messages ---------------------------------------------------------------

class Conversation {
  final String id;
  final bool isGroup, accepted, federated;
  final String? createdById;

  /// Everyone in it, the viewer too; an [Account]'s id is the identity's.
  final List<Account> people;

  /// Whose notifications are off.
  final Set<String> muted;
  int unread;
  String lastText;
  String? lastMediaType, lastSenderId;
  DateTime updatedAt;

  Conversation({
    required this.id,
    this.isGroup = false,
    this.accepted = true,
    this.federated = false,
    this.createdById,
    this.people = const [],
    this.muted = const {},
    this.unread = 0,
    this.lastText = '',
    this.lastMediaType,
    this.lastSenderId,
    required this.updatedAt,
  });

  /// The server's own JSON, to keep on the device.
  Map<String, dynamic>? raw;

  factory Conversation.fromJson(Map<String, dynamic> j) => _parse(j)..raw = j;

  static Conversation _parse(Map<String, dynamic> j) {
    final last = _m(j['last_message']);
    final people = [for (final p in rows(j['participants'])) if (p['left_at'] == null) p];
    return Conversation(
      id: '${j['id']}',
      isGroup: j['type'] == 'group_dm',
      accepted: j['accepted'] != false,
      federated: j['encryption_status'] == 'federated',
      createdById: _s(j['created_by_id']),
      // The row's own id is the participation's, not the person's.
      people: [for (final p in people) Account.fromJson({...p, 'id': p['identity_id']})],
      muted: {for (final p in people) if (p['notifications_enabled'] == false) '${p['identity_id']}'},
      unread: _i(j['unread_count']),
      lastText: _s(last['content']) ?? '',
      lastMediaType: _s(last['media_type']),
      lastSenderId: _s(last['sender_id']),
      updatedAt: _t(last['created_at']) ?? _t(j['updated_at']) ?? DateTime.now(),
    );
  }

  List<Account> others(String me) => [for (final p in people) if (p.id != me) p];

  /// A request from someone else that the viewer hasn't accepted.
  bool isRequestFor(String me) => !accepted && createdById != me;

  String title(String me) {
    final o = others(me);
    return o.isEmpty ? (people.firstOrNull?.name ?? '') : o.map((p) => p.name).join('، ');
  }
}

/// A reaction's code ("like", "love" …) and who left it.
typedef MessageReaction = ({String emoji, int count, Set<String> by});

class ChatMessage {
  final String id;
  final String? replyToId;
  final Account? sender;
  String text;
  final List<Media> media;
  List<MessageReaction> reactions;

  /// sent, delivered or read; only on the viewer's own messages.
  String? get delivery => _delivery;
  String? _delivery;
  set delivery(String? v) {
    _delivery = v;
    raw?['delivery_status'] = v; // the copy on the device too
  }

  final DateTime createdAt;
  DateTime? editedAt;

  ChatMessage({
    required this.id,
    this.replyToId,
    this.sender,
    this.text = '',
    this.media = const [],
    this.reactions = const [],
    String? delivery,
    required this.createdAt,
    this.editedAt,
  }) : _delivery = delivery;

  /// The server's own JSON, to keep on the device.
  Map<String, dynamic>? raw;

  factory ChatMessage.fromJson(Map<String, dynamic> j) => _parse(j)..raw = j;

  static ChatMessage _parse(Map<String, dynamic> j) => ChatMessage(
        id: '${j['id']}',
        replyToId: _s(j['reply_to_id']),
        sender: _a(j['sender']),
        text: _s(j['content']) ?? '',
        media: [for (final m in rows(j['media_attachments'])) Media.fromJson(m)],
        reactions: parseReactions(j['reactions']),
        delivery: _s(j['delivery_status']),
        createdAt: _t(j['created_at']) ?? DateTime.now(),
        editedAt: _t(j['edited_at']),
      );

  static List<MessageReaction> parseReactions(dynamic v) => [
        for (final r in rows(v))
          if (_s(r['emoji']) != null)
            (
              emoji: r['emoji'] as String,
              count: _i(r['count']),
              by: {for (final a in (r['accounts'] as List?) ?? const []) a is Map ? '${a['id'] ?? a['identity_id']}' : '$a'},
            ),
      ];
}

// ---- Lists ------------------------------------------------------------------

class UserList {
  final String id, name;
  final int members;
  const UserList({required this.id, required this.name, this.members = 0});
  factory UserList.fromJson(Map<String, dynamic> j) => UserList(id: '${j['id']}', name: _s(j['name']) ?? '', members: _i(j['member_count']));
}

// ---- Groups -----------------------------------------------------------------

class Group {
  final String id, name, description, visibility, joinPolicy, federation;
  final String? avatarUrl, headerUrl, createdBy, handle;
  final int members, posts;
  final bool isMember;

  /// owner, admin, moderator or member; null for someone who isn't in it.
  final String? role;

  /// Asked to join and not answered yet.
  final bool pending;
  final DateTime? createdAt;
  const Group({
    required this.id,
    required this.name,
    this.description = '',
    this.visibility = 'public',
    this.joinPolicy = 'open',
    this.federation = 'local_only',
    this.avatarUrl,
    this.headerUrl,
    this.createdBy,
    this.handle,
    this.members = 0,
    this.posts = 0,
    this.isMember = false,
    this.role,
    this.pending = false,
    this.createdAt,
  });

  factory Group.fromJson(Map<String, dynamic> j) {
    final role = _s(j['role']);
    final request = j['pending_request'];
    return Group(
      id: '${j['id']}',
      name: _s(j['name']) ?? '',
      description: _s(j['description']) ?? '',
      visibility: _s(j['visibility']) ?? 'public',
      joinPolicy: _s(j['join_policy']) ?? 'open',
      federation: _s(j['federation_mode']) ?? 'local_only',
      avatarUrl: _s(j['avatar_url']),
      headerUrl: _s(j['header_url']),
      createdBy: _s(j['created_by']),
      handle: _s(_m(j['identity'])['acct']) ?? _s(_m(j['identity'])['handle']),
      members: _i(j['member_count']),
      posts: _i(j['post_count']),
      isMember: j['is_member'] == true,
      role: j['is_member'] == true ? role : null,
      // "member:pending" is how the server marks a membership not approved yet.
      pending: request == true || request is Map || (role?.endsWith(':pending') ?? false),
      createdAt: _t(j['created_at']),
    );
  }

  bool get canManage => role == 'owner' || role == 'admin';
  bool get canModerate => canManage || role == 'moderator';
}

class GroupMember {
  /// The membership's id, which the member routes take; not the account's.
  final String id, role;
  final Account? account;
  final List<String> restrictions;
  final DateTime? until;
  const GroupMember({required this.id, required this.role, this.account, this.restrictions = const [], this.until});
  factory GroupMember.fromJson(Map<String, dynamic> j) => GroupMember(
        id: '${j['id']}',
        role: _s(j['role']) ?? 'member',
        account: _a(j['account']),
        restrictions: [for (final r in (j['restrictions'] as List?) ?? const []) '$r'],
        until: _t(j['restricted_until']),
      );
}

class GroupApplication {
  final String id, status;
  final Account? account;
  final List<(String, String)> answers;
  const GroupApplication({required this.id, this.status = 'pending', this.account, this.answers = const []});
  factory GroupApplication.fromJson(Map<String, dynamic> j) {
    final a = j['answers'];
    return GroupApplication(
      id: '${j['id']}',
      status: _s(j['status']) ?? 'pending',
      account: _a(j['account']),
      answers: [
        for (final x in rows(a)) ('${x['question'] ?? ''}', '${x['answer'] ?? ''}'),
        if (a is Map) for (final e in a.entries) ('${e.key}', '${e.value}'),
      ],
    );
  }
}

/// An invitation to a group, or to manage a page.
class Invite {
  final String id, status;
  final String? pageId;
  final Account? invited, inviter;
  const Invite({required this.id, this.status = 'pending', this.pageId, this.invited, this.inviter});
  factory Invite.fromJson(Map<String, dynamic> j) =>
      Invite(id: '${j['id']}', status: _s(j['status']) ?? 'pending', pageId: _s(j['page_id']), invited: _a(j['invited']), inviter: _a(j['inviter']));
}

class GroupReport {
  final String id, category, description, status;
  final String? targetType, targetId;
  final Account? reporter, reported;
  final bool escalated;
  const GroupReport({required this.id, this.category = '', this.description = '', this.status = '', this.targetType, this.targetId, this.reporter, this.reported, this.escalated = false});
  factory GroupReport.fromJson(Map<String, dynamic> j) => GroupReport(
        id: '${j['id']}',
        category: _s(j['category']) ?? '',
        description: _s(j['description']) ?? '',
        status: _s(j['status']) ?? '',
        targetType: _s(j['target_type']),
        targetId: _s(j['target_id']),
        reporter: _a(j['reporter']),
        reported: _a(j['reported']),
        escalated: j['escalated_at'] != null,
      );
}

typedef Screening = ({List<String> questions, int minAgeDays, bool needPicture});

// ---- Pages ------------------------------------------------------------------

class SocialPage {
  final String id, handle, name, bio;
  final String? avatarUrl, headerUrl, role, website, category;
  final int followers;
  final bool isFollowing;
  final DateTime? createdAt;

  /// The page's own look, over its picture and banner. [color] is as the
  /// server keeps it, such as "#336699".
  final String? logoUrl, coverUrl, color;
  const SocialPage({this.logoUrl, this.coverUrl, this.color, required this.id, required this.handle, required this.name, this.bio = '', this.avatarUrl, this.headerUrl, this.role, this.website, this.category, this.followers = 0, this.isFollowing = false, this.createdAt});

  factory SocialPage.fromJson(Map<String, dynamic> j) {
    final org = _m(j['organization']), look = _m(j['branding']);
    final handle = _s(j['handle']) ?? '';
    return SocialPage(
      id: '${j['id']}',
      handle: handle,
      name: _s(j['display_name']) ?? handle,
      bio: _s(j['bio']) ?? '',
      avatarUrl: _s(j['avatar_url']),
      headerUrl: _s(j['header_url']),
      role: _s(j['viewer_role']),
      website: _s(org['website']),
      category: _s(org['category']),
      followers: _i(j['followers_count']),
      isFollowing: j['is_following'] == true,
      createdAt: _t(j['created_at']),
      logoUrl: _s(look['logo_url']),
      coverUrl: _s(look['cover_image_url']),
      color: _s(look['theme_color']),
    );
  }

  bool get canManage => role == 'owner' || role == 'admin';
  bool get canPost => canManage || role == 'editor';
}

class PageRole {
  final String id, role;
  final Account? account;
  const PageRole({required this.id, required this.role, this.account});
  factory PageRole.fromJson(Map<String, dynamic> j) => PageRole(id: '${j['id']}', role: _s(j['role']) ?? '', account: _a(j['identity']));
}

// ---- Calls ------------------------------------------------------------------

extension SettingsApi on Api {
  /// The account with everything its settings pages edit.
  Future<Map<String, dynamic>> myProfile() async => _m(await get('/api/v1/auth/me'));
  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> changes) async => _m(await patch('/api/v1/accounts/update_credentials', changes));

  Future<Map<String, dynamic>> serverDetails() async => _m(await get('/api/v1/instance/info'));

  Future<Map<String, Map<String, bool>>> notificationPrefs() async {
    final j = _m(await get('/api/v1/notification_preferences'));
    return {
      for (final e in j.entries)
        if (e.value is Map) e.key: {for (final c in ['in_app', 'push', 'email']) c: (e.value as Map)[c] == true},
    };
  }

  Future<void> setNotificationPref(String type, Map<String, bool> channels) => patch('/api/v1/notification_preferences', {'type': type, ...channels});

  Future<({String from, bool groups})> messagePrefs() async {
    final j = _m(await get('/api/v1/dm_preferences'));
    return (from: _s(j['allow_dms_from']) ?? 'everyone', groups: j['allow_group_dms'] != false);
  }

  Future<void> setMessagePrefs(Map<String, dynamic> changes) => patch('/api/v1/dm_preferences', changes);

  Future<List<ContentFilter>> filters() async => [for (final f in rows(await get('/api/v1/accounts/filters'))) ContentFilter.fromJson(f)];

  Future<void> saveFilter(ContentFilter f) {
    final body = {
      'phrase': f.phrase,
      'action': f.hide ? 'hide' : 'warn',
      'whole_word': f.wholeWord,
      'context': f.contexts,
      'expires_at': f.expiresAt?.toUtc().toIso8601String(),
    };
    return f.id.isEmpty ? post('/api/v1/accounts/filters', body) : put('/api/v1/accounts/filters/${f.id}', body);
  }

  Future<void> deleteFilter(String id) => delete('/api/v1/accounts/filters/$id');

  Future<List<String>> followedTags() async {
    final j = await get('/api/v1/accounts/followed_tags');
    return [for (final t in (j is List ? j : const [])) t is Map ? '${t['name']}' : '$t'];
  }

  Future<List<Account>> blockedAccounts() async => [for (final a in rows(await get('/api/v1/accounts/blocks'))) Account.fromJson(a)];

  Future<List<(Account, DateTime?)>> mutedAccounts() async =>
      [for (final a in rows(await get('/api/v1/accounts/mutes'))) (Account.fromJson(a), _t(a['muted_until']))];

  Future<List<String>> blockedDomains() async {
    final j = await get('/api/v1/accounts/domain_blocks');
    return [for (final d in (j is List ? j : const [])) d is Map ? '${d['domain']}' : '$d'];
  }

  Future<void> unblockDomain(String domain) => delete('/api/v1/accounts/domain_blocks', null, {'domain': domain});

  Future<List<({String id, Account account})>> followRequests() async => [
        for (final r in rows(await get('/api/v1/accounts/follow_requests')))
          if (r['account'] is Map) (id: '${r['id']}', account: Account.fromJson(_m(r['account']))),
      ];

  Future<void> answerFollowRequest(String id, bool accept) => post('/api/v1/follow_requests/$id/${accept ? 'authorize' : 'reject'}');

  Future<List<Account>> connections(String id, {required bool followers}) async =>
      [for (final a in rows(await get('/api/v1/accounts/$id/${followers ? 'followers' : 'following'}', {'limit': '40'}))) Account.fromJson(a)];

  /// One page of who follows [id], or whom it follows. The server counts by
  /// offset, so the next page's mark is how many came before it.
  Future<ResultPage<Account>> connectionsPage(String id, {required bool followers, String? after}) async {
    const limit = 40;
    final from = int.tryParse(after ?? '') ?? 0;
    final l = rows(await get('/api/v1/accounts/$id/${followers ? 'followers' : 'following'}', {'limit': '$limit', 'offset': '$from'}));
    return ResultPage([for (final a in l) Account.fromJson(a)], l.length < limit ? null : '${from + l.length}');
  }

  /// What the server's team wants everyone to read, newest first.
  Future<List<({String id, String text})>> announcements() async => [
        for (final a in rows(await get('/api/v1/announcements')))
          if ('${a['content'] ?? ''}'.trim().isNotEmpty) (id: '${a['id']}', text: '${a['content']}'.trim()),
      ];

  Future<List<Account>> findAccounts(String q) async {
    final j = _m(await get('/api/v1/search', {'q': q, 'type': 'accounts', 'limit': '12', 'resolve': 'true'}));
    return [for (final a in rows(j['accounts'])) Account.fromJson(a)];
  }

  /// People the server's team suggests to follow.
  Future<List<Account>> suggestedAccounts() async => [for (final a in rows(await get('/api/v1/accounts/suggestions'))) Account.fromJson(a)];

  /// Who joined this server last, of those who agreed to be listed.
  Future<List<Account>> newMembers({int limit = 10}) async =>
      [for (final a in rows(await get('/api/v1/directory/new', {'limit': '$limit'}))) Account.fromJson(a)];

  /// Those the viewer follows who follow [id]; the server gives five at most.
  Future<List<Account>> familiarFollowers(String id) async =>
      [for (final a in rows(await get('/api/v1/accounts/$id/familiar_followers'))) Account.fromJson(a)];

  /// The hashtags most used now.
  Future<List<({String name, int posts})>> trendingTags({int limit = 10}) async => [
        for (final t in rows(await get('/api/v1/trends/tags', {'limit': '$limit'})))
          if (_s(t['name']) != null) (name: t['name'] as String, posts: _i(_m(t['metadata'])['post_count'])),
      ];

  /// The account behind "name" or "name@server", fetched from its server
  /// when this one doesn't know it yet. Null when there is none.
  Future<Account?> accountByAcct(String acct) async {
    try {
      return Account.fromJson(_m(await get('/api/v1/accounts/lookup', {'handle': acct})));
    } on ApiException catch (e) {
      if (e.status != 404 || !acct.contains('@')) rethrow;
    }
    final want = acct.toLowerCase();
    for (final a in await findAccounts('@$acct')) {
      if (a.acct.toLowerCase().replaceFirst('@', '') == want) return a;
    }
    return null;
  }

  /// Whether a handle is free: nobody answers to it.
  Future<bool> handleFree(String handle) async {
    try {
      await get('/api/v1/accounts/lookup', {'handle': handle});
      return false;
    } on ApiException catch (e) {
      if (e.status == 404) return true;
      rethrow;
    }
  }
}

extension ListsApi on Api {
  Future<List<UserList>> lists() async => [for (final l in rows(await get('/api/v1/lists'))) UserList.fromJson(l)];
  Future<void> createList(String name) => post('/api/v1/lists', {'name': name});
  Future<void> renameList(String id, String name) => patch('/api/v1/lists/$id', {'name': name});
  Future<void> deleteList(String id) => delete('/api/v1/lists/$id');
  Future<List<Account>> listMembers(String id) async => [for (final a in rows(await get('/api/v1/lists/$id/accounts'))) Account.fromJson(a)];
  Future<void> addToList(String id, String account) => post('/api/v1/lists/$id/accounts', {'account_ids': [account]});
  Future<void> removeFromList(String id, String account) => delete('/api/v1/lists/$id/accounts', null, {'account_ids': [account]});
  Future<ResultPage<Post>> listTimeline(String id, {String? maxId}) => list('/api/v1/timelines/list/$id', Post.fromJson, maxId: maxId);
}

extension MessagesApi on Api {
  static const _c = '/api/v1/conversations';
  static const pageSize = 40;

  Future<List<Conversation>> conversations({int offset = 0}) async =>
      [for (final c in rows(await get(_c, {'limit': '$pageSize', 'offset': '$offset'}))) Conversation.fromJson(c)];
  Future<Conversation> conversation(String id) async => Conversation.fromJson(_m(await get('$_c/$id')));
  Future<Conversation> startConversation(List<String> accounts) async => Conversation.fromJson(_m(await post(_c, {'recipient_ids': accounts})));
  Future<void> deleteConversation(String id) => delete('$_c/$id');

  /// Newest first.
  Future<List<ChatMessage>> messages(String id, {int offset = 0}) async =>
      [for (final m in rows(await get('$_c/$id/messages', {'limit': '$pageSize', 'offset': '$offset'}))) ChatMessage.fromJson(m)];
  Future<ChatMessage> sendMessage(String id, {String text = '', String? mediaId, String? replyToId, String? key}) async => ChatMessage.fromJson(_m(await post('$_c/$id/messages', {
        'content': text,
        if (mediaId != null) 'media_ids': [mediaId],
        if (replyToId != null) 'reply_to_id': replyToId,
      }, key)));
  Future<void> editMessage(String id, String message, String text) => put('$_c/$id/messages/$message', {'content': text});
  Future<void> deleteMessage(String id, String message) => delete('$_c/$id/messages/$message');
  Future<void> readConversation(String id, bool read) => post('$_c/$id/${read ? 'read' : 'unread'}');
  Future<void> sendTyping(String id) => post('$_c/$id/typing');
  Future<void> answerRequest(String id, bool accept) => accept ? post('$_c/$id/accept') : delete('$_c/$id/decline');
  Future<void> notifyConversation(String id, bool on) => patch('$_c/$id/settings', {'notifications_enabled': on});


  /// One reaction per person: the same again takes it back, another replaces
  /// it. Answers with all of the message's reactions.
  Future<List<MessageReaction>> reactToMessage(String id, String message, String emoji) async =>
      ChatMessage.parseReactions(_m(await post('$_c/$id/messages/$message/reactions', {'emoji': emoji}))['reactions']);
}

extension GroupsApi on Api {
  static const _g = '/api/v1/groups';

  Future<List<Group>> groups({bool mine = false, String query = ''}) async => [
        for (final g in rows(await get(_g, {
          'limit': '40',
          if (query.isNotEmpty) 'q': query else if (mine) 'filter': 'member',
        })))
          Group.fromJson(g),
      ];
  Future<Group> group(String id) async => Group.fromJson(_m(await get('$_g/$id')));
  Future<Group> createGroup(Map<String, dynamic> body) async => Group.fromJson(_m(await post(_g, body)));
  Future<Group> updateGroup(String id, Map<String, dynamic> body) async => Group.fromJson(_m(await patch('$_g/$id', body)));
  Future<void> deleteGroup(String id) => delete('$_g/$id');

  /// For the server's staff only, as is bringing one back: an owner appeals.
  Future<List<Group>> deletedGroups() async => [for (final g in rows(await get('$_g/deleted', {'limit': '100'}))) Group.fromJson(g)];
  Future<void> restoreGroup(String id) => post('$_g/$id/restore');

  /// True when already in; false when the request waits for an answer.
  Future<bool> joinGroup(String id) async {
    try {
      return _m(await post('$_g/$id/join'))['status'] != 'pending';
    } on ApiException catch (e) {
      if (e.code == 'group.already_applied') return false;
      if (e.code == 'group.already_member') return true;
      rethrow;
    }
  }

  Future<void> leaveGroup(String id) => post('$_g/$id/leave');
  Future<ResultPage<Post>> groupTimeline(String id, {String? maxId}) => list('/api/v1/timelines/group/$id', Post.fromJson, maxId: maxId);
  Future<List<GroupMember>> groupMembers(String id) async => [for (final m in rows(await get('$_g/$id/members', {'limit': '100'}))) GroupMember.fromJson(m)];
  Future<void> setGroupRole(String id, String member, String role) => patch('$_g/$id/members/$member', {'role': role});
  Future<void> banFromGroup(String id, String member) => delete('$_g/$id/members/$member');
  Future<void> restrictMember(String id, String member, {required List<String> actions, DateTime? until, String reason = ''}) =>
      post('$_g/$id/members/$member/restrict', {
        'restrictions': actions,
        'until': until?.toUtc().toIso8601String(),
        if (reason.isNotEmpty) 'reason': reason,
      });
  Future<void> unrestrictMember(String id, String member) => delete('$_g/$id/members/$member/restrict');
  Future<List<GroupApplication>> groupApplications(String id) async => [
        for (final a in rows(await get('$_g/$id/applications')))
          if ((_s(a['status']) ?? 'pending') == 'pending') GroupApplication.fromJson(a),
      ];
  Future<void> answerApplication(String id, String application, bool accept) =>
      post('$_g/$id/applications/$application/${accept ? 'approve' : 'reject'}');
  Future<void> inviteToGroup(String id, String account) => post('$_g/$id/invite', {'invited_id': account});
  Future<List<Invite>> groupInvites(String id) async => [for (final i in rows(await get('$_g/$id/invites'))) Invite.fromJson(i)];
  Future<void> cancelGroupInvite(String id, String invite) => delete('$_g/$id/invites/$invite');

  Future<Screening> screening(String id) async {
    final j = _m(await get('$_g/$id/screening'));
    return (
      questions: [for (final x in (j['questions'] as List?) ?? const []) x is Map ? '${x['text'] ?? ''}' : '$x'],
      minAgeDays: _i(j['min_account_age_days']),
      needPicture: j['require_profile_image'] == true,
    );
  }

  Future<void> setScreening(String id, Screening v) => patch('$_g/$id/screening', {
        'questions': [for (final t in v.questions) if (t.trim().isNotEmpty) {'text': t.trim()}],
        'min_account_age_days': v.minAgeDays,
        'require_profile_image': v.needPicture,
      });
  Future<List<GroupReport>> groupReports(String id) async => [for (final r in rows(await get('$_g/$id/reports'))) GroupReport.fromJson(r)];
  Future<void> escalateReport(String id) => post('/api/v1/reports/$id/escalate');
}

extension PagesApi on Api {
  static const _p = '/api/v1/pages';
  static const pagesAtOnce = 40;

  Future<List<SocialPage>> pages({int offset = 0}) async =>
      [for (final p in rows(await get(_p, {'limit': '$pagesAtOnce', 'offset': '$offset'}))) SocialPage.fromJson(p)];
  Future<SocialPage> page(String id) async => SocialPage.fromJson(_m(await get('$_p/$id')));
  Future<SocialPage> createPage(Map<String, dynamic> body) async => SocialPage.fromJson(_m(await post(_p, body)));
  Future<void> updatePage(String id, Map<String, dynamic> body) => patch('$_p/$id', body);
  Future<void> deletePage(String id) => delete('$_p/$id');

  /// For the server's staff only, as with groups.
  Future<List<SocialPage>> deletedPages() async => [for (final p in rows(await get('$_p/deleted', {'limit': '100'}))) SocialPage.fromJson(p)];
  Future<void> restorePage(String id) => post('$_p/$id/restore');

  /// `logo_url`, `cover_image_url` and `theme_color`; null takes one away.
  Future<void> brandPage(String id, Map<String, String?> look) => patch('$_p/$id/branding', look);
  Future<void> followPage(String id, bool on) => post('$_p/$id/${on ? 'follow' : 'unfollow'}');
  Future<ResultPage<Post>> pagePosts(String id, {String? maxId}) => list('$_p/$id/statuses', Post.fromJson, maxId: maxId);
  Future<List<PageRole>> pageRoles(String id) async => [for (final r in rows(await get('$_p/$id/roles'))) PageRole.fromJson(r)];
  Future<void> addPageRole(String id, String account, String role) => post('$_p/$id/roles', {'identity_id': account, 'role': role});
  Future<void> removePageRole(String id, String role) => delete('$_p/$id/roles/$role');
  Future<void> inviteToPage(String id, String account) => post('$_p/$id/invite', {'invited_id': account});
  Future<List<Invite>> pageInvites(String id) async => [for (final i in rows(await get('$_p/$id/invites'))) Invite.fromJson(i)];
  Future<void> cancelPageInvite(String id, String invite) => delete('$_p/$id/invites/$invite');
  Future<List<Invite>> myPageInvites() async => [for (final i in rows(await get('$_p/invites'))) if ((_s(i['status']) ?? 'pending') == 'pending') Invite.fromJson(i)];
  Future<void> answerPageInvite(String invite, bool accept) => post('$_p/invites/$invite/${accept ? 'accept' : 'decline'}');
}

// ---- Moderation and verification ---------------------------------------------

/// Something of the account's that a moderator removed.
class Takedown {
  final String id, targetType, status;
  final String? reason;

  /// When it is deleted for good, unless restored before.
  final DateTime? purgeAfter;
  final DateTime? createdAt;

  /// The last appeal's state and the moderator's answer to it, if any.
  final String? appeal, answer;
  const Takedown({required this.id, required this.targetType, required this.status, this.reason, this.purgeAfter, this.createdAt, this.appeal, this.answer});
  factory Takedown.fromJson(Map<String, dynamic> j, [Map<String, dynamic> appeal = const {}]) => Takedown(
        id: '${j['id']}',
        targetType: _s(j['target_type']) ?? '',
        status: _s(j['status']) ?? 'active',
        reason: _s(j['reason']),
        purgeAfter: _t(j['purge_after']),
        createdAt: _t(j['created_at']),
        appeal: _s(appeal['status']),
        answer: _s(appeal['response']),
      );

  /// Whole days left before it is deleted for good.
  int? daysLeft(DateTime now) => purgeAfter?.difference(now).inDays.clamp(0, 1 << 31);
}

/// Where the account's request for a verified badge stands: none, pending,
/// approved, rejected or expired.
typedef Verification = ({String status, bool byVouches, int vouches, DateTime? since});

/// Who confirmed an account that asked for it, out of how many.
typedef Vouches = ({int count, int required, Set<String> by});

extension StandingApi on Api {
  Future<List<Takedown>> takedowns() async {
    // The appeals only add what was answered; without them the list still holds.
    final (removed, appeals) = await (
      get('/api/v1/takedowns', {'limit': '100'}),
      get('/api/v1/appeals', {'limit': '100'}).catchError((_) => null),
    ).wait;
    final last = <String, Map<String, dynamic>>{};
    for (final a in rows(appeals)) {
      final of = '${a['takedown_id']}', old = last[of];
      if (old == null || '${a['created_at']}'.compareTo('${old['created_at']}') > 0) last[of] = a;
    }
    return [for (final t in rows(removed)) Takedown.fromJson(t, last['${t['id']}'] ?? const {})];
  }

  Future<void> appealTakedown(String id, String reason) => post('/api/v1/takedowns/$id/appeal', {'reason': reason});

  Future<Verification> verification() async {
    final j = _m(await get('/api/v1/verification/status'));
    return (status: _s(j['status']) ?? 'none', byVouches: j['type'] == 'peer_vouch', vouches: _i(j['vouch_count']), since: _t(j['verified_at']));
  }

  Future<void> applyForVerification({required bool byVouches}) => post('/api/v1/verification/apply', {'type': byVouches ? 'peer_vouch' : 'manual'});

  /// An account that asked and has no vouches yet looks the same as one that
  /// never asked.
  Future<Vouches> vouches(String account) async {
    final j = _m(await get('/api/v1/verification/vouches/$account'));
    return (count: _i(j['count']), required: j['required'] is num ? _i(j['required']) : 3, by: {for (final v in rows(j['vouches'])) '${_m(v['voucher'])['id']}'});
  }

  Future<void> vouchFor(String account) => post('/api/v1/verification/vouch/$account');
}
