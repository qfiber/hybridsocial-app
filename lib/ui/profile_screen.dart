import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/image_cache.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'post_card.dart';
import 'timeline.dart';
import 'widgets.dart';

class ProfileScreen extends StatelessWidget {
  final String accountId;
  final Account? initial;
  final bool asTab; // shown as the "Profile" tab, without a back button
  const ProfileScreen({super.key, required this.accountId, this.initial, this.asTab = false});

  @override
  Widget build(BuildContext context) {
    final body = ProfileView(accountId: accountId, initial: initial);
    if (asTab) return body;
    return Scaffold(appBar: AppBar(title: Text(initial?.name ?? '')), body: body);
  }
}

class ProfileView extends StatefulWidget {
  final String accountId;
  final Account? initial;
  const ProfileView({super.key, required this.accountId, this.initial});
  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  Account? _acc;
  Relationship? _rel;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _acc = widget.initial;
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      final a = await app.api.account(widget.accountId);
      if (!mounted) return;
      setState(() => _acc = a);
      if (a.id == app.active?.accountId) {
        app.updateMe(a);
      } else {
        final r = await app.api.relationship(a.id);
        if (mounted) setState(() => _rel = r);
      }
    } catch (_) {}
  }

  Future<void> _toggleFollow() async {
    final api = context.read<AppState>().api;
    final on = !(_rel?.following ?? false) && !(_rel?.requested ?? false);
    setState(() => _busy = true);
    try {
      final r = await api.follow(widget.accountId, on);
      if (mounted) setState(() => _rel = r);
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _header() {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final a = _acc;
    if (a == null) return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
    final mine = a.id == context.read<AppState>().active?.accountId;
    Widget stat(int? n, String label) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 16),
          child: Text.rich(TextSpan(children: [
            TextSpan(text: n == null ? '–' : '$n ', style: const TextStyle(fontWeight: FontWeight.bold)),
            TextSpan(text: label, style: TextStyle(color: cs.onSurfaceVariant)),
          ])),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 190,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(
            bottom: 40,
            child: a.headerUrl != null
                ? CachedNetworkImage(cacheManager: AppImageCache.instance, imageUrl: a.headerUrl!, fit: BoxFit.cover, errorWidget: (_, _, _) => ColoredBox(color: cs.primaryContainer))
                : ColoredBox(color: cs.primaryContainer),
          ),
          PositionedDirectional(
            start: 16,
            bottom: 0,
            child: Container(
              decoration: BoxDecoration(border: Border.all(color: cs.surface, width: 3), borderRadius: BorderRadius.circular(26)),
              child: Avatar(a.avatarUrl, size: 84, fallback: a.name),
            ),
          ),
          if (!mine && _rel != null)
            PositionedDirectional(
              end: 16,
              bottom: 0,
              child: _rel!.following || _rel!.requested
                  ? OutlinedButton(onPressed: _busy ? null : _toggleFollow, child: Text(_rel!.requested ? s('requested') : s('unfollow')))
                  : FilledButton(onPressed: _busy ? null : _toggleFollow, child: Text(s('follow'))),
            ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(child: Text(a.name, style: tt.titleLarge?.copyWith(fontWeight: FontWeight.bold))),
            if (a.isVerified) Padding(padding: const EdgeInsetsDirectional.only(start: 6), child: Icon(Icons.verified, color: cs.primary, size: 20)),
            if (a.isLocked) const Padding(padding: EdgeInsetsDirectional.only(start: 6), child: Icon(Icons.lock_outline, size: 18)),
          ]),
          Row(children: [
            Text(a.acct, style: TextStyle(color: cs.onSurfaceVariant), textDirection: TextDirection.ltr),
            if (_rel?.followedBy ?? false)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Chip(label: Text(s('followsYou')), visualDensity: VisualDensity.compact),
              ),
          ]),
          if (a.bioHtml != null) Padding(padding: const EdgeInsets.only(top: 8), child: HtmlBody(a.bioHtml!, onLink: (u) => openLink(context, u))),
          const SizedBox(height: 8),
          Wrap(children: [stat(a.postCount, s('posts')), stat(a.followingCount, s('following')), stat(a.followersCount, s('followers'))]),
        ]),
      ),
      const Divider(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<AppState>().api;
    return PostList(header: _header(), load: (m) => api.accountPosts(widget.accountId, maxId: m));
  }
}
