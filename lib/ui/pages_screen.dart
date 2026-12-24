import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/branding.dart';
import '../core/models.dart';
import '../core/open_external.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'deleted_screen.dart';
import 'forms.dart';
import 'group_manage.dart' show InviteList;
import 'post_card.dart' show openLink;
import 'timeline.dart';
import 'widgets.dart';

/// The server's pages, with any waiting invitations to manage one.
class PagesScreen extends StatefulWidget {
  const PagesScreen({super.key});
  @override
  State<PagesScreen> createState() => _PagesScreenState();
}

class _PagesScreenState extends State<PagesScreen> {
  List<SocialPage>? _pages;
  List<Invite> _invites = const [];
  Object? _error;
  bool _all = false, _more = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    try {
      final p = await api.pages();
      if (!mounted) return;
      setState(() {
        _pages = p;
        _all = p.length < PagesApi.pagesAtOnce;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
    try {
      final i = await api.myPageInvites();
      if (mounted) setState(() => _invites = i);
    } catch (_) {}
  }

  Future<void> _next() async {
    if (_more || _all) return;
    _more = true;
    try {
      final p = await context.read<AppState>().api.pages(offset: _pages!.length);
      if (!mounted) return;
      setState(() {
        final have = {for (final x in _pages!) x.id};
        _pages!.addAll(p.where((x) => !have.contains(x.id)));
        _all = p.length < PagesApi.pagesAtOnce;
      });
    } catch (_) {
      if (mounted) setState(() => _all = true);
    } finally {
      _more = false;
    }
  }

  Future<void> _open(SocialPage p) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => SocialPageScreen(id: p.id, initial: p)));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final pages = _pages;
    final Widget body;
    if (pages == null) {
      body = _error == null ? const Center(child: CircularProgressIndicator()) : Notice(icon: Symbols.cloud_off, text: '${s('error')}\n${errorText(s, _error!)}', onRetry: _load);
    } else {
      body = ListView(padding: const EdgeInsets.only(top: 8, bottom: 96), children: [
        if (_invites.isNotEmpty)
          FormSection(title: s('pageInvites'), children: [
            for (final i in _invites)
              ListTile(
                key: ValueKey(i.id),
                title: Text(s.f('pageInviteFrom', {'name': i.inviter?.name ?? ''})),
                subtitle: Wrap(children: [
                  for (final yes in const [true, false])
                    TextButton(
                      onPressed: () async {
                        if (await attempt(context, () => api.answerPageInvite(i.id, yes))) _load();
                      },
                      child: Text(s(yes ? 'acceptRequest' : 'declineRequest')),
                    ),
                ]),
                onTap: i.pageId == null ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => SocialPageScreen(id: i.pageId!))),
              ),
          ]),
        if (pages.isEmpty) Notice(icon: Symbols.flag, text: s('pagesEmpty')),
        for (final p in pages)
          ListTile(
            key: ValueKey(p.id),
            leading: Avatar(p.avatarUrl, size: 48, fallback: p.name),
            title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text([isolated('@${p.handle}'), s.f('followersN', {'n': p.followers}), ?p.category].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => _open(p),
          ),
        if (!_all)
          Builder(builder: (_) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _next());
            return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
          }),
      ]);
    }
    return Scaffold(
      appBar: AppBar(title: Text(s('pages')), actions: [
        if (context.select((AppState a) => a.caps.staff))
          IconButton(
            tooltip: s('deletedPages'),
            icon: const Icon(Symbols.restore_from_trash),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const DeletedScreen(pages: true)));
              if (mounted) _load();
            },
          ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        icon: const Icon(Symbols.add),
        label: Text(s('pageNew')),
        onPressed: () async {
          final p = await Navigator.push<SocialPage>(context, MaterialPageRoute(builder: (_) => const PageFormScreen()));
          if (p != null && mounted) _open(p);
        },
      ),
      body: RefreshIndicator(onRefresh: _load, child: ContentWidth(child: body)),
    );
  }
}

class SocialPageScreen extends StatefulWidget {
  final String id;
  final SocialPage? initial;
  const SocialPageScreen({super.key, required this.id, this.initial});
  @override
  State<SocialPageScreen> createState() => _SocialPageScreenState();
}

class _SocialPageScreenState extends State<SocialPageScreen> {
  late SocialPage? _p = widget.initial;
  bool _fresh = false, _busy = false;
  Object? _error;
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await context.read<AppState>().api.page(widget.id);
      if (!mounted) return;
      setState(() {
        _p = p;
        _fresh = true;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _follow() async {
    setState(() => _busy = true);
    await attempt(context, () => context.read<AppState>().api.followPage(widget.id, !_p!.isFollowing));
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _compose() async {
    final ok = await Navigator.of(context, rootNavigator: true)
        .push<bool>(MaterialPageRoute(builder: (_) => ComposeScreen(target: PostTarget.page(_p!.id, _p!.name)), fullscreenDialog: true));
    if (ok == true && mounted) setState(() => _version++);
  }

  Widget _header(S s, SocialPage p) {
    final cs = Theme.of(context).colorScheme;
    // The page's own look, where its managers gave it one.
    final own = parseColor(p.color), banner = p.coverUrl ?? p.headerUrl, plain = own ?? cs.primaryContainer;
    final button = own == null
        ? null
        : FilledButton.styleFrom(backgroundColor: own, foregroundColor: ThemeData.estimateBrightnessForColor(own) == Brightness.dark ? Colors.white : Colors.black);
    final site = Uri.tryParse(p.website == null || p.website!.contains('://') ? p.website ?? '' : 'https://${p.website}');
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(color: cs.surfaceContainerLowest, borderRadius: BorderRadius.circular(16), border: Border.all(color: cs.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (banner != null) NetImage(banner, height: 120, fit: BoxFit.cover, fallback: SizedBox(height: 120, child: ColoredBox(color: plain))),
        if (own != null) SizedBox(height: banner == null ? 48 : 4, child: ColoredBox(color: own)),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Avatar(p.logoUrl ?? p.avatarUrl, size: 64, fallback: p.name),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  Text('@${p.handle}', textDirection: TextDirection.ltr, style: TextStyle(color: cs.onSurfaceVariant)),
                  Text([s.f('followersN', {'n': p.followers}), ?p.category].join(' · '), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                ]),
              ),
            ]),
            if (p.bio.trim().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: HtmlBody(p.bio, onLink: (u) => openLink(context, u), style: const TextStyle(fontSize: 15, height: 1.5))),
            if (site != null && site.host.isNotEmpty)
              TextButton.icon(
                icon: const Icon(Symbols.link, size: 18),
                label: Text(site.host, textDirection: TextDirection.ltr),
                onPressed: () => openExternal(site),
              ),
            const SizedBox(height: 12),
            if (_fresh)
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (p.role != 'owner')
                  p.isFollowing
                      ? OutlinedButton(onPressed: _busy ? null : _follow, child: Text(s('followingBtn')))
                      : FilledButton(style: button, onPressed: _busy ? null : _follow, child: Text(s('follow'))),
                if (p.canManage)
                  FilledButton.tonalIcon(
                    icon: const Icon(Symbols.settings, size: 18),
                    label: Text(s('manage')),
                    onPressed: () async {
                      final gone = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => PageManageScreen(page: p)));
                      if (!mounted) return;
                      gone == true ? Navigator.pop(context) : _load();
                    },
                  ),
              ])
            else
              const SizedBox(height: 40),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final p = _p;
    return Scaffold(
      appBar: AppBar(title: Text(p?.name ?? '')),
      floatingActionButton: p != null && p.canPost
          ? FloatingActionButton.extended(heroTag: null, icon: const Icon(Symbols.edit), label: Text(s('postAsPage')), onPressed: _compose)
          : null,
      body: p == null
          ? (_error == null ? const Center(child: CircularProgressIndicator()) : Notice(icon: Symbols.cloud_off, text: '${s('error')}\n${errorText(s, _error!)}', onRetry: _load))
          : PostList(
              key: ValueKey(_version),
              place: 'public',
              header: _header(s, p),
              load: (m) => api.pagePosts(p.id, maxId: m),
              empty: Notice(icon: Symbols.forum, text: s('noPostsYet')),
            ),
    );
  }
}

/// A new page, or the details of one.
class PageFormScreen extends StatefulWidget {
  final SocialPage? page;
  const PageFormScreen({super.key, this.page});
  @override
  State<PageFormScreen> createState() => _PageFormScreenState();
}

class _PageFormScreenState extends State<PageFormScreen> {
  late final _handle = TextEditingController(text: widget.page?.handle);
  late final _name = TextEditingController(text: widget.page?.name);
  late final _bio = TextEditingController(text: widget.page == null ? '' : ComposeScreen.plainText(widget.page!.bio));
  late final _website = TextEditingController(text: widget.page?.website);
  late final _category = TextEditingController(text: widget.page?.category);
  late String? _avatar = widget.page?.avatarUrl, _header = widget.page?.headerUrl;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_handle, _name, _bio, _website, _category]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final old = widget.page;
    final handle = _handle.text.trim().replaceFirst('@', '');
    if (old == null && !RegExp(r'^[a-zA-Z0-9_]{1,20}$').hasMatch(handle)) return toast(context, s('pageHandleHint'));
    if (_name.text.trim().isEmpty) return toast(context, s('nameRequired'));
    setState(() => _busy = true);
    SocialPage? made;
    final ok = await attempt(context, () async {
      final body = {
        'display_name': _name.text.trim(),
        'website': _website.text.trim().isEmpty ? null : _website.text.trim(),
        'category': _category.text.trim().isEmpty ? null : _category.text.trim(),
        'bio': _bio.text.trim(),
      };
      if (old != null) return api.updatePage(old.id, body);
      if (!await api.handleFree(handle)) throw s('handleTaken');
      made = await api.createPage({'handle': handle, 'description': _bio.text.trim(), ...body});
    }, done: old == null ? null : s('saved'));
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, made);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final old = widget.page;
    return Scaffold(
      appBar: AppBar(title: Text(s(old == null ? 'pageNew' : 'general'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          FormSection(children: [
            if (old == null)
              FormInput(_handle, s('pageHandle'), max: 20, help: s('pageHandleHint'))
            else
              PictureEditor(
                avatarUrl: _avatar,
                headerUrl: _header,
                name: _name.text,
                onPicked: (url, {required header}) async {
                  await context.read<AppState>().api.updatePage(old.id, {header ? 'header_url' : 'avatar_url': url});
                  if (mounted) setState(() => header ? _header = url : _avatar = url);
                },
              ),
            FormInput(_name, s('name'), max: 50),
            FormInput(_bio, s('description'), max: 500, lines: 3),
            FormInput(_website, s('website'), type: TextInputType.url),
            FormInput(_category, s('category')),
          ]),
          Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: _busy ? null : _save, child: Text(s(old == null ? 'create' : 'save')))),
        ]),
      ),
    );
  }
}

/// Running a page (PageManageModal.svelte). Pops true when it is deleted.
class PageManageScreen extends StatelessWidget {
  final SocialPage page;
  const PageManageScreen({super.key, required this.page});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    void open(String title, Widget body) =>
        Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: Text(title)), body: ContentWidth(child: body))));
    return Scaffold(
      appBar: AppBar(title: Text(s('manage'))),
      body: ContentWidth(
        child: ListView(children: [
          FormSection(title: page.name, children: [
            ListTile(
              leading: const Icon(Symbols.tune),
              title: Text(s('general')),
              trailing: const Icon(Symbols.chevron_right),
              onTap: () async {
                // Its state now, not as it was when this page opened.
                SocialPage? p;
                if (!await attempt(context, () async => p = await api.page(page.id)) || !context.mounted) return;
                Navigator.push(context, MaterialPageRoute(builder: (_) => PageFormScreen(page: p)));
              },
            ),
            ListTile(
              leading: const Icon(Symbols.palette),
              title: Text(s('pageLook')),
              trailing: const Icon(Symbols.chevron_right),
              onTap: () => open(s('pageLook'), Loaded(load: () => api.page(page.id), builder: (_, p, reload) => _PageLook(page: p, reload: reload))),
            ),
            ListTile(
              leading: const Icon(Symbols.manage_accounts),
              title: Text(s('managers')),
              trailing: const Icon(Symbols.chevron_right),
              onTap: () => open(s('managers'), _Managers(page: page)),
            ),
            ListTile(
              leading: const Icon(Symbols.mail),
              title: Text(s('invites')),
              trailing: const Icon(Symbols.chevron_right),
              onTap: () => open(
                s('invites'),
                InviteList(load: () => api.pageInvites(page.id), invite: (a) => api.inviteToPage(page.id, a), cancel: (i) => api.cancelPageInvite(page.id, i)),
              ),
            ),
          ]),
          if (page.role == 'owner')
            FormSection(children: [
              ListTile(
                leading: Icon(Symbols.delete, color: Theme.of(context).colorScheme.error),
                title: Text(s('danger'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () async {
                  final ok = await askText(context, s.f('deletePageConfirm', {'name': page.handle}), mustBe: page.handle, action: s('delete'));
                  if (ok == null || !context.mounted) return;
                  if (await attempt(context, () => api.deletePage(page.id)) && context.mounted) Navigator.pop(context, true);
                },
              ),
            ]),
        ]),
      ),
    );
  }
}

/// The logo, cover and colour of a page. Each is saved as it is chosen.
class _PageLook extends StatelessWidget {
  final SocialPage page;
  final Future<void> Function() reload;
  const _PageLook({required this.page, required this.reload});

  static const _colors = ['#6C3EDD', '#2563EB', '#0F766E', '#15803D', '#B45309', '#C2410C', '#BE123C', '#A21CAF', '#475569'];

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final api = context.read<AppState>().api;
    Future<void> set(Map<String, String?> look) async {
      if (await attempt(context, () => api.brandPage(page.id, look), done: s('saved'))) await reload();
    }

    final now = parseColor(page.color);
    final listed = _colors.any((c) => parseColor(c) == now);
    Widget swatch(String? value, {required bool chosen}) {
      final color = parseColor(value);
      return Semantics(
        button: true,
        selected: chosen,
        label: value ?? s('pageColorNone'),
        child: Tooltip(
          message: value ?? s('pageColorNone'),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: chosen ? null : () => set({'theme_color': value}),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color ?? cs.surfaceContainerHigh,
                shape: BoxShape.circle,
                border: Border.all(color: chosen ? cs.onSurface : cs.outlineVariant, width: chosen ? 3 : 1),
              ),
              child: value == null ? Icon(Symbols.format_color_reset, size: 20, color: cs.onSurfaceVariant) : null,
            ),
          ),
        ),
      );
    }

    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      FormSection(hint: s('pageLookHint'), children: [
        PictureEditor(
          avatarUrl: page.logoUrl ?? page.avatarUrl,
          headerUrl: page.coverUrl ?? page.headerUrl,
          name: page.name,
          onPicked: (url, {required header}) async {
            await api.brandPage(page.id, {header ? 'cover_image_url' : 'logo_url': url});
            await reload();
          },
        ),
        if (page.logoUrl != null || page.coverUrl != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(onPressed: () => set({'logo_url': null, 'cover_image_url': null}), child: Text(s('pageLookReset'))),
          ),
      ]),
      FormSection(title: s('pageColor'), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Wrap(spacing: 12, runSpacing: 12, children: [
            swatch(null, chosen: now == null),
            for (final c in _colors) swatch(c, chosen: parseColor(c) == now),
            if (now != null && !listed) swatch(page.color, chosen: true),
          ]),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () async {
              final v = await askText(context, s('pageColorOther'), initial: page.color ?? '', hint: s('pageColorHint'), max: 7);
              if (v == null || !context.mounted) return;
              if (!RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(v)) return toast(context, s('pageColorBad'));
              await set({'theme_color': v.startsWith('#') ? v : '#$v'});
            },
            child: Text(s('pageColorOther')),
          ),
        ),
      ]),
    ]);
  }
}

class _Managers extends StatelessWidget {
  final SocialPage page;
  const _Managers({required this.page});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Loaded(
      load: () => api.pageRoles(page.id),
      builder: (c, l, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(children: [
          for (final r in l)
            if (r.account != null)
              AccountTile(
                r.account!,
                key: ValueKey(r.id),
                note: s('role_${r.role}'),
                trailing: r.role == 'owner'
                    ? null
                    : PopupMenuButton<String>(
                        onSelected: (v) async {
                          // The server has no "change": the old role goes, the
                          // new one is given, and if that fails the old returns.
                          await attempt(c, () async {
                            await api.removePageRole(page.id, r.id);
                            if (v == 'remove') return;
                            try {
                              await api.addPageRole(page.id, r.account!.id, v);
                            } catch (_) {
                              await api.addPageRole(page.id, r.account!.id, r.role);
                              rethrow;
                            }
                          });
                          reload();
                        },
                        itemBuilder: (_) => [
                          for (final v in const ['admin', 'editor', 'moderator'])
                            if (v != r.role) PopupMenuItem(value: v, child: Text('${s('changeRole')}: ${s('role_$v')}')),
                          PopupMenuItem(value: 'remove', child: Text(s('remove'))),
                        ],
                      ),
              ),
        ]),
      ),
    );
  }
}
