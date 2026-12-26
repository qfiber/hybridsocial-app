import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/desktop_window.dart';
import '../core/filters.dart';
import '../core/models.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart' show formatWhen;
import 'forms.dart';
import 'timeline.dart';
import 'voice.dart';
import 'widgets.dart';

// The website's settings that daily use needs, page by page
// (frontend/src/routes/(app)/settings). Account, security and moving
// open there (AccountOnWebPage); developer settings are only there.

Widget _page(BuildContext context, String title, Widget body, {Widget? bottom}) =>
    Scaffold(appBar: AppBar(title: Text(title)), body: ContentWidth(child: body), bottomNavigationBar: bottom);

/// Name, bio, pictures, details and profile fields.
class ProfileEditPage extends StatelessWidget {
  const ProfileEditPage({super.key});
  @override
  Widget build(BuildContext context) => _page(
        context,
        S.of(context)('editProfile'),
        Loaded(load: context.read<AppState>().api.myProfile, builder: (_, me, reload) => _ProfileForm(me: me, reload: reload)),
      );
}

class _ProfileForm extends StatefulWidget {
  final Map<String, dynamic> me;
  final Future<void> Function() reload;
  const _ProfileForm({required this.me, required this.reload});
  @override
  State<_ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<_ProfileForm> {
  late final _name = TextEditingController(text: _text('display_name'));
  late final _bio = TextEditingController(text: _text('bio'));
  late final _location = TextEditingController(text: _text('location'));
  late String? _birthday = widget.me['birthday'] as String?;
  late bool _badge = widget.me['show_badge'] != false;
  late String? _avatar = widget.me['avatar_url'] as String?;
  late String? _header = widget.me['header_url'] as String?;
  late final _fields = [
    for (final f in (widget.me['profile_fields'] as List?) ?? const [])
      if (f is Map) (TextEditingController(text: '${f['name'] ?? ''}'), TextEditingController(text: '${f['value'] ?? ''}')),
  ];
  bool _saving = false, _changed = false;

  String _text(String k) => widget.me[k] is String ? widget.me[k] as String : '';
  int get _maxFields {
    final l = widget.me['limits'];
    return l is Map && l['profile_fields'] is num ? (l['profile_fields'] as num).toInt() : 0;
  }

  bool get _hasRole => (widget.me['roles'] is List && (widget.me['roles'] as List).isNotEmpty) || widget.me['is_admin'] == true;

  @override
  void dispose() {
    for (final c in [_name, _bio, _location, for (final f in _fields) ...[f.$1, f.$2]]) {
      c.dispose();
    }
    super.dispose();
  }

  void _touch([VoidCallback? f]) => setState(() {
        f?.call();
        _changed = true;
      });

  Future<void> _save() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    setState(() => _saving = true);
    final ok = await attempt(context, () async {
      final j = await app.api.updateProfile({
        'display_name': _name.text.trim(),
        'bio': _bio.text.trim(),
        'location': _location.text.trim().isEmpty ? null : _location.text.trim(),
        'birthday': _birthday,
        if (_hasRole) 'show_badge': _badge,
        // Left alone when the tier has none, so nothing already there is lost.
        if (_maxFields > 0)
          'profile_fields': [
            for (final (k, v) in _fields)
              if (k.text.trim().isNotEmpty) {'name': k.text.trim(), 'value': v.text.trim()},
          ],
      });
      if (j['id'] != null) app.updateMe(Account.fromJson(j));
    }, done: s('settings.profile_saved'));
    if (mounted) {
      setState(() {
        _saving = false;
        if (ok) _changed = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    Widget field(TextEditingController c, String label, {int? max, int lines = 1, String? hint}) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            controller: c,
            textDirection: textDirectionOf(c.text),
            maxLength: max,
            minLines: lines,
            maxLines: lines == 1 ? 1 : 8,
            decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
            onChanged: (_) => _touch(),
          ),
        );
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        final nav = Navigator.of(context);
        if (await confirm(context, s('settings.profile_unsaved'), s('settings.profile_discard'))) {
          setState(() => _changed = false);
          WidgetsBinding.instance.addPostFrameCallback((_) => nav.pop());
        }
      },
      child: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            FormSection(title: s('settings.profile_pictures_title'), hint: s('settings.profile_pictures_desc'), children: [
              const SizedBox(height: 8),
              PictureEditor(
                avatarUrl: _avatar,
                headerUrl: _header,
                name: _name.text,
                onPicked: (url, {required header}) async {
                  final j = await app.api.updateProfile({header ? 'header_url' : 'avatar_url': url});
                  if (j['id'] != null) app.updateMe(Account.fromJson(j));
                  if (!mounted) return;
                  setState(() => header ? _header = url : _avatar = url);
                  if (context.mounted) toast(context, s(header ? 'settings.profile_header_updated' : 'settings.profile_avatar_updated'));
                },
              ),
            ]),
            FormSection(title: s('settings.profile_basics_title'), hint: s('settings.profile_basics_desc'), children: [
              field(_name, s('settings.profile_display_name'), max: 50, hint: s('settings.profile_display_name_placeholder')),
              field(_bio, s('settings.profile_bio'), max: 500, lines: 3, hint: s('settings.profile_bio_placeholder')),
              ListTile(
                title: Text(isolated('@${_text('handle')}')),
                subtitle: Text(s('settings.profile_handle_help')),
              ),
            ]),
            FormSection(title: s('settings.profile_details_title'), hint: s('settings.profile_details_desc'), children: [
              field(_location, s('settings.profile_location'), max: 100, hint: s('settings.profile_location_placeholder')),
              ListTile(
                leading: const Icon(Symbols.cake),
                title: Text(s('settings.profile_birthday')),
                subtitle: Text(_birthday ?? s('settings.profile_birthday_help')),
                trailing: _birthday == null ? null : IconButton(tooltip: s('clear'), icon: const Icon(Symbols.close), onPressed: () => _touch(() => _birthday = null)),
                onTap: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(context: context, firstDate: DateTime(1900), lastDate: now, initialDate: DateTime.tryParse(_birthday ?? '') ?? DateTime(now.year - 20));
                  if (d != null) _touch(() => _birthday = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
                },
              ),
            ]),
            FormSection(
              title: s('settings.profile_fields_title'),
              hint: _maxFields == 0 ? s('settings.profile_fields_upgrade') : s('settings.profile_fields_desc'),
              children: [
                if (_maxFields > 0) ...[
                  for (final f in _fields)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 0),
                      child: Row(children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                              controller: f.$1,
                              textDirection: textDirectionOf(f.$1.text),
                              maxLength: 60,
                              decoration: InputDecoration(hintText: s('settings.profile_fields_label_placeholder'), counterText: '', isDense: true, border: const OutlineInputBorder()),
                              onChanged: (_) => _touch()),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: TextField(
                              controller: f.$2,
                              textDirection: textDirectionOf(f.$2.text),
                              maxLength: 280,
                              decoration: InputDecoration(hintText: s('settings.profile_fields_value_placeholder'), counterText: '', isDense: true, border: const OutlineInputBorder()),
                              onChanged: (_) => _touch()),
                        ),
                        IconButton(tooltip: s('settings.profile_fields_remove'), icon: const Icon(Symbols.close), onPressed: () => _touch(() => _fields.remove(f))),
                      ]),
                    ),
                  ListTile(
                    leading: const Icon(Symbols.add),
                    title: Text(s('settings.profile_fields_add')),
                    subtitle: Text(s.f('settings.profile_fields_used', {'used': _fields.length, 'max': _maxFields})),
                    enabled: _fields.length < _maxFields,
                    onTap: () => _touch(() => _fields.add((TextEditingController(), TextEditingController()))),
                  ),
                ],
              ],
            ),
            if (_hasRole)
              FormSection(children: [
                SwitchListTile(
                  title: Text(s('settings.profile_badge_label')),
                  subtitle: Text(s('settings.profile_badge_help')),
                  value: _badge,
                  onChanged: (v) => _touch(() => _badge = v),
                ),
              ]),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _changed && !_saving ? _save : null,
                child: Text(_changed ? s('settings.profile_save') : s('settings.profile_all_saved')),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Home's first tab, autoplay, compact cards and how replies are laid out:
/// the account's preferences, the same ones the website uses. Goes inside
/// the appearance page.
class FeedPreferences extends StatelessWidget {
  const FeedPreferences({super.key});

  /// The website's list (frontend/src/locales/meta.json).
  static const postingLanguages = <(String?, String)>[
    ('ar', 'العربية'),
    ('en', 'English'),
    ('he', 'עברית'),
    ('es', 'Español'),
    ('fr', 'Français'),
    ('de', 'Deutsch'),
    ('ja', '日本語'),
    ('zh', '中文'),
    ('ko', '한국어'),
    ('pt', 'Português'),
    ('ru', 'Русский'),
    ('fa', 'فارسی'),
    ('tr', 'Türkçe'),
  ];
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    final caps = app.caps;
    void set(String key, Object? value, Object? before) => attempt(context, () => app.setPreference(key, value, before));
    const tabs = ['chronological', 'algorithmic', 'trending'];
    return FormSection(title: s('settings.feed_media_title'), hint: s('settings.feed_media_desc'), children: [
      ChoiceTile<int>(
        title: s('settings.home_tab_label'),
        help: s('settings.home_tab_help'),
        value: caps.homeTab,
        options: [(0, s('tabLatest')), (1, s('tabForYou')), (2, s('tabTop'))],
        onChanged: (v) => set('feed_algorithm', tabs[v], tabs[caps.homeTab]),
      ),
      ChoiceTile<bool>(
        title: s('settings.reply_layout_label'),
        help: s('settings.reply_layout_help'),
        value: caps.flatReplies,
        options: [(false, s('settings.reply_layout_threaded')), (true, s('settings.reply_layout_flat'))],
        onChanged: (v) => set('reply_layout', v ? 'flat' : 'threaded', v ? 'threaded' : 'flat'),
      ),
      ChoiceTile<String?>(
        title: s('settings.posting_language_title'),
        help: s('settings.posting_language_desc'),
        value: caps.language,
        options: [(null, s('settings.posting_language_none')), ...postingLanguages],
        onChanged: (v) => set('default_language', v, caps.language),
      ),
      SwitchListTile(
        title: Text(s('settings.autoplay_label')),
        subtitle: Text(s('settings.autoplay_help')),
        value: caps.autoplay,
        onChanged: (v) => set('auto_play_media', v, !v),
      ),
      SwitchListTile(
        title: Text(s('settings.compact_mode_label')),
        subtitle: Text(s('settings.compact_mode_help')),
        value: caps.compact,
        onChanged: (v) => set('compact_mode', v, !v),
      ),
      SwitchListTile(
        title: Text(s('settings.privacy_remote_media')),
        subtitle: Text(s('settings.privacy_remote_media_help')),
        value: app.remoteMedia,
        onChanged: app.setRemoteMedia,
      ),
      if (CleanVoiceSwitch.offered) const CleanVoiceSwitch(),
      const SendVoiceSwitch(),
      if (DesktopWindow.offered) ...[
        ListTile(title: Text(s('closeAction')), subtitle: Text(s('closeActionHint'))),
        RadioGroup<String>(
          groupValue: app.closeAction,
          onChanged: (v) => app.setCloseAction(v!),
          child: Column(children: [
            for (final a in DesktopWindow.actions) RadioListTile<String>(value: a, title: Text(s('close_$a'))),
          ]),
        ),
      ],
    ]);
  }
}

/// Which events notify, in the app, by push and by email.
class NotificationPrefsPage extends StatelessWidget {
  const NotificationPrefsPage({super.key});

  static const _groups = [
    ('people', ['follow', 'follow_request', 'mention', 'mention_everyone', 'reply', 'quote', 'direct_message']),
    ('engagement', ['reaction', 'boost', 'poll_ended']),
    ('communities', ['group_invite', 'group_application', 'page_invite']),
  ];
  /// Sent only by push: the app has its own list of conversations.
  static const _new = {'mention_everyone', 'direct_message'};

  static const _pushOnly = {'direct_message'};

  static const _staff = ['admin_new_report', 'admin_new_appeal', 'admin_pending_account', 'moderation_queue', 'admin_backup_failed'];

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return _page(
      context,
      s('settings.nav_notifications'),
      Loaded(
        failed: s('settings.notif_load_failed'),
        load: () async {
          final prefs = await api.notificationPrefs();
          // The digest only where the server sends one; not worth an error.
          var digest = <String, dynamic>{};
          try {
            final (server, me) = await (api.serverDetails(), api.myProfile()).wait;
            if (server['notification_digest_enabled'] == true) digest = {'now': (me['preferences'] as Map?)?['notification_digest'] ?? 'off'};
          } catch (_) {}
          return (prefs: prefs, digest: digest['now'] as String?);
        },
        builder: (c, v, _) => ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 4), child: Text(s('settings.notif_intro'))),
          for (final (name, types) in _groups)
            FormSection(title: s('settings.notif_group_$name'), children: [
              for (final t in types)
                // A server that doesn't know the event yet has nothing to switch.
                if (v.prefs[t] != null || !_new.contains(t)) _NotificationPref(type: t, initial: v.prefs[t] ?? const {'in_app': true, 'push': true, 'email': false}, pushOnly: _pushOnly.contains(t)),
            ]),
          if (_staff.any(v.prefs.containsKey))
            FormSection(title: s('settings.notif_staff_title'), hint: s('settings.notif_staff_desc'), children: [
              for (final t in _staff) if (v.prefs[t] != null) _NotificationPref(type: t, initial: v.prefs[t]!, emailOnly: true),
            ]),
          if (v.digest != null) _Digest(initial: v.digest!),
        ]),
      ),
    );
  }
}

class _NotificationPref extends StatefulWidget {
  final String type;
  final Map<String, bool> initial;
  final bool emailOnly, pushOnly;
  const _NotificationPref({required this.type, required this.initial, this.emailOnly = false, this.pushOnly = false});
  @override
  State<_NotificationPref> createState() => _NotificationPrefState();
}

class _NotificationPrefState extends State<_NotificationPref> {
  late Map<String, bool> _on = {...widget.initial};

  Future<void> _set(String channel, bool v) async {
    final before = _on;
    setState(() => _on = {..._on, channel: v});
    final ok = await attempt(context, () => context.read<AppState>().api.setNotificationPref(widget.type, _on));
    if (!ok && mounted) setState(() => _on = {..._on, channel: before[channel] ?? false});
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final event = s('settings.notif_${widget.type}');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(event, style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(s('settings.notif_${widget.type}_desc'), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, children: [
          for (final c in widget.emailOnly ? const ['email'] : widget.pushOnly ? const ['push'] : const ['in_app', 'push', 'email'])
            Semantics(
              label: s.f('settings.notif_toggle_label', {'channel': s('settings.notif_channel_$c'), 'event': event}),
              child: FilterChip(label: Text(s('settings.notif_channel_$c')), selected: _on[c] ?? false, onSelected: (v) => _set(c, v)),
            ),
        ]),
      ]),
    );
  }
}

class _Digest extends StatefulWidget {
  final String initial;
  const _Digest({required this.initial});
  @override
  State<_Digest> createState() => _DigestState();
}

class _DigestState extends State<_Digest> {
  late String _v = widget.initial;
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return FormSection(title: s('settings.notif_digest_title'), hint: s('settings.notif_digest_desc'), children: [
      ChoiceTile<String>(
        title: s('settings.notif_digest_label'),
        help: s('settings.notif_digest_help'),
        value: _v,
        options: [for (final k in const ['off', 'daily', 'weekly']) (k, s('settings.notif_digest_$k'))],
        onChanged: (v) async {
          final before = _v;
          setState(() => _v = v);
          if (!await attempt(context, () => context.read<AppState>().setPreference('notification_digest', v, before)) && mounted) setState(() => _v = before);
        },
      ),
    ]);
  }
}

/// Who can see, find, message and invite the account.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return _page(
      context,
      s('settings.nav_privacy'),
      Loaded(
        load: () async {
          final me = await api.myProfile();
          ({String from, bool groups})? dm;
          try {
            dm = await api.messagePrefs();
          } catch (_) {}
          return (me, dm);
        },
        builder: (_, v, _) => _PrivacyForm(me: v.$1, dm: v.$2),
      ),
    );
  }
}

class _PrivacyForm extends StatefulWidget {
  final Map<String, dynamic> me;
  final ({String from, bool groups})? dm;
  const _PrivacyForm({required this.me, this.dm});
  @override
  State<_PrivacyForm> createState() => _PrivacyFormState();
}

class _PrivacyFormState extends State<_PrivacyForm> {
  late final _v = <String, dynamic>{...widget.me, 'dm_from': widget.dm?.from, 'dm_groups': widget.dm?.groups};

  /// Each change is saved by itself, and taken back if it isn't.
  Future<void> _set(String key, Object? value, {Future<void> Function()? save}) async {
    final before = _v[key];
    final app = context.read<AppState>();
    setState(() => _v[key] = value);
    final ok = await attempt(context, save ?? () => app.api.updateProfile({key: value}));
    if (!ok && mounted) setState(() => _v[key] = before);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    Widget toggle(String key, String text, {bool fallback = false}) => SwitchListTile(
          title: Text(s('settings.$text')),
          subtitle: Text(s('settings.${text}_help')),
          value: _v[key] is bool ? _v[key] as bool : fallback,
          onChanged: (v) => _set(key, v),
        );
    final invites = [for (final k in const ['anyone', 'only_follows', 'nobody']) (k, s('settings.invite_$k'))];
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      FormSection(title: s('settings.privacy_profile_title'), hint: s('settings.privacy_profile_desc'), children: [
        toggle('is_locked', 'privacy_locked'),
        toggle('discoverable', 'privacy_discoverable', fallback: true),
        toggle('allow_unfurl', 'privacy_unfurl', fallback: true),
        toggle('hide_follow_counts', 'privacy_hide_counts'),
      ]),
      FormSection(title: s('settings.privacy_posts_title'), hint: s('settings.privacy_posts_desc'), children: [
        ChoiceTile<String>(
          title: s('settings.privacy_default_visibility'),
          help: s('settings.privacy_default_visibility_help'),
          value: '${_v['default_visibility'] ?? 'public'}',
          options: [for (final k in const ['public', 'followers', 'direct']) (k, s('settings.visibility_$k'))],
          onChanged: (v) => _set('default_visibility', v, save: () => app.setDefaultVisibility(v)),
        ),
        ChoiceTile<int?>(
          title: s('settings.privacy_auto_delete'),
          help: s('settings.privacy_auto_delete_help'),
          value: _v['auto_delete_after_months'] is num ? (_v['auto_delete_after_months'] as num).toInt() : null,
          options: [
            (null, s('settings.privacy_auto_delete_off')),
            for (var n = 1; n <= 12; n++) (n, s.f(n == 1 ? 'settings.privacy_auto_delete_after_one' : 'settings.privacy_auto_delete_after_other', {'n': n})),
          ],
          onChanged: (v) async {
            // It deletes for good, so turning it on asks first.
            if (v != null && !await confirm(context, s('settings.privacy_auto_delete_help'), s('continue'))) return;
            _set('auto_delete_after_months', v);
          },
        ),
      ]),
      FormSection(
        title: s('settings.privacy_messages_title'),
        hint: widget.dm == null ? s('settings.privacy_dm_load_failed') : s('settings.privacy_messages_desc'),
        children: [
          if (widget.dm != null) ...[
            ChoiceTile<String>(
              title: s('settings.privacy_dm_policy'),
              value: '${_v['dm_from']}',
              options: [
                ('everyone', s('settings.dm_everyone')),
                ('followers', s('settings.dm_followers')),
                ('mutual_followers', s('settings.dm_mutuals')),
                ('nobody', s('settings.dm_nobody')),
              ],
              onChanged: (v) => _set('dm_from', v, save: () => app.api.setMessagePrefs({'allow_dms_from': v})),
            ),
            SwitchListTile(
              title: Text(s('settings.privacy_group_dms')),
              subtitle: Text(s('settings.privacy_group_dms_help')),
              value: _v['dm_groups'] == true,
              onChanged: (v) => _set('dm_groups', v, save: () => app.api.setMessagePrefs({'allow_group_dms': v})),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(s('settings.privacy_dm_encryption'), style: TextStyle(fontSize: 13, height: 1.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ],
      ),
      FormSection(title: s('settings.privacy_invites_title'), hint: s('settings.privacy_invites_desc'), children: [
        ChoiceTile<String>(title: s('settings.privacy_group_invites'), value: '${_v['allow_group_invites'] ?? 'anyone'}', options: invites, onChanged: (v) => _set('allow_group_invites', v)),
        ChoiceTile<String>(title: s('settings.privacy_page_invites'), value: '${_v['allow_page_invites'] ?? 'anyone'}', options: invites, onChanged: (v) => _set('allow_page_invites', v)),
      ]),
    ]);
  }
}

/// Followed and muted hashtags.
class TagsPage extends StatelessWidget {
  const TagsPage({super.key});

  static final _valid = RegExp(r'^[\p{L}\p{M}\p{N}_]+$', unicode: true);

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    final api = app.api;
    return _page(
      context,
      s('settings.nav_tags'),
      Loaded(
        failed: s('settings.tags_load_failed'),
        load: () async {
          final (followed, filters) = await (api.followedTags(), api.filters()).wait;
          // The server keeps a muted tag as a filter that hides "#tag".
          final muted = {for (final f in filters) if (f.hide && f.wholeWord && RegExp(r'^#\S+$').hasMatch(f.phrase)) f.phrase.substring(1)};
          return (followed: followed, muted: muted.toList());
        },
        builder: (c, v, reload) {
          Widget section(String kind, List<String> tags, Future<void> Function(String tag, bool on) call) {
            final follow = kind == 'followed';
            Future<void> set(String tag, bool on) async {
              if (await attempt(c, () => call(tag, on), done: s.f('settings.tags_${on ? kind : (follow ? 'unfollowed' : 'unmuted')}', {'tag': tag, 'name': tag}))) {
                if (!follow) app.refreshFilters();
                await reload();
              }
            }

            return FormSection(title: s('settings.tags_${kind}_title'), hint: s('settings.tags_${kind}_desc'), children: [
              for (final t in tags)
                ListTile(
                  title: Text(isolated('#$t')),
                  trailing: TileButton(onPressed: () => set(t, false), label: s(follow ? 'settings.tags_unfollow' : 'settings.tags_unmute')),
                  onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => TagScreen(tag: t))),
                ),
              if (tags.isEmpty) ListTile(title: Text(s('settings.tags_${kind}_empty'), style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant))),
              ListTile(
                leading: const Icon(Symbols.add),
                title: Text(s(follow ? 'settings.tags_follow_label' : 'settings.tags_mute_label')),
                onTap: () async {
                  final typed = await askText(c, s(follow ? 'settings.tags_follow_label' : 'settings.tags_mute_label'),
                      hint: s('settings.tags_placeholder'), action: s(follow ? 'settings.tags_follow' : 'settings.tags_mute'));
                  if (typed == null || !c.mounted) return;
                  final tag = typed.replaceFirst('#', '').trim();
                  if (!_valid.hasMatch(tag)) return toast(c, s('settings.tags_invalid'));
                  await set(tag, true);
                },
              ),
            ]);
          }

          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              section('followed', v.followed, api.followTag),
              section('muted', v.muted, api.muteTag),
            ]),
          );
        },
      ),
    );
  }
}

/// The server in what someone typed: "https://host/…", "@user@host" or "host".
String? domainFrom(String typed) {
  var t = typed.trim().toLowerCase();
  if (t.contains('://')) t = Uri.tryParse(t)?.host ?? '';
  t = t.split('@').last.split('/').first.split(':').first;
  return RegExp(r'^[^\s.]+(\.[^\s.]+)+$').hasMatch(t) ? t : null;
}

/// Blocked and muted accounts, and blocked servers.
class BlocksPage extends StatelessWidget {
  const BlocksPage({super.key});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    Widget empty(BuildContext c, String text) => ListTile(title: Text(text, style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant)));
    return _page(
      context,
      s('settings.nav_blocks'),
      ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        FormSection(title: s('settings.blocks_title'), hint: s('settings.blocks_desc'), children: [
          Loaded(
            failed: s('settings.blocks_load_failed'),
            load: api.blockedAccounts,
            builder: (c, list, reload) => Column(children: [
              if (list.isEmpty) empty(c, s('settings.blocks_empty')),
              for (final a in list)
                AccountTile(
                  a,
                  trailing: TextButton(
                    onPressed: () async {
                      if (await attempt(c, () => api.blockAccount(a.id, false), done: s.f('settings.blocks_unblocked', {'handle': a.handle}))) reload();
                    },
                    child: Text(s('settings.blocks_unblock')),
                  ),
                ),
            ]),
          ),
        ]),
        FormSection(title: s('settings.mutes_title'), hint: s('settings.mutes_desc'), children: [
          Loaded(
            failed: s('settings.mutes_load_failed'),
            load: api.mutedAccounts,
            builder: (c, list, reload) => Column(children: [
              if (list.isEmpty) empty(c, s('settings.mutes_empty')),
              for (final (a, until) in list)
                AccountTile(
                  a,
                  note: until == null
                      ? s('settings.mutes_indefinite')
                      : until.isBefore(DateTime.now())
                          ? s('settings.mutes_expired')
                          : s.f('settings.mutes_until', {'date': formatWhen(c, until)}),
                  trailing: TextButton(
                    onPressed: () async {
                      if (await attempt(c, () => api.muteAccount(a.id, false), done: s.f('settings.mutes_unmuted', {'handle': a.handle}))) reload();
                    },
                    child: Text(s('settings.mutes_unmute')),
                  ),
                ),
            ]),
          ),
        ]),
        FormSection(title: s('settings.domains_title'), hint: s('settings.domains_desc'), children: [
          Loaded(
            failed: s('settings.domains_load_failed'),
            load: api.blockedDomains,
            builder: (c, list, reload) => Column(children: [
              if (list.isEmpty) empty(c, s('settings.domains_empty')),
              for (final d in list)
                ListTile(
                  title: Text(isolated(d)),
                  trailing: TextButton(
                    onPressed: () async {
                      if (await attempt(c, () => api.unblockDomain(d), done: s.f('settings.domains_unblocked', {'domain': d}))) reload();
                    },
                    child: Text(s('settings.domains_unblock')),
                  ),
                ),
              ListTile(
                leading: const Icon(Symbols.add),
                title: Text(s('settings.domains_add_label')),
                onTap: () async {
                  final typed = await askText(c, s('settings.domains_add_label'), hint: 'example.social', action: s('settings.domains_add'));
                  if (typed == null || !c.mounted) return;
                  final d = domainFrom(typed);
                  if (d == null) return toast(c, s('badDomain'));
                  if (await attempt(c, () => api.blockDomain(d), done: s.f('settings.domains_blocked', {'domain': d}))) reload();
                },
              ),
            ]),
          ),
        ]),
      ]),
    );
  }
}

/// People waiting to follow a locked account.
class FollowRequestsPage extends StatelessWidget {
  const FollowRequestsPage({super.key});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return _page(
      context,
      s('settings.nav_follow_requests'),
      Loaded(
        failed: s('settings.requests_load_failed'),
        load: api.followRequests,
        builder: (c, list, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 8), child: Text(s('settings.requests_desc'))),
            if (list.isEmpty) Notice(icon: Symbols.person_add, text: s('settings.requests_empty')),
            for (final r in list)
              AccountTile(
                r.account,
                key: ValueKey(r.id),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final yes in const [true, false])
                    IconButton(
                      tooltip: s(yes ? 'settings.requests_approve' : 'settings.requests_decline'),
                      icon: Icon(yes ? Symbols.check_circle : Symbols.cancel, color: yes ? Theme.of(c).colorScheme.primary : Theme.of(c).colorScheme.error),
                      onPressed: () async {
                        if (await attempt(c, () => api.answerFollowRequest(r.id, yes), done: s.f(yes ? 'settings.requests_approved' : 'settings.requests_declined', {'handle': r.account.handle}))) reload();
                      },
                    ),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Words that hide a post or cover it with a warning.
class FiltersPage extends StatelessWidget {
  const FiltersPage({super.key});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    return _page(
      context,
      s('settings.nav_filters'),
      Loaded(
        failed: s('settings.filters_load_failed'),
        load: app.api.filters,
        builder: (c, list, reload) {
          Future<void> open(ContentFilter? f) async {
            final ok = await Navigator.push<bool>(c, MaterialPageRoute(builder: (_) => FilterEditPage(filter: f)));
            if (ok != true) return;
            app.refreshFilters();
            await reload();
          }

          return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            FormSection(title: s('settings.filters_list_title'), hint: s('settings.filters_list_desc'), children: [
              if (list.isEmpty) ListTile(title: Text(s('settings.filters_empty'), style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant))),
              for (final f in list)
                ListTile(
                  title: Text(isolated(f.phrase)),
                  subtitle: Text([
                    s(f.hide ? 'settings.filters_action_hide' : 'settings.filters_action_warn'),
                    [for (final x in f.contexts) s('settings.filters_context_$x')].join('، '),
                    if (f.expired) s('settings.filters_expired') else if (f.expiresAt != null) s.f('settings.filters_expires_in', {'time': formatWhen(c, f.expiresAt!)}),
                  ].join(' · ')),
                  trailing: IconButton(
                    tooltip: s('settings.filters_delete'),
                    icon: const Icon(Symbols.delete),
                    onPressed: () async {
                      if (await attempt(c, () => app.api.deleteFilter(f.id), done: s('settings.filters_removed'))) {
                        app.refreshFilters();
                        reload();
                      }
                    },
                  ),
                  onTap: () => open(f),
                ),
              ListTile(leading: const Icon(Symbols.add), title: Text(s('settings.filters_new_title')), onTap: () => open(null)),
            ]),
          ]);
        },
      ),
    );
  }
}

class FilterEditPage extends StatefulWidget {
  final ContentFilter? filter;
  const FilterEditPage({super.key, this.filter});
  @override
  State<FilterEditPage> createState() => _FilterEditPageState();
}

class _FilterEditPageState extends State<FilterEditPage> {
  late final _phrase = TextEditingController(text: widget.filter?.phrase);
  late bool _hide = widget.filter?.hide ?? false;
  late bool _whole = widget.filter?.wholeWord ?? true;
  late final _where = {...widget.filter?.contexts ?? filterContexts};
  late String _expiry = widget.filter?.expiresAt == null ? 'never' : 'keep';
  bool _busy = false;

  static const _expiries = {
    '30m': Duration(minutes: 30),
    '1h': Duration(hours: 1),
    '6h': Duration(hours: 6),
    '1d': Duration(days: 1),
    '1w': Duration(days: 7),
    '1mo': Duration(days: 30),
  };

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = S.of(context);
    final phrase = _phrase.text.trim();
    if (phrase.isEmpty || phrase.length > 200) return toast(context, s('settings.filters_error_phrase'));
    if (_where.isEmpty) return toast(context, s('settings.filters_error_context'));
    setState(() => _busy = true);
    final ok = await attempt(
      context,
      () => context.read<AppState>().api.saveFilter(ContentFilter(
            id: widget.filter?.id ?? '',
            phrase: phrase,
            hide: _hide,
            wholeWord: _whole,
            contexts: [for (final c in filterContexts) if (_where.contains(c)) c],
            expiresAt: _expiry == 'keep' ? widget.filter?.expiresAt : _expiries[_expiry] == null ? null : DateTime.now().add(_expiries[_expiry]!),
          )),
      done: s(widget.filter == null ? 'settings.filters_added' : 'settings.filters_updated'),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final old = widget.filter;
    return _page(
      context,
      s(old == null ? 'settings.filters_new_title' : 'settings.filters_edit_title'),
      ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        FormSection(hint: s('settings.filters_form_desc'), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: AutoDirection(
              controller: _phrase,
              builder: (dir) => TextField(
                controller: _phrase,
                textDirection: dir,
                maxLength: 200,
                decoration: InputDecoration(labelText: s('settings.filters_phrase_label'), hintText: s('settings.filters_phrase_placeholder'), border: const OutlineInputBorder()),
              ),
            ),
          ),
          ChoiceTile<bool>(
            title: s('settings.filters_action_label'),
            help: s('settings.filters_action_help'),
            value: _hide,
            options: [(false, s('settings.filters_action_warn')), (true, s('settings.filters_action_hide'))],
            onChanged: (v) => setState(() => _hide = v),
          ),
          SwitchListTile(
            title: Text(s('settings.filters_whole_word_label')),
            subtitle: Text(s('settings.filters_whole_word_help')),
            value: _whole,
            onChanged: (v) => setState(() => _whole = v),
          ),
          ChoiceTile<String>(
            title: s('settings.filters_expiry_label'),
            value: _expiry,
            options: [
              if (old?.expiresAt != null) ('keep', s.f('settings.filters_expiry_keep', {'current': formatWhen(context, old!.expiresAt!)})),
              ('never', s('settings.filters_expiry_never')),
              for (final k in _expiries.keys) (k, s('settings.filters_expiry_$k')),
            ],
            onChanged: (v) => setState(() => _expiry = v),
          ),
        ]),
        FormSection(title: s('settings.filters_context_label'), hint: s('settings.filters_context_help'), children: [
          for (final c in filterContexts)
            CheckboxListTile(
              title: Text(s('settings.filters_context_$c')),
              value: _where.contains(c),
              onChanged: (v) => setState(() => v == true ? _where.add(c) : _where.remove(c)),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(onPressed: _busy ? null : _save, child: Text(s(_busy ? 'settings.filters_saving' : old == null ? 'settings.filters_add' : 'settings.filters_save'))),
        ),
      ]),
    );
  }
}
