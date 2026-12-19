import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'profile_screen.dart';
import 'timeline.dart';
import 'widgets.dart';

/// What Explore offers above the trending posts: hashtags, people the server
/// suggests, and new members. Those already followed are left out.
class DiscoverStore extends ChangeNotifier {
  final AppState app;
  DiscoverStore(this.app);

  List<({String name, int posts})> tags = const [];
  List<Account> suggested = const [], fresh = const [];
  Map<String, Relationship> relations = const {};
  int _request = 0;
  bool _gone = false;

  Future<void> load() async {
    final request = ++_request;
    final api = app.api, me = app.active?.accountId;
    // What the server doesn't have or can't send now leaves what there was.
    Future<List<T>> keep<T>(Future<List<T>> call, List<T> old) async {
      try {
        return await call;
      } catch (e) {
        debugPrint('discover: $e');
        return old;
      }
    }

    final (t, s, n) = await (
      keep(api.trendingTags(), tags),
      app.guest ? Future.value(const <Account>[]) : keep(api.suggestedAccounts(), suggested),
      keep(api.newMembers(), fresh),
    ).wait;
    var rel = const <String, Relationship>{};
    if (!app.guest) {
      try {
        rel = await api.relationships({for (final a in [...s, ...n]) a.id});
      } catch (e) {
        debugPrint('discover: $e');
      }
    }
    if (_gone || request != _request) return;
    final seen = {me};
    List<Account> left(List<Account> l) => [
          for (final a in l)
            if (!(rel[a.id]?.following ?? false) && !(rel[a.id]?.blocking ?? false) && seen.add(a.id)) a,
        ];
    tags = t;
    suggested = left(s);
    fresh = left(n);
    relations = rel;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

class Discover extends StatelessWidget {
  final DiscoverStore store;
  const Discover(this.store, {super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final s = S.of(context);
          final cs = Theme.of(context).colorScheme;
          Widget title(String k) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: Text(s(k), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              );
          Widget row(List<Widget> children) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: children),
              );
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (store.tags.isNotEmpty) ...[
              title('trendingTags'),
              row([
                for (final t in store.tags)
                  ActionChip(
                    label: Text.rich(TextSpan(children: [
                      TextSpan(text: isolated('#${t.name}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (t.posts > 0) TextSpan(text: '  ${s.f('tagPosts', {'n': t.posts})}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ])),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(tag: t.name))),
                  ),
              ]),
            ],
            if (store.suggested.isNotEmpty) ...[
              title('whoToFollow'),
              row([for (final a in store.suggested) _Person(a, store.relations[a.id], key: ValueKey(a.id))]),
            ],
            if (store.fresh.isNotEmpty) ...[
              title('newMembers'),
              row([for (final a in store.fresh) _Person(a, store.relations[a.id], key: ValueKey(a.id))]),
            ],
            if (store.tags.isNotEmpty || store.suggested.isNotEmpty || store.fresh.isNotEmpty) title('trendingPosts'),
          ]);
        },
      );
}

class _Person extends StatelessWidget {
  final Account account;
  final Relationship? relation;
  const _Person(this.account, this.relation, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 156,
      child: Material(
        color: cs.surfaceContainerLowest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: account.id, initial: account))),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Avatar(account.avatarUrl, size: 56, fallback: account.name),
              const SizedBox(height: 8),
              Text(account.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(account.acct, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              FollowButton(account, initial: relation),
            ]),
          ),
        ),
      ),
    );
  }
}
