import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'post_card.dart';
import 'profile_screen.dart';
import 'timeline.dart';
import 'widgets.dart';

/// Search on top; below it the server's local and federated feeds.
class ExploreView extends StatefulWidget {
  const ExploreView({super.key});
  @override
  State<ExploreView> createState() => _ExploreViewState();
}

class _ExploreViewState extends State<ExploreView> {
  final _q = TextEditingController();
  Timer? _debounce;
  ({List<Account> accounts, List<Post> posts, List<String> tags})? _res;
  bool _searching = false;
  String _last = '';

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () => _search(v.trim()));
  }

  Future<void> _search(String q) async {
    if (q == _last) return;
    _last = q;
    if (q.length < 2) {
      setState(() => _res = null);
      return;
    }
    setState(() => _searching = true);
    try {
      final r = await context.read<AppState>().api.search(q);
      if (mounted && q == _last) setState(() => _res = r);
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final searchBox = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: ContentWidth(
        child: TextField(
          controller: _q,
          onChanged: _onChanged,
          onSubmitted: (v) => _search(v.trim()),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: s('searchHint'),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _q.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _q.clear();
                      _last = '';
                      setState(() => _res = null);
                    }),
          ),
        ),
      ),
    );

    if (_res != null || _searching) {
      final r = _res;
      return Column(children: [
        searchBox,
        if (_searching) const LinearProgressIndicator(),
        Expanded(
          child: ContentWidth(
            child: ListView(children: [
              if (r != null && r.accounts.isNotEmpty) ...[
                _Section(s('people')),
                for (final a in r.accounts)
                  ListTile(
                    leading: Avatar(a.avatarUrl, fallback: a.name),
                    title: Text(a.name),
                    subtitle: Text(a.acct, textDirection: TextDirection.ltr),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: a.id, initial: a))),
                  ),
              ],
              if (r != null && r.tags.isNotEmpty) ...[
                _Section(s('tags')),
                Wrap(spacing: 8, children: [
                  for (final t in r.tags)
                    ActionChip(
                      label: Text('#$t'),
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(tag: t))),
                    ),
                ]),
              ],
              if (r != null && r.posts.isNotEmpty) ...[
                _Section(s('posts')),
                for (final p in r.posts) PostCard(post: p),
              ],
              if (r != null && r.accounts.isEmpty && r.tags.isEmpty && r.posts.isEmpty) Notice(icon: Icons.search_off, text: s('empty')),
            ]),
          ),
        ),
      ]);
    }

    return DefaultTabController(
      length: 2,
      child: Column(children: [
        searchBox,
        TabBar(tabs: [Tab(text: s('local')), Tab(text: s('federated'))]),
        Expanded(
          child: TabBarView(children: [
            PostList(storeAs: 'local', load: (m) => api.timeline('local', maxId: m)),
            PostList(storeAs: 'public', load: (m) => api.timeline('public', maxId: m)),
          ]),
        ),
      ]),
    );
  }
}

class _Section extends StatelessWidget {
  final String text;
  const _Section(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
}
