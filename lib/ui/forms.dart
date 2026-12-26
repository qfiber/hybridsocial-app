import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/upload.dart';
import '../core/models.dart';
import '../core/outbox.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'guest.dart';
import 'profile_screen.dart';
import 'widgets.dart';

/// [text] keeps its own direction inside a line of the other one: #linux in
/// Arabic stays #linux, not linux#.
String isolated(String text) => '\u{2068}$text\u{2069}';

/// An error in words: the app's own for those it knows by the server's name
/// for them, else what the server said.
String errorText(S s, Object e) {
  // Uploads go around the API's own request, so the network's errors arrive raw.
  if (e is TimeoutException || e is SocketException || e is http.ClientException) return s('checkConnection');
  if (e is! ApiException) return '$e';
  if (e.status == 0) return s('checkConnection');
  final key = 'e.${e.code}';
  if (s.t(key) == key) return e.message;
  var details = e.body['details'];
  if (details is Map) details = [for (final x in details.entries) '${x.key}: ${x.value is List ? (x.value as List).join(', ') : x.value}'].join(' · ');
  return s.f(key, {'details': details ?? '', 'max': e.body['max_mb'] ?? '', 'size': e.body['size_mb'] ?? ''});
}

/// "Uploading 45% (12.3 of 27.4 MB)", and what comes before and after it.
String uploadText(S s, UploadStep? step) {
  if (step == null) return s('dm.uploading');
  if (step.preparing) return s.f('uploadPreparing', {'percent': step.percent});
  if (step.done >= step.total) return s('uploadProcessing');
  String mb(int bytes) => (bytes / (1 << 20)).toStringAsFixed(1);
  return s.f('uploadProgress', {'percent': step.percent, 'done': mb(step.done), 'total': mb(step.total)});
}

Future<bool> confirm(BuildContext context, String text, String action, {bool danger = true}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) {
        final cs = Theme.of(c).colorScheme;
        return AlertDialog(
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(S.of(c)('cancel'))),
            FilledButton(
              style: danger ? FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError) : null,
              onPressed: () => Navigator.pop(c, true),
              child: Text(action),
            ),
          ],
        );
      },
    ) ==
    true;

/// Asks for one line of text; null when cancelled or left empty. With
/// [mustBe], only that exact text enables the button.
Future<String?> askText(BuildContext context, String title, {String initial = '', String? hint, String? action, int? max, String? mustBe}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _AskText(title: title, initial: initial, hint: hint, action: action, max: max, mustBe: mustBe),
    );

class _AskText extends StatefulWidget {
  final String title, initial;
  final String? hint, action, mustBe;
  final int? max;
  const _AskText({required this.title, required this.initial, this.hint, this.action, this.max, this.mustBe});
  @override
  State<_AskText> createState() => _AskTextState();
}

class _AskTextState extends State<_AskText> {
  late final _c = TextEditingController(text: widget.initial)..addListener(() => setState(() {}));
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final v = _c.text.trim();
    final ok = v.isNotEmpty && (widget.mustBe == null || v == widget.mustBe);
    return AlertDialog(
      title: Text(widget.title, style: const TextStyle(fontSize: 17)),
      content: TextField(
        controller: _c,
        textDirection: textDirectionOf(_c.text),
        autofocus: true,
        maxLength: widget.max,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (_) => ok ? Navigator.pop(context, v) : null,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s('cancel'))),
        FilledButton(
          style: widget.mustBe != null ? FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError) : null,
          onPressed: ok ? () => Navigator.pop(context, v) : null,
          child: Text(widget.action ?? s('save')),
        ),
      ],
    );
  }
}

/// Runs a call, showing its error; true when it went through.
Future<bool> attempt(BuildContext context, Future<void> Function() call, {String? done}) async {
  final s = S.of(context);
  try {
    await call();
    if (done != null && context.mounted) toast(context, done);
    return true;
  } catch (e) {
    if (context.mounted) toast(context, errorText(s, e));
    return false;
  }
}

/// A titled card of settings, as the website's SettingsSection.
class FormSection extends StatelessWidget {
  final String? title, hint;
  final List<Widget> children;
  const FormSection({super.key, this.title, this.hint, required this.children});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(color: cs.surfaceContainerLowest, borderRadius: BorderRadius.circular(14), border: Border.all(color: cs.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(title!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(hint!, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant, height: 1.5)),
              ),
            ...children,
          ]),
        ),
      ),
    );
  }
}

/// A setting with a few choices, shown as a row that opens them.
class ChoiceTile<T> extends StatelessWidget {
  final String title;
  final String? help;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T>? onChanged;
  const ChoiceTile({super.key, required this.title, this.help, required this.value, required this.options, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = options.where((o) => o.$1 == value).firstOrNull?.$2 ?? '—';
    return ListTile(
      title: Text(title),
      subtitle: Text.rich(TextSpan(children: [
        TextSpan(text: label, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
        if (help != null) TextSpan(text: '\n$help'),
      ])),
      trailing: const Icon(Symbols.unfold_more),
      enabled: onChanged != null,
      onTap: () async {
        final picked = await showModalBottomSheet<(T,)>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          showDragHandle: true,
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
          builder: (c) => SafeArea(
            child: ListView(shrinkWrap: true, children: [
              Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(title, style: Theme.of(c).textTheme.titleMedium)),
              for (final (v, text) in options)
                ListTile(
                  title: Text(text),
                  selected: v == value,
                  trailing: v == value ? const Icon(Symbols.check) : null,
                  onTap: () => Navigator.pop(c, (v,)),
                ),
            ]),
          ),
        );
        if (picked != null && picked.$1 != value) onChanged?.call(picked.$1);
      },
    );
  }
}

/// Loads [load], then builds with the value; pull to load it again.
class Loaded<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T value, Future<void> Function() reload) builder;
  final String? failed;
  const Loaded({super.key, required this.load, required this.builder, this.failed});
  @override
  State<Loaded<T>> createState() => LoadedState<T>();
}

class LoadedState<T> extends State<Loaded<T>> {
  T? _value;
  bool _has = false;
  Object? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    final seq = ++_seq;
    if (!_has && _error != null) setState(() => _error = null);
    try {
      final v = await widget.load();
      if (mounted && seq == _seq) {
        setState(() {
          _value = v;
          _has = true;
          _error = null;
        });
      }
    } catch (e) {
      if (e is ApiException && e.unauthorized && mounted) await context.read<AppState>().handleUnauthorized();
      if (!mounted || seq != _seq) return;
      if (_has) {
        toast(context, errorText(S.of(context), e));
      } else {
        setState(() => _error = e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    if (_has) return widget.builder(context, _value as T, reload);
    if (_error != null) return Notice(icon: Symbols.cloud_off, text: '${widget.failed ?? s('error')}\n${errorText(s, _error!)}', onRetry: reload);
    return const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()));
  }
}

/// A person, opening their profile unless [onTap] says otherwise.
class AccountTile extends StatelessWidget {
  final Account account;
  final Widget? trailing;
  final String? note;
  final VoidCallback? onTap;
  const AccountTile(this.account, {super.key, this.trailing, this.note, this.onTap});
  @override
  Widget build(BuildContext context) => ListTile(
        leading: Avatar(account.avatarUrl, size: 40, fallback: account.name),
        title: Text(account.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(account.acct, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (note != null) Text(note!),
        ]),
        trailing: trailing,
        onTap: onTap ?? () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: account.id, initial: account))),
      );
}

/// Follows [account], or stops; [initial] is how things stand.
class FollowButton extends StatefulWidget {
  final Account account;
  final Relationship? initial;
  const FollowButton(this.account, {super.key, this.initial});
  @override
  State<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<FollowButton> {
  late Relationship _rel = widget.initial ?? Relationship();
  bool _busy = false;

  Future<void> _toggle() async {
    if (needsAccount(context)) return;
    final app = context.read<AppState>(), id = widget.account.id;
    final on = !_rel.following && !_rel.requested;
    setState(() => _busy = true);
    await attempt(context, () async {
      final r = await Outbox.toggle(app.active!, 'follow', id, value: on, was: !on, call: () => app.api.follow(id, on));
      _rel = r ?? Relationship(following: on);
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final tap = _busy ? null : _toggle;
    return _rel.following || _rel.requested
        ? OutlinedButton(onPressed: tap, child: Text(s(_rel.requested ? 'requested' : 'followingBtn')))
        : FilledButton(onPressed: tap, child: Text(s('follow')));
  }
}

/// Finds a person: search, with [suggest] shown before anything is typed.
/// Returns the one tapped.
Future<Account?> pickAccount(BuildContext context, {required String title, Future<List<Account>> Function()? suggest, Set<String> except = const {}}) =>
    Navigator.of(context, rootNavigator: true).push<Account>(MaterialPageRoute(
      builder: (c) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ContentWidth(child: AccountSearch(suggest: suggest, except: except, onPick: (a) => Navigator.pop(c, a))),
      ),
    ));

class AccountSearch extends StatefulWidget {
  final Future<List<Account>> Function()? suggest;
  final Set<String> except;
  final ValueChanged<Account> onPick;
  final Widget? Function(Account a)? trailing;
  const AccountSearch({super.key, this.suggest, this.except = const {}, required this.onPick, this.trailing});
  @override
  State<AccountSearch> createState() => _AccountSearchState();
}

class _AccountSearchState extends State<AccountSearch> {
  final _q = TextEditingController();
  Timer? _timer;
  List<Account> _suggested = const [];
  List<Account>? _found;
  bool _busy = false;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    widget.suggest?.call().then((l) {
      if (mounted) setState(() => _suggested = l);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _changed(String v) {
    _timer?.cancel();
    final q = v.trim().replaceFirst(RegExp('^@'), '');
    final seq = ++_seq;
    if (q.isEmpty) {
      return setState(() {
        _found = null;
        _busy = false;
      });
    }
    setState(() => _busy = true);
    _timer = Timer(const Duration(milliseconds: 300), () async {
      final s = S.of(context);
      List<Account> l = const [];
      try {
        l = await context.read<AppState>().api.findAccounts(q);
      } catch (e) {
        if (mounted && seq == _seq) toast(context, errorText(s, e));
      }
      if (mounted && seq == _seq) {
        setState(() {
          _found = l;
          _busy = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final rows = [for (final a in _found ?? _suggested) if (!widget.except.contains(a.id)) a];
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: AutoDirection(
          controller: _q,
          builder: (dir) => TextField(
            controller: _q,
            textDirection: dir,
            autofocus: true,
            decoration: InputDecoration(hintText: s('searchPeople'), prefixIcon: const Icon(Symbols.search), isDense: true),
            onChanged: _changed,
          ),
        ),
      ),
      if (_busy) const LinearProgressIndicator(minHeight: 2),
      Expanded(
        child: ListView(children: [
          if (_found == null && rows.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(s('suggested'), style: TextStyle(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
          for (final a in rows) AccountTile(a, key: ValueKey(a.id), trailing: widget.trailing?.call(a), onTap: () => widget.onPick(a)),
          if (_found != null && rows.isEmpty && !_busy) Padding(padding: const EdgeInsets.all(32), child: Center(child: Text(s('empty')))),
        ]),
      ),
    ]);
  }
}

/// The people to offer first: whom the account follows or is followed by,
/// those who are both at the top.
Future<List<Account>> peopleNear(Api api, String me) async {
  final (following, followers) = await (api.connections(me, followers: false), api.connections(me, followers: true)).wait;
  final back = {for (final a in followers) a.id}, seen = <String>{me};
  return [
    for (final a in [...following.where((a) => back.contains(a.id)), ...following, ...followers])
      if (a.type != 'group' && seen.add(a.id)) a,
  ].take(30).toList();
}

/// The banner and picture of a profile, group or page, each with a button
/// that uploads a new one and hands its address to [onPicked].
class PictureEditor extends StatefulWidget {
  final String? avatarUrl, headerUrl;
  final String name;
  final Future<void> Function(String url, {required bool header}) onPicked;
  const PictureEditor({super.key, this.avatarUrl, this.headerUrl, required this.name, required this.onPicked});
  @override
  State<PictureEditor> createState() => _PictureEditorState();
}

class _PictureEditorState extends State<PictureEditor> {
  bool? _busy; // true while the header uploads, false for the avatar

  Future<void> _pick(bool header) async {
    final api = context.read<AppState>().api;
    final files = await FilePicker.pickFiles(type: FileType.image);
    final path = files.firstOrNull?.path;
    if (path == null || !mounted) return;
    setState(() => _busy = header);
    await attempt(context, () async {
      final m = await api.uploadMedia(path);
      await widget.onPicked(m.url, header: header);
    });
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    Widget button(bool header) => IconButton.filledTonal(
          tooltip: s(header ? 'changeHeader' : 'changePicture'),
          onPressed: _busy != null ? null : () => _pick(header),
          icon: _busy == header ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Symbols.photo_camera, size: 20),
        );
    return SizedBox(
      height: 190,
      child: Stack(children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 140,
          child: widget.headerUrl == null ? ColoredBox(color: cs.primaryContainer) : NetImage(widget.headerUrl!, fit: BoxFit.cover, fallback: ColoredBox(color: cs.primaryContainer)),
        ),
        PositionedDirectional(end: 8, top: 88, child: button(true)),
        PositionedDirectional(
          start: 16,
          top: 92,
          child: Stack(children: [
            Container(
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.surfaceContainerLowest, width: 4)),
              child: Avatar(widget.avatarUrl, size: 88, fallback: widget.name),
            ),
            PositionedDirectional(end: 0, bottom: 0, child: button(false)),
          ]),
        ),
      ]),
    );
  }
}

/// A labelled text box inside a [FormSection].
class FormInput extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? hint, help;
  final int? max;
  final int lines;
  final TextInputType? type;
  final ValueChanged<String>? onChanged;
  const FormInput(this.controller, this.label, {super.key, this.hint, this.help, this.max, this.lines = 1, this.type, this.onChanged});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: AutoDirection(
          controller: controller,
          builder: (dir) => TextField(
            controller: controller,
            textDirection: dir,
            maxLength: max,
            minLines: lines,
            maxLines: lines == 1 ? 1 : 8,
            keyboardType: type,
            decoration: InputDecoration(labelText: label, hintText: hint, helperText: help, helperMaxLines: 3, border: const OutlineInputBorder()),
            onChanged: onChanged,
          ),
        ),
      );
}

/// The underlined tabs of a profile, group or page.
class ChipTabs extends StatelessWidget {
  final List<(String, String)> tabs;
  final String selected;
  final ValueChanged<String> onSelect;
  const ChipTabs({super.key, required this.tabs, required this.selected, required this.onSelect});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          for (final (k, label) in tabs)
            Semantics(
              button: true,
              selected: selected == k,
              child: InkWell(
                onTap: () => onSelect(k),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: selected == k ? cs.primary : Colors.transparent, width: 2.5))),
                  child: Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: selected == k ? cs.primary : cs.onSurfaceVariant)),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// [ContentWidth] for something that isn't the whole page's height.
class ContentWidthBox extends StatelessWidget {
  final Widget child;
  const ContentWidthBox({super.key, required this.child});
  @override
  Widget build(BuildContext context) =>
      Align(alignment: Alignment.topCenter, heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680), child: child));
}

/// A text button at the end of a [ListTile]. With large text it takes at most
/// half the row and its name wraps, rather than push the title out.
class TileButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const TileButton({super.key, required this.label, this.onPressed});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width / 2.5),
        child: TextButton(onPressed: onPressed, child: Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis)),
      );
}
