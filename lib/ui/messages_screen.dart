import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/branding.dart';
import '../core/live.dart';
import '../core/models.dart';
import '../core/outbox.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'chat_input.dart';
import 'compose_screen.dart';
import 'forms.dart';
import 'media_viewer.dart';
import 'post_actions.dart' show ReactionGlyph;
import 'post_card.dart' show openLink, reactions;
import 'profile_screen.dart';
import 'voice.dart';
import 'waiting_screen.dart';
import 'widgets.dart';

/// Opens the conversation with [account], starting it if there is none. A
/// server that has no conversations gets a direct post instead, as on the web.
Future<void> openChatWith(BuildContext context, Account account) => _start(context, [account]);

Future<void> _start(BuildContext context, List<Account> people) async {
  final s = S.of(context);
  final api = context.read<AppState>().api;
  final nav = Navigator.of(context);
  final root = Navigator.of(context, rootNavigator: true);
  try {
    final c = await api.startConversation([for (final p in people) p.id]);
    nav.push(MaterialPageRoute(builder: (_) => ChatScreen(id: c.id)));
  } on ApiException catch (e) {
    if (!context.mounted) return;
    if (e.code != 'dm.not_supported_by_peer') return toast(context, errorText(s, e));
    toast(context, s.f('directInstead', {'acct': people.first.acct}));
    root.push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ComposeScreen(initialText: '${people.first.acct} ', initialVisibility: 'direct'),
    ));
  } catch (e) {
    if (context.mounted) toast(context, errorText(s, e));
  }
}

/// What to show for a conversation's last message.
String previewOf(S s, Conversation c, String me) {
  final text = c.lastText.trim().replaceAll(RegExp(r'\s+'), ' ');
  final body = text.isNotEmpty
      ? text
      : switch (c.lastMediaType) {
          null => '',
          'audio' => s('dm.preview_voice'),
          'image' => s('dm.preview_image'),
          'video' => s('dm.preview_video'),
          _ => s('dm.preview_file'),
        };
  return body.isNotEmpty && c.lastSenderId == me ? '${s('you')}: $body' : body;
}

class _ConversationPicture extends StatelessWidget {
  final Conversation c;
  final String me;
  final double size;
  const _ConversationPicture(this.c, this.me, {this.size = 48});
  @override
  Widget build(BuildContext context) {
    if (c.isGroup) return CircleAvatar(radius: size / 2, child: const Icon(Symbols.group));
    final o = c.others(me).firstOrNull;
    return Avatar(o?.avatarUrl, size: size, fallback: o?.name ?? '?');
  }
}

/// The inbox.
class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});
  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  List<Conversation>? _list;
  Object? _error;
  bool _all = false, _more = false;
  Timer? _soon;
  final _subs = <StreamSubscription<Object?>>[];
  late final String _account = context.read<AppState>().active!.key;

  @override
  void initState() {
    super.initState();
    final live = context.read<AppState>().live;
    _subs.add(live.events.where((e) => e.name == 'chat.new_message' || e.name == 'chat.read').listen((_) {
      _soon?.cancel();
      _soon = Timer(const Duration(milliseconds: 300), _load);
    }));
    _subs.add(live.opened.listen((_) => _load()));
    final kept = Outbox.kept(_account, 'conversations');
    if (kept is List) {
      _list = [for (final c in kept) Conversation.fromJson((c as Map).cast())];
      _all = true; // until the server says how many there are
    }
    _load();
  }

  @override
  void dispose() {
    _soon?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final l = await context.read<AppState>().api.conversations();
      Outbox.keep(_account, 'conversations', [for (final c in l) ?c.raw]);
      if (!mounted) return;
      setState(() {
        _list = l;
        _all = l.length < MessagesApi.pageSize;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _older() async {
    if (_all || _more || _list == null) return;
    _more = true;
    try {
      final l = await context.read<AppState>().api.conversations(offset: _list!.length);
      if (!mounted) return;
      setState(() {
        final have = {for (final c in _list!) c.id};
        _list!.addAll(l.where((c) => !have.contains(c.id)));
        _all = l.length < MessagesApi.pageSize;
      });
    } catch (_) {
    } finally {
      _more = false;
    }
  }

  Future<void> _actions(Conversation c) async {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (x) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Symbols.mark_chat_unread), title: Text(s('dm.mark_unread')), onTap: () => Navigator.pop(x, 'unread')),
          ListTile(leading: const Icon(Symbols.delete), title: Text(s('dm.delete_conversation')), onTap: () => Navigator.pop(x, 'delete')),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'unread') {
      if (await attempt(context, () => api.readConversation(c.id, false))) _load();
    } else if (await confirm(context, s('deleteChatConfirm'), s('delete'))) {
      if (mounted && await attempt(context, () => api.deleteConversation(c.id), done: s('dm.conversation_deleted'))) {
        Outbox.forget(_account, 'chat:${c.id}');
        _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final me = context.read<AppState>().active!.accountId;
    final list = _list;
    final Widget body;
    if (list == null) {
      body = _error == null ? const Center(child: CircularProgressIndicator()) : Notice(icon: Symbols.cloud_off, text: '${s('error')}\n${errorText(s, _error!)}', onRetry: _load);
    } else if (list.isEmpty) {
      body = ListView(children: [Notice(icon: Symbols.forum, text: '${s('dm.no_conversations')}\n${s('dm.no_conversations_hint')}')]);
    } else {
      body = ListView.builder(
        padding: const EdgeInsets.only(bottom: 96),
        itemCount: list.length + 1,
        itemBuilder: (c, i) {
          if (i == list.length) {
            if (_all) return const SizedBox.shrink();
            WidgetsBinding.instance.addPostFrameCallback((_) => _older());
            return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
          }
          final x = list[i];
          final bold = x.unread > 0 ? FontWeight.w700 : FontWeight.w500;
          final request = x.isRequestFor(me);
          return ListTile(
            key: ValueKey(x.id),
            leading: _ConversationPicture(x, me),
            title: Text(x.title(me), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: bold)),
            subtitle: Text(
              request ? s('dm.message_request') : previewOf(s, x, me),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: bold, color: request ? cs.primary : cs.onSurfaceVariant),
            ),
            // Shrinks with large text rather than spill out of the row.
            trailing: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(ago(s, x.updatedAt), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                if (x.unread > 0) Padding(padding: const EdgeInsets.only(top: 4), child: Badge(label: Text(x.unread > 99 ? '99+' : '${x.unread}'), backgroundColor: cs.primary)),
              ]),
            ),
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(id: x.id, initial: x)));
              _load();
            },
            onLongPress: () => _actions(x),
          );
        },
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(s('messages'))),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        tooltip: s('newMessage'),
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const NewMessageScreen()));
          _load();
        },
        child: const Icon(Symbols.edit_square),
      ),
      body: RefreshIndicator(onRefresh: _load, child: ContentWidth(child: body)),
    );
  }
}

/// Whom to write to: one person, or several for a group conversation.
class NewMessageScreen extends StatefulWidget {
  const NewMessageScreen({super.key});
  @override
  State<NewMessageScreen> createState() => _NewMessageScreenState();
}

class _NewMessageScreenState extends State<NewMessageScreen> {
  final _chosen = <Account>[];
  bool _busy = false;

  Future<void> _go() async {
    setState(() => _busy = true);
    await _start(context, _chosen);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    final me = app.active!.accountId;
    return Scaffold(
      appBar: AppBar(title: Text(s(_chosen.length > 1 ? 'groupChat' : 'newMessage'))),
      body: ContentWidth(
        child: Column(children: [
          if (_chosen.isNotEmpty)
            SizedBox(
              height: 48,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                for (final a in _chosen)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: InputChip(label: Text(a.name), onDeleted: () => setState(() => _chosen.remove(a))),
                  ),
              ]),
            ),
          Expanded(
            child: AccountSearch(
              suggest: () => peopleNear(app.api, me),
              except: {me},
              trailing: (a) => _chosen.any((x) => x.id == a.id) ? Icon(Symbols.check_circle, color: Theme.of(context).colorScheme.primary) : null,
              onPick: (a) => setState(() {
                final n = _chosen.length;
                _chosen.removeWhere((x) => x.id == a.id);
                if (_chosen.length == n) _chosen.add(a);
              }),
            ),
          ),
          if (_chosen.isNotEmpty)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(width: double.infinity, child: FilledButton(onPressed: _busy ? null : _go, child: Text(s('startChat')))),
              ),
            ),
        ]),
      ),
    );
  }
}

/// One conversation.
class ChatScreen extends StatefulWidget {
  final String id;
  final Conversation? initial;
  const ChatScreen({super.key, required this.id, this.initial});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  late final AppState _app;
  late final Api _api;
  late final String _me, _account;
  late Conversation? _conv = widget.initial;

  /// The messages on screen include the server's newest, not only what was kept.
  bool _fresh = false;

  /// Newest first, as the list is drawn from the bottom up.
  final _messages = <ChatMessage>[];

  /// Sent but not confirmed yet.
  final _sending = <String>{};
  bool _loaded = false, _all = false, _older = false, _foreground = true;
  bool? _notify;
  Object? _error;
  ChatMessage? _replyTo;
  final _typing = <String, Timer>{};
  final _subs = <StreamSubscription<Object?>>[];
  final _scroll = ScrollController();
  DateTime _typingSent = DateTime(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final app = _app = context.read<AppState>();
    _api = app.api;
    _me = app.active!.accountId;
    _account = app.active!.key;
    _waiting = Outbox.items(_account, thread: _thread);
    Outbox.changes.addListener(_onOutbox);
    final kept = Outbox.kept(_account, _thread);
    if (kept is Map) {
      if (kept['conversation'] is Map) _conv ??= Conversation.fromJson((kept['conversation'] as Map).cast());
      _messages.addAll([for (final m in kept['messages'] as List) ChatMessage.fromJson((m as Map).cast())]);
      _loaded = _all = true;
    }
    _subs.add(app.live.events.where((e) => e.name.startsWith('chat.') && e.map['conversation_id'] == widget.id).listen(_onLive));
    _subs.add(app.live.opened.listen((_) {
      if (_loaded) _load();
    }));
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) _loadOlder();
    });
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final s in _subs) {
      s.cancel();
    }
    for (final t in _typing.values) {
      t.cancel();
    }
    Outbox.changes.removeListener(_onOutbox);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && _loaded) _read();
  }

  /// Written here and waiting on the device, oldest first.
  List<OutboxItem> _waiting = const [];
  String get _thread => 'chat:${widget.id}';

  void _onOutbox() {
    final now = Outbox.items(_account, thread: _thread);
    final ids = {for (final i in now) i.id};
    final gone = _waiting.any((i) => !ids.contains(i.id));
    setState(() => _waiting = now);
    if (gone) _load();
  }

  Future<bool> _keep(String text, Media? media, String? file, String? replyTo, {String? key, bool tried = false}) async {
    try {
      await Outbox.add(
        account: _account,
        kind: 'message',
        thread: _thread,
        data: {'conversation': widget.id, 'content': text, 'reply_to_id': ?replyTo},
        files: [if (media != null || file != null) OutboxFile(path: file, mediaId: media?.id, type: media?.type)],
        key: key,
        tried: tried,
      );
      return true;
    } catch (e) {
      debugPrint('outbox add: $e');
      return false;
    }
  }

  Future<void> _load() async {
    try {
      final (conv, newest) = await (_api.conversation(widget.id), _api.messages(widget.id)).wait;
      if (!mounted) return;
      setState(() {
        _conv = conv;
        _notify ??= !conv.muted.contains(_me);
        // Keep what was loaded further up, under the fresh newest page.
        final fresh = {for (final m in newest) m.id};
        final oldest = newest.lastOrNull?.createdAt;
        // Unless others came in between that aren't here: then from the top.
        final joins = newest.length < MessagesApi.pageSize || _messages.any((m) => fresh.contains(m.id));
        final kept = [
          for (final m in _messages)
            if (!fresh.contains(m.id) && (_sending.contains(m.id) || (joins && oldest != null && m.createdAt.isBefore(oldest)))) m,
        ];
        if (!_fresh || !joins) _all = newest.length < MessagesApi.pageSize;
        _fresh = true;
        _messages
          ..clear()
          ..addAll([...kept.where((m) => _sending.contains(m.id)), ...newest, ...kept.where((m) => !_sending.contains(m.id))]);
        _loaded = true;
        _error = null;
      });
      _keepCopy();
      _read();
    } on ParallelWaitError catch (e) {
      final err = e.errors;
      final Object first = err is (AsyncError?, AsyncError?) ? (err.$1 ?? err.$2)!.error : e;
      if (mounted) _failed(first);
    } catch (e) {
      if (mounted) _failed(e);
    }
  }

  void _failed(Object e) {
    // Deleted, or no longer the viewer's to read: nor is the copy.
    final gone = e is ApiException && (e.status == 403 || e.status == 404);
    if (gone) Outbox.forget(_account, _thread);
    setState(() {
      _error = e;
      if (gone) _loaded = false;
    });
  }

  void _keepCopy() {
    if (_fresh) Outbox.keep(_account, _thread, {'conversation': _conv?.raw, 'messages': [for (final m in _messages.take(100)) ?m.raw]});
  }

  Future<void> _loadOlder() async {
    if (!_loaded || _all || _older) return;
    _older = true;
    try {
      final l = await _api.messages(widget.id, offset: _messages.length - _sending.length);
      if (!mounted) return;
      setState(() {
        final have = {for (final m in _messages) m.id};
        _messages.addAll(l.where((m) => !have.contains(m.id)));
        _all = l.length < MessagesApi.pageSize;
      });
    } catch (_) {
    } finally {
      _older = false;
    }
  }

  /// Nothing is marked as read for a request: the sender would see it.
  void _read() {
    final c = _conv;
    if (!_foreground || c == null || c.isRequestFor(_me)) return;
    _api.readConversation(widget.id, true).catchError((_) {});
  }

  void _onLive(LiveEvent e) {
    final who = '${e.map['identity_id'] ?? ''}';
    switch (e.name) {
      case 'chat.new_message':
        final m = ChatMessage.fromJson(e.map);
        if (_messages.any((x) => x.id == m.id)) return;
        // The answer to the sending call brings the viewer's own.
        if (m.sender?.id == _me && _sending.isNotEmpty) return;
        setState(() {
          _typing.remove(m.sender?.id)?.cancel();
          _messages.insert(0, m);
        });
        _keepCopy();
        if (m.sender?.id != _me) _read();
      case 'chat.read':
        if (who != _me && !(_conv?.isGroup ?? false)) {
          setState(() {
            for (final m in _messages) {
              if (m.sender?.id == _me) m.delivery = 'read';
            }
          });
          _keepCopy();
        }
      case 'chat.delivered':
        final m = _messages.where((m) => m.id == '${e.map['message_id']}').firstOrNull;
        if (m != null && m.delivery != 'read' && m.sender?.id == _me) {
          setState(() => m.delivery = 'delivered');
          _keepCopy();
        }
      case 'chat.reaction_added' || 'chat.reaction_removed':
        final m = _messages.where((m) => m.id == '${e.map['message_id']}').firstOrNull;
        if (m != null) setState(() => m.reactions = ChatMessage.parseReactions(e.map['reactions']));
      case 'chat.typing':
        if (who.isEmpty || who == _me) return;
        _typing.remove(who)?.cancel();
        setState(() => _typing[who] = Timer(const Duration(seconds: 4), () {
              if (mounted) setState(() => _typing.remove(who));
            }));
    }
  }

  void _onTyping() {
    final now = DateTime.now();
    if (now.difference(_typingSent) < const Duration(milliseconds: 2500)) return;
    _typingSent = now;
    _api.sendTyping(widget.id).catchError((_) {});
  }

  /// Shows the message at once; true when the server took it.
  Future<bool> _send(String text, Media? media, String? file) async {
    final s = S.of(context);
    // After those that wait, so that they arrive in order.
    if (file != null || _waiting.any((i) => i.state == OutboxState.waiting || i.state == OutboxState.sending)) {
      final reply = _replyTo;
      final kept = await _keep(text, media, file, reply?.id);
      if (kept) _app.sendWaiting(now: false);
      if (!mounted) return kept;
      if (!kept) toast(context, s('dm.send_failed'));
      if (kept) setState(() => _replyTo = null);
      return kept;
    }
    final key = Outbox.newKey();
    final local = 'local-${DateTime.now().microsecondsSinceEpoch}';
    final reply = _replyTo;
    setState(() {
      _sending.add(local);
      _messages.insert(
        0,
        ChatMessage(id: local, text: text, media: [?media], replyToId: reply?.id, sender: _conv?.people.where((p) => p.id == _me).firstOrNull, createdAt: DateTime.now()),
      );
      _replyTo = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    try {
      final m = await _api.sendMessage(widget.id, text: text, mediaId: media?.id, replyToId: reply?.id, key: key);
      if (!mounted) return true;
      setState(() {
        _sending.remove(local);
        final at = _messages.indexWhere((x) => x.id == local);
        final already = _messages.any((x) => x.id == m.id);
        if (at >= 0) already ? _messages.removeAt(at) : _messages[at] = m;
      });
      _keepCopy();
      return true;
    } catch (e) {
      final kept = noAnswer(e) && await _keep(text, media, null, reply?.id, key: key, tried: !Outbox.neverLeft(e));
      if (!mounted) return kept;
      setState(() {
        _sending.remove(local);
        _messages.removeWhere((x) => x.id == local);
        if (!kept) _replyTo ??= reply;
      });
      if (kept) return true;
      toast(context, e is ApiException && e.status != 0 ? errorText(s, e) : s('dm.send_failed'));
      return false;
    }
  }

  Future<void> _react(ChatMessage m, String code) async {
    final r = <List<MessageReaction>>[];
    if (await attempt(context, () async => r.add(await _api.reactToMessage(widget.id, m.id, code))) && mounted) setState(() => m.reactions = r.first);
  }

  /// The server lets a message be edited for five minutes.
  bool _editable(ChatMessage m) => m.sender?.id == _me && m.text.isNotEmpty && DateTime.now().difference(m.createdAt) < const Duration(minutes: 5);

  Future<void> _actions(ChatMessage m) async {
    if (_sending.contains(m.id)) return;
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final mine = m.sender?.id == _me;
    final current = m.reactions.where((r) => r.by.contains(_me)).firstOrNull?.emoji;
    final app = context.read<AppState>();
    final codes = [...reactions.keys, if (app.caps.premiumAllowed) ...app.caps.premium.map((r) => r.shortcode)];
    HapticFeedback.selectionClick();
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 56,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final r in codes)
                InkWell(
                  borderRadius: BorderRadius.circular(28),
                  onTap: () => Navigator.pop(c, 'react:$r'),
                  child: Container(
                    width: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: r == current ? cs.primaryContainer : null),
                    child: ReactionGlyph(r, size: 26),
                  ),
                ),
            ]),
          ),
          ListTile(leading: const Icon(Symbols.reply), title: Text(s('reply')), onTap: () => Navigator.pop(c, 'reply')),
          if (m.text.isNotEmpty) ListTile(leading: const Icon(Symbols.content_copy), title: Text(s('dm.copy')), onTap: () => Navigator.pop(c, 'copy')),
          if (_editable(m)) ListTile(leading: const Icon(Symbols.edit), title: Text(s('dm.edit_message')), onTap: () => Navigator.pop(c, 'edit')),
          if (mine) ListTile(leading: Icon(Symbols.delete, color: cs.error), title: Text(s('dm.delete_message'), style: TextStyle(color: cs.error)), onTap: () => Navigator.pop(c, 'delete')),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice.startsWith('react:')) return _react(m, choice.substring(6));
    switch (choice) {
      case 'reply':
        setState(() => _replyTo = m);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.text));
        if (mounted) toast(context, s('dm.copied'));
      case 'edit':
        final text = await askText(context, s('dm.edit_message'), initial: m.text);
        if (text == null || text == m.text || !mounted) return;
        if (await attempt(context, () => _api.editMessage(widget.id, m.id, text)) && mounted) {
          setState(() {
            m.text = text;
            m.editedAt = DateTime.now();
            m.raw = {...?m.raw, 'content': text, 'edited_at': m.editedAt!.toUtc().toIso8601String()};
          });
          _keepCopy();
        }
      case 'delete':
        if (!await confirm(context, s('dm.delete_confirm'), s('delete')) || !mounted) return;
        if (await attempt(context, () => _api.deleteMessage(widget.id, m.id)) && mounted) {
          setState(() => _messages.remove(m));
          _keepCopy();
        }
    }
  }

  Future<void> _menu(String choice) async {
    final s = S.of(context);
    switch (choice) {
      case 'notify':
        final on = !(_notify ?? true);
        if (await attempt(context, () => _api.notifyConversation(widget.id, on)) && mounted) setState(() => _notify = on);
      case 'unread':
        if (await attempt(context, () => _api.readConversation(widget.id, false)) && mounted) Navigator.pop(context);
      case 'delete':
        if (!await confirm(context, s('deleteChatConfirm'), s('delete')) || !mounted) return;
        if (await attempt(context, () => _api.deleteConversation(widget.id), done: s('dm.conversation_deleted')) && mounted) {
          Outbox.forget(_account, _thread);
          Navigator.pop(context);
        }
    }
  }

  Future<void> _answer(bool yes) async {
    if (!await attempt(context, () => _api.answerRequest(widget.id, yes)) || !mounted) return;
    yes ? _load() : Navigator.pop(context);
  }

  String _day(S s, DateTime t) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inHours / 24;
    if (days < .5) return s('dm.today');
    if (days < 1.5) return s('dm.yesterday');
    return MaterialLocalizations.of(context).formatMediumDate(t);
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final c = _conv;
    final others = c?.others(_me) ?? const <Account>[];
    final request = c?.isRequestFor(_me) ?? false;
    final typing = [for (final id in _typing.keys) others.where((p) => p.id == id).firstOrNull?.name].nonNulls;

    final all = [
      for (final i in _waiting.reversed)
        ChatMessage(id: 'out-${i.id}', text: i.text.isEmpty ? s('dm.attachment') : i.text, replyToId: i.data['reply_to_id'], createdAt: i.createdAt),
      ..._messages,
    ];
    final Widget body;
    if (!_loaded) {
      body = _error == null
          ? const Center(child: CircularProgressIndicator())
          : Notice(icon: Symbols.cloud_off, text: '${s('dm.load_failed')}\n${errorText(s, _error!)}', onRetry: _load);
    } else if (all.isEmpty) {
      body = Center(child: SingleChildScrollView(child: Notice(icon: Symbols.waving_hand, text: '${s('dm.no_messages')}\n${s('dm.no_messages_hint')}')));
    } else {
      body = ListView.builder(
        controller: _scroll,
        reverse: true,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        itemCount: all.length + 1,
        itemBuilder: (_, i) {
          if (i == all.length) {
            if (!_all) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _loadOlder());
              return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(s(c?.federated ?? false ? 'federatedNote' : 'atRestNote'), textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            );
          }
          final m = all[i];
          final above = i + 1 < all.length ? all[i + 1] : null;
          final waiting = i < _waiting.length ? _waiting[_waiting.length - 1 - i] : null;
          final newDay = above == null || !_sameDay(above.createdAt, m.createdAt);
          return Column(key: ValueKey(m.id), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (newDay)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_day(s, m.createdAt), textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
              ),
            _Bubble(
              m: m,
              mine: waiting != null || m.sender?.id == _me || _sending.contains(m.id),
              me: _me,
              showSender: (c?.isGroup ?? false) && (newDay || above.sender?.id != m.sender?.id),
              sending: _sending.contains(m.id),
              note: waiting == null ? null : outboxStatus(s, waiting),
              last: i == 0,
              quoted: m.replyToId == null ? null : _messages.where((x) => x.id == m.replyToId).firstOrNull,
              onTap: waiting == null ? null : () => outboxActions(context, waiting),
              onLongPress: () => waiting == null ? _actions(m) : outboxActions(context, waiting),
              onReact: (code) => _react(m, code),
            ),
          ]);
        },
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: others.isEmpty
              ? null
              : () => others.length == 1
                  ? Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: others.first.id, initial: others.first)))
                  : showModalBottomSheet<void>(
                      context: context,
                      showDragHandle: true,
                      builder: (_) => SafeArea(child: ListView(shrinkWrap: true, children: [for (final p in others) AccountTile(p)])),
                    ),
          child: Row(children: [
            if (c != null) _ConversationPicture(c, _me, size: 36),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c?.title(_me) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                if (typing.isNotEmpty)
                  Text(s.f('typing', {'name': typing.first}), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.primary))
                else if (others.length == 1)
                  Text(others.first.acct, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
            ),
          ]),
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: s('more'),
            onSelected: _menu,
            itemBuilder: (_) => [
              PopupMenuItem(value: 'notify', child: Text(s(_notify ?? true ? 'chatNotifyOff' : 'chatNotifyOn'))),
              PopupMenuItem(value: 'unread', child: Text(s('dm.mark_unread'))),
              PopupMenuItem(value: 'delete', child: Text(s('dm.delete_conversation'))),
            ],
          ),
        ],
      ),
      body: ContentWidth(
        child: Column(children: [
          Expanded(child: body),
          if (request)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(children: [
                  Text(s.f('requestHint', {'name': c?.title(_me) ?? ''}), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: OutlinedButton(onPressed: () => _answer(false), child: Text(s('declineRequest')))),
                    const SizedBox(width: 12),
                    Expanded(child: FilledButton(onPressed: () => _answer(true), child: Text(s('acceptRequest')))),
                  ]),
                ]),
              ),
            )
          else if (_loaded)
            ChatInput(
              replyTo: _replyTo,
              onCancelReply: () => setState(() => _replyTo = null),
              onTyping: _onTyping,
              onSend: _send,
              draft: Outbox.chatDraft(_account, _thread),
              onDraft: (v) => Outbox.setChatDraft(_account, _thread, v),
            ),
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage m;
  final bool mine, showSender, sending, last;
  final String me;
  final ChatMessage? quoted;

  /// Why it is still on the device.
  final String? note;
  final VoidCallback? onTap;
  final VoidCallback onLongPress;
  final ValueChanged<String> onReact;
  const _Bubble({
    required this.m,
    required this.mine,
    required this.me,
    required this.showSender,
    required this.sending,
    required this.last,
    this.quoted,
    this.note,
    this.onTap,
    required this.onLongPress,
    required this.onReact,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final ink = mine ? cs.onPrimary : cs.onSurface;
    final faint = ink.withValues(alpha: .75);
    final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(m.createdAt));
    const r = Radius.circular(18), tail = Radius.circular(4);
    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (m.replyToId != null)
        Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsetsDirectional.only(start: 8),
          decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: faint, width: 3))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (quoted?.sender != null) Text(quoted!.sender!.id == me ? s('you') : quoted!.sender!.name, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: faint)),
            Text(
              quoted == null ? s('dm.original_unavailable') : (quoted!.text.isEmpty ? s('dm.attachment') : quoted!.text),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: faint),
            ),
          ]),
        ),
      for (final x in m.media)
        Padding(
          padding: EdgeInsets.only(bottom: m.text.isEmpty ? 0 : 6),
          child: x.type == 'audio' ? VoicePlayer(url: x.url, color: ink) : _picture(context, x),
        ),
      if (m.text.isNotEmpty) LinkedText(m.text, color: ink, linkColor: mine ? cs.onPrimary : BrandExtras.of(context).link),
      const SizedBox(height: 2),
      Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
        Text([time, if (m.editedAt != null) s('dm.edited')].join(' · '), style: TextStyle(fontSize: 11, color: faint)),
        if (mine && !sending && note == null && m.delivery != null) DeliveryTicks(m.delivery!, color: ink),
      ]),
    ]);
    final status = note ?? (sending
        ? s('dm.sending')
        : switch (m.delivery) {
            'read' => s('seen'),
            'delivered' => s('deliveredMark'),
            'sent' => s('sentMark'),
            _ => null,
          });
    return Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width * .78).clamp(0, 480)),
          child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
            if (showSender && !mine)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 12, top: 4, bottom: 2),
                child: Text(m.sender?.name ?? s('dm.unknown_sender'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
              ),
            Opacity(
              opacity: sending || note != null ? .6 : 1,
              child: Material(
                color: mine ? cs.primary : cs.surfaceContainerHigh,
                borderRadius: BorderRadiusDirectional.only(topStart: r, topEnd: r, bottomStart: mine ? r : tail, bottomEnd: mine ? tail : r),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  onLongPress: onLongPress,
                  child: Padding(padding: const EdgeInsets.fromLTRB(14, 9, 14, 7), child: content),
                ),
              ),
            ),
            if (m.reactions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Wrap(spacing: 4, children: [
                  for (final x in m.reactions)
                    InkWell(
                      borderRadius: BorderRadius.circular(99),
                      onTap: () => onReact(x.emoji),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: x.by.contains(me) ? cs.primaryContainer : cs.surfaceContainerLowest,
                          border: Border.all(color: cs.outlineVariant),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          ReactionGlyph(x.emoji, size: 14),
                          if (x.count > 1) Text(' ${x.count}', style: const TextStyle(fontSize: 12)),
                        ]),
                      ),
                    ),
                ]),
              ),
            if (mine && status != null && (last || sending || note != null))
              Padding(padding: const EdgeInsets.only(top: 2, left: 4, right: 4), child: Text(status, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant))),
          ]),
        ),
      ),
    );
  }

  Widget _picture(BuildContext context, Media x) {
    final thumb = x.previewUrl ?? (x.isImage ? x.url : null);
    return GestureDetector(
      onTap: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => MediaViewer(media: [x]), fullscreenDialog: true)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 240,
          height: 180,
          child: Stack(fit: StackFit.expand, children: [
            if (thumb != null) NetImage(thumb, width: 240, height: 180, fit: BoxFit.cover, fallback: const ColoredBox(color: Colors.black26)) else const ColoredBox(color: Colors.black54),
            if (!x.isImage) const Center(child: Icon(Symbols.play_circle, fill: 1, size: 48, color: Colors.white)),
          ]),
        ),
      ),
    );
  }
}

/// Plain text whose web addresses can be opened.
class LinkedText extends StatefulWidget {
  final String text;
  final Color color, linkColor;
  const LinkedText(this.text, {super.key, required this.color, required this.linkColor});

  /// The pieces of [text]: (piece, its address when it is a link). Sentence
  /// punctuation after an address isn't part of it.
  static List<(String, Uri?)> split(String text) {
    final out = <(String, Uri?)>[];
    var at = 0;
    for (final m in RegExp(r'https?://[^\s<>"]+').allMatches(text)) {
      final raw = m.group(0)!.replaceFirst(RegExp(r'[.,!?،؛؟:;)\]]+$'), '');
      final u = Uri.tryParse(raw);
      if (u == null || u.host.isEmpty) continue;
      if (m.start > at) out.add((text.substring(at, m.start), null));
      out.add((raw, u));
      at = m.start + raw.length;
    }
    if (at < text.length) out.add((text.substring(at), null));
    return out;
  }

  @override
  State<LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends State<LinkedText> {
  final _taps = <TapGestureRecognizer>[];

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    return Text.rich(
      TextSpan(children: [
        for (final (piece, uri) in LinkedText.split(widget.text))
          if (uri == null)
            TextSpan(text: piece)
          else
            TextSpan(
              text: piece,
              style: TextStyle(color: widget.linkColor, decoration: TextDecoration.underline, decorationColor: widget.linkColor),
              recognizer: () {
                final t = TapGestureRecognizer()..onTap = () => openLink(context, uri);
                _taps.add(t);
                return t;
              }(),
            ),
      ]),
      textDirection: textDirectionOf(widget.text),
      style: TextStyle(fontSize: 15, height: 1.45, color: widget.color),
    );
  }
}

/// Beside the time of a message one sent: one tick once the server has it, two
/// once it reached the other side, and two in color once it was read there (in a
/// group: by everyone).
class DeliveryTicks extends StatelessWidget {
  /// sent, delivered or read.
  final String state;

  /// The bubble's text color.
  final Color color;
  const DeliveryTicks(this.state, {super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    final read = state == 'read';
    // Seen apart from the text on a bubble of any color.
    final bright = color.computeLuminance() > .5 ? const Color(0xFF7DF0FF) : const Color(0xFF0B4FC4);
    return Icon(
      state == 'sent' ? Symbols.check : Symbols.done_all,
      size: 15,
      weight: read ? 700 : 400,
      color: read ? bright : color.withValues(alpha: .75),
      semanticLabel: S.of(context)(read ? 'seen' : state == 'delivered' ? 'deliveredMark' : 'sentMark'),
    );
  }
}
