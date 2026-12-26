import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'discover.dart';
import 'feed_tabs.dart';
import 'forms.dart';
import 'groups_screen.dart';
import 'post_card.dart';
import 'profile_screen.dart';
import 'timeline.dart';
import 'widgets.dart';

/// The web's Explore: Local / Shared / Global / Trending pills (Trending first
/// shown), and search results here too (the header's search opens it).
class ExploreView extends StatefulWidget {
  const ExploreView({super.key});
  @override
  State<ExploreView> createState() => ExploreViewState();
}

class ExploreViewState extends State<ExploreView> {
  final _q = TextEditingController();
  final _focus = FocusNode();
  late final _discover = DiscoverStore(context.read<AppState>());

  /// One for each set of tabs: they change when the server's settings arrive.
  final _feeds = {false: GlobalKey<TabbedFeedState>(), true: GlobalKey<TabbedFeedState>()};
  bool _community = false;
  GlobalKey<TabbedFeedState> get _feed => _feeds[_community]!;
  bool _searchOpen = false;

  /// Shows the search field and focuses it (the header's search button).
  void openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void scrollToTop() => _feed.currentState?.scrollToTop();
  void refresh() => _feed.currentState?.refresh();

  void _closeSearch() {
    _q.clear();
    _last = '';
    _focus.unfocus();
    setState(() {
      _res = null;
      _searchOpen = false;
    });
  }
  Timer? _debounce;
  ({List<Account> accounts, List<Post> posts, List<String> tags, List<Group> groups})? _res;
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
      if (mounted) toast(context, errorText(S.of(context), e));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    _discover.dispose();
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    _community = context.select<AppState, bool>((a) => a.server?.communityFeed ?? false);
    final searchBox = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: ContentWidth(
        child: AutoDirection(
          controller: _q,
          builder: (dir) => TextField(
            controller: _q,
            textDirection: dir,
            focusNode: _focus,
            onChanged: _onChanged,
            onSubmitted: (v) => _search(v.trim()),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: s('searchHint'),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(icon: const Icon(Icons.close), onPressed: _closeSearch),
            ),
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
              if (r != null && r.groups.isNotEmpty) ...[
                _Section(s('groups')),
                for (final g in r.groups)
                  ListTile(
                    leading: Avatar(g.avatarUrl, fallback: g.name),
                    title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(s.f('members', {'n': g.members}), maxLines: 1),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GroupScreen(id: g.id, initial: g))),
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
              if (r != null && r.accounts.isEmpty && r.tags.isEmpty && r.posts.isEmpty && r.groups.isEmpty) Notice(icon: Icons.search_off, text: s('empty')),
            ]),
          ),
        ),
      ]);
    }

    return Column(children: [
      if (_searchOpen) searchBox,
      Expanded(
        child: TabbedFeed(
          key: _feed,
          initial: _community ? 3 : 2,
          header: Discover(_discover),
          headerOn: 'trending',
          onReload: _discover.load,
          tabs: [
            (kind: 'local', label: s('tabLocal'), icon: Symbols.home),
            if (_community) (kind: 'community', label: s('tabCommunity'), icon: Symbols.repeat),
            (kind: 'global', label: s('tabGlobal'), icon: Symbols.public),
            (kind: 'trending', label: s('tabTrending'), icon: Symbols.trending_up),
          ],
        ),
      ),
    ]);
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
