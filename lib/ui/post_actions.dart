import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/branding.dart';
import '../core/device_notes.dart';
import '../core/models.dart';
import '../core/outbox.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'forms.dart';
import 'guest.dart';
import 'post_card.dart';
import 'profile_screen.dart';
import 'suggest.dart';
import 'thread_view.dart';
import 'timeline.dart' show FilterScope;
import 'waiting_screen.dart';
import 'widgets.dart';

// The post card's deeper interactions, after the web's PostActions.svelte,
// RadialReactionPicker.svelte, CommentsSheet.svelte and the poll block of
// PostCard.svelte.

// ---------------------------------------------------------------------------
// Radial reaction dial: long-press the like button, slide to an emoji,
// lift to react. Lifting elsewhere leaves the dial open for a tap.

class ReactionDial {
  OverlayEntry? _entry;
  final _hover = ValueNotifier<int?>(null);
  final _sticky = ValueNotifier<bool>(false);
  late Offset _center;
  late bool _below;
  late List<Offset> _spots;
  late List<PremiumReaction> _premium;
  void Function(String type)? _onPick;

  List<String> get _types => [...reactions.keys, for (final p in _premium) p.shortcode];
  double get _reach => _premium.isEmpty ? _radius : _outer;

  /// Premium reactions sit on a second, wider arc; the web stops at 12 too.
  static const _outer = 162.0, _maxPremium = 7;
  static const _radius = 96.0;
  static const _hit = 34.0;

  bool get isOpen => _entry != null;

  void open(BuildContext context, Offset global, String? current, void Function(String type) onPick) {
    close();
    final size = MediaQuery.sizeOf(context);
    _onPick = onPick;
    final caps = context.read<AppState>().caps;
    _premium = caps.premiumAllowed ? caps.premium.take(_maxPremium).toList() : const [];
    _below = global.dy < _reach + 66;
    // Two arcs need a phone's whole width: there the dial sits in the middle.
    final side = math.min(_reach + 30, size.width / 2);
    _center = Offset(global.dx.clamp(side, size.width - side), global.dy);
    final types = _types;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    _spots = [
      for (var i = 0; i < reactions.length; i++)
        () {
          // From the start side across to the end side, over (or under) the finger.
          final t = i / (reactions.length - 1);
          final a = math.pi * (rtl ? t : 1 - t);
          return _center + Offset(math.cos(a) * _radius, (_below ? 1 : -1) * math.sin(a) * _radius);
        }(),
      for (var i = 0; i < _premium.length; i++)
        () {
          // Centred over the first arc, 25° apart, inside the screen's sides.
          final off = (i - (_premium.length - 1) / 2) * 25 * math.pi / 180;
          final a = math.pi / 2 + (rtl ? off : -off);
          final wide = math.min(_outer, math.min(_center.dx, size.width - _center.dx) - 30);
          return _center + Offset(math.cos(a) * wide, (_below ? 1 : -1) * math.sin(a) * _outer);
        }(),
    ];
    _hover.value = null;
    _sticky.value = false;
    HapticFeedback.mediumImpact();
    _entry = OverlayEntry(
      builder: (c) => Material(type: MaterialType.transparency, child: _DialView(dial: this, types: types, current: current)),
    );
    Overlay.of(context, rootOverlay: true).insert(_entry!);
  }

  void move(Offset global) {
    if (_entry == null) return;
    int? best;
    var bestD = _hit;
    for (var i = 0; i < _spots.length; i++) {
      final d = (_spots[i] - global).distance;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    if (best != _hover.value) {
      if (best != null) HapticFeedback.selectionClick();
      _hover.value = best;
    }
  }

  void release() {
    if (_entry == null) return;
    final h = _hover.value;
    if (h != null) {
      _pick(h);
    } else {
      _sticky.value = true; // stays open for a tap
    }
  }

  void _pick(int i) {
    final f = _onPick;
    final type = _types[i];
    close();
    f?.call(type);
  }

  void close() {
    _entry?.remove();
    _entry = null;
  }
}

/// With a mouse, resting on the like button opens a row of the reactions
/// above it, as on the website (PostActions.svelte, 200 ms); leaving both
/// closes it. Touch keeps the dial. [hoverIn] takes the button's own context:
/// the row is placed over it.
class ReactionTray {
  static const _perRow = 5;
  OverlayEntry? _entry;
  Timer? _opening, _closing;

  bool get isOpen => _entry != null;

  void hoverIn(BuildContext context, PointerEnterEvent e, String? current, void Function(String type) onPick) {
    if (e.kind != PointerDeviceKind.mouse) return;
    _closing?.cancel();
    if (_entry != null) return;
    _opening?.cancel();
    _opening = Timer(const Duration(milliseconds: 200), () {
      if (context.mounted) _show(context, current, onPick);
    });
  }

  void hoverOut() {
    _opening?.cancel();
    _closing?.cancel();
    _closing = Timer(const Duration(milliseconds: 250), close);
  }

  void close() {
    _opening?.cancel();
    _closing?.cancel();
    _entry?.remove();
    _entry = null;
  }

  void _show(BuildContext context, String? current, void Function(String type) onPick) {
    close();
    final caps = context.read<AppState>().caps;
    final types = [...reactions.keys, if (caps.premiumAllowed) for (final p in caps.premium.take(ReactionDial._maxPremium)) p.shortcode];
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final overlay = Overlay.of(context, rootOverlay: true);
    final box = context.findRenderObject(), space = overlay.context.findRenderObject();
    if (box is! RenderBox || space is! RenderBox || !box.attached) return;
    // Over the button, from its start side; under it when there is no room above.
    final at = box.localToGlobal(Offset.zero, ancestor: space);
    final above = at.dy > 60;
    _entry = OverlayEntry(
      builder: (c) => Positioned(
        left: rtl ? null : at.dx,
        right: rtl ? space.size.width - at.dx - box.size.width : null,
        bottom: above ? space.size.height - at.dy + 4 : null,
        top: above ? null : at.dy + box.size.height + 4,
        child: MouseRegion(
            onEnter: (_) => _closing?.cancel(),
            onExit: (_) => hoverOut(),
            child: Directionality(
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              child: Material(
                color: cs.surfaceContainerLowest,
                elevation: 6,
                shadowColor: const Color(0x55000000),
                shape: types.length > _perRow
                    ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: BorderSide(color: cs.outlineVariant))
                    : StadiumBorder(side: BorderSide(color: cs.outlineVariant)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  // Five a row: the five reactions alone on the first, premium ones under them.
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: _perRow * 44.0),
                    child: Wrap(children: [
                      for (final t in types)
                        Tooltip(
                          message: reactions.containsKey(t) ? s('react_$t') : t,
                          child: InkResponse(
                            radius: 24,
                            onTap: () {
                              close();
                              onPick(t);
                            },
                            child: Container(
                              width: 44,
                              height: 44,
                              alignment: Alignment.center,
                              decoration: t == current ? BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.primary, width: 2)) : null,
                              child: ReactionGlyph(t, size: 26),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ),
    );
    overlay.insert(_entry!);
  }
}

class _DialView extends StatelessWidget {
  final ReactionDial dial;
  final List<String> types;
  final String? current;
  const _DialView({required this.dial, required this.types, required this.current});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = S.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: dial._sticky,
      builder: (context, sticky, _) => Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: sticky ? dial.close : null,
            child: ColoredBox(color: Colors.black.withValues(alpha: .18)),
          ),
        ),
        ValueListenableBuilder<int?>(
          valueListenable: dial._hover,
          builder: (context, hover, _) => Stack(children: [
            if (hover != null)
              Positioned(
                left: dial._center.dx - 70,
                width: 140,
                top: dial._below ? dial._center.dy + dial._reach + 34 : dial._center.dy - dial._reach - 62,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: cs.inverseSurface, borderRadius: BorderRadius.circular(99)),
                    child: Text(reactions.containsKey(types[hover]) ? s('react_${types[hover]}') : types[hover], style: TextStyle(color: cs.onInverseSurface, fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            for (var i = 0; i < types.length; i++)
              Positioned(
                left: dial._spots[i].dx - 26,
                top: dial._spots[i].dy - 26,
                child: GestureDetector(
                  onTap: () => dial._pick(i),
                  child: AnimatedScale(
                    scale: hover == i ? 1.35 : 1,
                    duration: const Duration(milliseconds: 120),
                    child: Container(
                      width: 52,
                      height: 52,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: cs.surfaceContainerLowest,
                        border: Border.all(color: types[i] == current ? cs.primary : cs.outlineVariant, width: types[i] == current ? 2 : 1),
                        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 3))],
                      ),
                      child: ReactionGlyph(types[i], size: 26),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// A reaction as drawn everywhere: one of the five, or a premium one by its
/// emoji or image. One that isn't in the catalog shows its name.
class ReactionGlyph extends StatelessWidget {
  final String type;
  final double size;
  const ReactionGlyph(this.type, {super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    final known = reactions[type];
    final p = known != null ? null : context.select<AppState, PremiumReaction?>((a) => a.caps.premium.where((r) => r.shortcode == type).firstOrNull);
    final text = known ?? p?.character;
    // The colour emoji font by name: a plain system font with some of them
    // (DejaVu Sans has ❤ 😡 😢 😂) would otherwise draw those in black and white.
    if (text != null) return Text(text, style: TextStyle(fontSize: size, fontFamily: emojiFonts.first, fontFamilyFallback: emojiFonts));
    final name = SizedBox(width: size * 1.2, height: size * 1.2, child: FittedBox(child: Text(type)));
    return p?.imageUrl == null ? name : NetImage(p!.imageUrl!, width: size * 1.2, height: size * 1.2, fallback: name);
  }
}

// ---------------------------------------------------------------------------
// Share to a group: pick one of yours, then quote the post there.

Future<void> showShareToGroupSheet(BuildContext context, Post p) async {
  final root = Navigator.of(context, rootNavigator: true);
  final load = context.read<AppState>().api.myGroups();
  final g = await showModalBottomSheet<GroupSummary>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
    builder: (_) => _GroupPicker(load: load),
  );
  if (g == null) return;
  root.push(MaterialPageRoute(builder: (_) => ComposeScreen(quote: p, target: PostTarget.group(g.id, g.name)), fullscreenDialog: true));
}

class _GroupPicker extends StatefulWidget {
  final Future<ResultPage<GroupSummary>> load;
  const _GroupPicker({required this.load});
  @override
  State<_GroupPicker> createState() => _GroupPickerState();
}

class _GroupPickerState extends State<_GroupPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(s('shareToGroup'), style: Theme.of(context).textTheme.titleMedium),
        Flexible(
          child: FutureBuilder(
            future: widget.load,
            builder: (c, snap) {
              if (snap.hasError) return Notice(icon: Symbols.cloud_off, text: '${s('error')}\n${errorText(s, snap.error!)}');
              if (!snap.hasData) return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
              final all = snap.data!.items;
              if (all.isEmpty) return Notice(icon: Symbols.groups, text: '${s('noGroups')}\n${s('noGroupsHint')}');
              final shown = [for (final g in all) if (g.name.toLowerCase().contains(_query)) g];
              return ListView(shrinkWrap: true, children: [
                if (all.length > 6)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: TextField(
                      textDirection: textDirectionOf(_query),
                      decoration: InputDecoration(hintText: s('searchGroups'), prefixIcon: const Icon(Symbols.search), isDense: true),
                      onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                    ),
                  ),
                if (shown.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(s('empty')))),
                for (final g in shown)
                  ListTile(
                    leading: Avatar(g.avatarUrl, size: 40, fallback: g.name),
                    title: Text(g.name, overflow: TextOverflow.ellipsis),
                    subtitle: Text(s.f('members', {'n': g.members})),
                    onTap: () => Navigator.pop(context, g),
                  ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Who reacted: tabs All and one per type.

Future<void> showReactionsSheet(BuildContext context, Post p) {
  final api = context.read<AppState>().api;
  return showModalBottomSheet(
    context: context,
    // Inside the tab: pages opened from here keep the bottom bar.
    useRootNavigator: false,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
    builder: (c) => _ReactionsSheet(load: api.reactionsOf(p.id)),
  );
}

class _ReactionsSheet extends StatelessWidget {
  final Future<List<({String type, int count, List<Account> accounts})>> load;
  const _ReactionsSheet({required this.load});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return FutureBuilder(
      future: load,
      builder: (c, snap) {
        if (snap.hasError) return SizedBox(height: 200, child: Notice(icon: Symbols.cloud_off, text: s('error')));
        if (!snap.hasData) return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
        final groups = snap.data!;
        final all = [for (final g in groups) for (final a in g.accounts) (a, g.type)];
        final tabs = [(null, all.length, all), for (final g in groups) (g.type, g.count, [for (final a in g.accounts) (a, g.type)])];
        return DefaultTabController(
          length: tabs.length,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(s('reactionsTitle'), style: Theme.of(context).textTheme.titleMedium),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                for (final t in tabs)
                  Tab(
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      t.$1 == null ? Text(s('all')) : ReactionGlyph(t.$1!, size: 16),
                      Text('  ${t.$2}'),
                    ]),
                  ),
              ],
            ),
            Flexible(
              child: TabBarView(children: [
                for (final t in tabs)
                  ListView(shrinkWrap: true, children: [
                    for (final (a, type) in t.$3) _AccountRow(account: a, trailing: ReactionGlyph(type, size: 20)),
                  ]),
              ]),
            ),
          ]),
        );
      },
    );
  }
}

class _AccountRow extends StatelessWidget {
  final Account account;
  final Widget? trailing;
  const _AccountRow({required this.account, this.trailing});
  @override
  Widget build(BuildContext context) => ListTile(
        leading: Avatar(account.avatarUrl, size: 40, fallback: account.name),
        title: Text(account.name, overflow: TextOverflow.ellipsis),
        subtitle: Text(account.acct, textDirection: TextDirection.ltr, overflow: TextOverflow.ellipsis),
        trailing: trailing,
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: account.id, initial: account))),
      );
}

Future<void> showAccountsSheet(BuildContext context, String title, Future<List<Account>> load) => showModalBottomSheet(
      context: context,
      // Inside the tab: pages opened from here keep the bottom bar.
      useRootNavigator: false,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
      builder: (c) => Column(mainAxisSize: MainAxisSize.min, children: [
        Text(title, style: Theme.of(c).textTheme.titleMedium),
        const SizedBox(height: 8),
        Flexible(
          child: FutureBuilder<List<Account>>(
            future: load,
            builder: (c, snap) {
              if (snap.hasError) return Notice(icon: Symbols.cloud_off, text: S.of(c)('error'));
              if (!snap.hasData) return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
              if (snap.data!.isEmpty) return SizedBox(height: 120, child: Center(child: Text(S.of(c)('empty'))));
              return ListView(shrinkWrap: true, children: [for (final a in snap.data!) _AccountRow(account: a)]);
            },
          ),
        ),
      ]),
    );

// ---------------------------------------------------------------------------
// Poll: vote with a 5-second undo, then results with bars.

class PollView extends StatefulWidget {
  final Post post;
  const PollView({super.key, required this.post});
  @override
  State<PollView> createState() => _PollViewState();
}

class _PollViewState extends State<PollView> {
  final _chosen = <int>{};
  Timer? _timer;
  int _countdown = 0;
  bool _sending = false;

  Poll get poll => widget.post.poll!;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startCountdown() {
    if (_chosen.isEmpty || needsAccount(context)) return;
    setState(() => _countdown = 5);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      if (_countdown <= 1) {
        t.cancel();
        setState(() => _countdown = 0);
        _send();
      } else {
        setState(() => _countdown--);
      }
    });
  }

  void _cancel() {
    _timer?.cancel();
    setState(() {
      _countdown = 0;
      if (!poll.multiple) _chosen.clear();
    });
  }

  Future<void> _send() async {
    final api = context.read<AppState>().api;
    setState(() => _sending = true);
    try {
      final updated = await api.vote(poll.id, _chosen.toList()..sort());
      if (!mounted) return;
      setState(() => widget.post.poll = updated ??
          Poll(
            id: poll.id,
            expiresAt: poll.expiresAt,
            multiple: poll.multiple,
            voted: true,
            votesCount: poll.votesCount + _chosen.length,
            votersCount: (poll.votersCount ?? 0) + 1,
            ownVotes: _chosen.toList(),
            options: [for (var i = 0; i < poll.options.length; i++) (poll.options[i].$1, poll.options[i].$2 + (_chosen.contains(i) ? 1 : 0))],
          ));
    } catch (e) {
      if (mounted) toast(context, errorText(S.of(context), e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final showResults = poll.voted || poll.closed;
    final total = poll.votesCount;
    final info = <String>[
      if (poll.votersCount != null) s.f('pollVoters', {'n': poll.votersCount!}),
      if (poll.closed) s('pollClosed') else if (poll.expiresAt != null) s.f('pollEnds', {'time': _until(s, poll.expiresAt!)}),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < poll.options.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: showResults ? _result(i, total, cs) : _choice(i, cs),
          ),
        if (!showResults && _countdown > 0)
          OutlinedButton(onPressed: _cancel, child: Text(s.f('cancelVote', {'n': _countdown})))
        else if (!showResults && poll.multiple)
          FilledButton(onPressed: _chosen.isEmpty || _sending ? null : _startCountdown, child: Text(s('pollVote'))),
        if (info.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), visualDensity: VisualDensity.compact),
              onPressed: () => showAccountsSheet(context, s('pollVotersTitle'), context.read<AppState>().api.pollVoters(poll.id)),
              child: Text(info.join(' · '), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ),
          ),
      ]),
    );
  }

  Widget _choice(int i, ColorScheme cs) {
    final on = _chosen.contains(i);
    final locked = _countdown > 0 || _sending;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: locked
          ? null
          : () {
              setState(() {
                if (poll.multiple) {
                  on ? _chosen.remove(i) : _chosen.add(i);
                } else {
                  _chosen
                    ..clear()
                    ..add(i);
                }
              });
              if (!poll.multiple) _startCountdown();
            },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: on ? cs.primary : cs.outlineVariant, width: on ? 1.5 : 1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(
            poll.multiple ? (on ? Symbols.check_box : Symbols.check_box_outline_blank) : (on ? Symbols.radio_button_checked : Symbols.radio_button_unchecked),
            size: 20,
            color: on ? cs.primary : cs.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(poll.options[i].$1)),
        ]),
      ),
    );
  }

  Widget _result(int i, int total, ColorScheme cs) {
    final (title, votes) = poll.options[i];
    final frac = total == 0 ? 0.0 : votes / total;
    final mine = poll.ownVotes.contains(i);
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(children: [
        Positioned.fill(
          child: FractionallySizedBox(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: frac.clamp(0.0, 1.0),
            child: ColoredBox(color: mine ? cs.primary.withValues(alpha: .28) : cs.onSurface.withValues(alpha: .08)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(children: [
            Expanded(
              child: Text.rich(TextSpan(children: [
                TextSpan(text: title, style: TextStyle(fontWeight: mine ? FontWeight.w700 : FontWeight.w500)),
                if (mine) WidgetSpan(child: Padding(padding: const EdgeInsetsDirectional.only(start: 6), child: Icon(Symbols.check_circle, size: 16, fill: 1, color: cs.primary))),
              ])),
            ),
            Text('${(frac * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
      ]),
    );
  }

  static String _until(S s, DateTime t) {
    final d = t.difference(DateTime.now());
    if (d.inMinutes < 60) return '${math.max(1, d.inMinutes)}${s('min')}';
    if (d.inHours < 24) return '${d.inHours}${s('hour')}';
    return '${d.inDays}${s('day')}';
  }
}

// ---------------------------------------------------------------------------
// Report: category, then details and options.

/// Reports [account], about [post] if given.
Future<void> showReportSheet(BuildContext context, Account account, {Post? post}) async {
  final s = S.of(context);
  final api = context.read<AppState>().api;
  final remote = account.domain != null && account.domain != context.read<AppState>().active?.domain;
  String? category;
  final details = TextEditingController();
  var forward = false, block = false, sending = false;
  final sent = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text(post != null ? s('reportTitle') : s.f('reportAccount', {'acct': account.acct}), style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(s('reportWhat'), style: Theme.of(c).textTheme.bodyMedium),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: category,
                onChanged: (v) => set(() => category = v),
                child: Column(children: [
                  for (final k in Api.reportCategories) RadioListTile<String>(value: k, title: Text(s('cat_$k')), contentPadding: EdgeInsets.zero),
                ]),
              ),
              if (category != null) ...[
                AutoDirection(
                  controller: details,
                  builder: (dir) => TextField(controller: details, textDirection: dir, maxLines: 3, maxLength: 2000, decoration: InputDecoration(hintText: s('reportDetails'))),
                ),
                if (remote)
                  CheckboxListTile(
                    value: forward,
                    onChanged: (v) => set(() => forward = v ?? false),
                    title: Text(s.f('reportForward', {'domain': account.domain!})),
                    contentPadding: EdgeInsets.zero,
                  ),
                CheckboxListTile(
                  value: block,
                  onChanged: (v) => set(() => block = v ?? false),
                  title: Text(s('reportBlock')),
                  contentPadding: EdgeInsets.zero,
                ),
              ],
              const SizedBox(height: 8),
              FilledButton(
                onPressed: category == null || sending
                    ? null
                    : () async {
                        set(() => sending = true);
                        try {
                          await api.report(
                            accountId: account.id,
                            postId: post?.id,
                            category: category!,
                            description: details.text.trim(),
                            forward: forward,
                            blockToo: block,
                          );
                          if (c.mounted) Navigator.pop(c, true);
                        } catch (e) {
                          set(() => sending = false);
                          if (c.mounted) toast(c, errorText(S.of(c), e));
                        }
                      },
                child: Text(s('send')),
              ),
            ]),
          ),
        ),
      ),
    ),
  );
  if (sent == true && context.mounted) toast(context, s('reportSent'));
}

// ---------------------------------------------------------------------------
// Edit history.

Future<void> showHistorySheet(BuildContext context, Post p) {
  final api = context.read<AppState>().api;
  final s = S.of(context);
  return showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
    builder: (c) => Column(mainAxisSize: MainAxisSize.min, children: [
      Text(s('editHistory'), style: Theme.of(c).textTheme.titleMedium),
      Flexible(
        child: FutureBuilder(
          future: api.history(p.id),
          builder: (c, snap) {
            if (snap.hasError) return Notice(icon: Symbols.cloud_off, text: s('error'));
            if (!snap.hasData) return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
            final list = snap.data!.reversed.toList();
            return ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              itemCount: list.length,
              separatorBuilder: (_, _) => const Divider(height: 24),
              itemBuilder: (c, i) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (list[i].at != null) Text(_date(list[i].at!), style: Theme.of(c).textTheme.bodySmall),
                HtmlBody(list[i].content),
              ]),
            );
          },
        ),
      ),
    ]),
  );
}

String _date(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

// ---------------------------------------------------------------------------
// Comments sheet: the replies and a reply box, without leaving the feed.

/// With [image], only what was said about that image of the post.
Future<void> showCommentsSheet(BuildContext context, Post p, {VoidCallback? onChanged, Media? image}) => showModalBottomSheet(
      context: context,
      // Inside the tab: pages opened from here keep the bottom bar.
      useRootNavigator: false,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => FractionallySizedBox(heightFactor: .88, child: FilterScope(place: 'thread', child: _CommentsSheet(post: p, onChanged: onChanged, image: image))),
    );

class _CommentsSheet extends StatefulWidget {
  final Post post;
  final VoidCallback? onChanged;
  final Media? image;
  const _CommentsSheet({required this.post, this.onChanged, this.image});
  @override
  State<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<_CommentsSheet> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  List<Post>? _replies;
  Object? _error;
  bool _sending = false;
  Post? _replyTo; // a comment being answered, or null for the post itself

  @override
  void initState() {
    super.initState();
    _load();
    _text.addListener(() => setState(() {}));
    _waiting = _mine();
    Outbox.changes.addListener(_onOutbox);
  }

  // ---- Comments waiting for a connection ----

  late final _account = context.read<AppState>().active!.key;
  late final _thread = 'post:${widget.post.rootId ?? widget.post.id}';
  List<OutboxItem> _waiting = const [];

  List<OutboxItem> _mine() {
    final all = Outbox.items(_account, thread: _thread), image = widget.image;
    if (image == null) return all;
    return [
      for (final i in all)
        if (i.data['target_media_id'] == image.id || (i.data['_reply'] is Map && i.data['_reply']['target_media_id'] == image.id)) i,
    ];
  }

  /// One comment more or less on the image.
  void _count(int by) {
    final id = widget.image?.id, counts = widget.post.meta.imageReplies;
    if (id != null) counts[id] = math.max(0, (counts[id] ?? 0) + by);
  }

  void _onOutbox() {
    final now = _mine();
    final ids = {for (final i in now) i.id};
    final gone = _waiting.any((i) => !ids.contains(i.id));
    setState(() => _waiting = now);
    if (gone) _load();
  }

  @override
  void dispose() {
    Outbox.changes.removeListener(_onOutbox);
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final api = context.read<AppState>().api;
      final image = widget.image;
      final ctx = await (image == null ? api.thread(widget.post) : api.context(widget.post.id, image: image.id));
      if (mounted) setState(() => _replies = ctx.descendants);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final app = context.read<AppState>();
    final parent = _replyTo ?? widget.post;
    final key = Outbox.newKey();
    Map<String, dynamic>? body;
    setState(() => _sending = true);
    try {
      final vis = widget.post.visibility == 'public' || widget.post.visibility == 'unlisted' ? 'public' : widget.post.visibility;
      final mention = _replyTo != null && !text.contains(_replyTo!.account.acct) ? '${_replyTo!.account.acct} ' : '';
      body = Api.postBody(content: '$mention$text', parentId: parent.id, visibility: vis, image: _replyTo == null ? widget.image?.id : null);
      final made = await app.api.sendPost(body, key: key);
      SeenPosts.mark(app.active, parent.id);
      if (!mounted) return;
      setState(() {
        _replies = [...?_replies, ?made];
        _text.clear();
        if (_replyTo == null) _count(1);
        _replyTo = null;
        widget.post.replyCount++;
      });
      widget.onChanged?.call();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      });
    } catch (e) {
      final kept = body != null && noAnswer(e) && await _keep(body, parent, key, tried: !Outbox.neverLeft(e));
      if (!mounted) return;
      if (kept) {
        setState(() {
          _text.clear();
          _replyTo = null;
        });
        app.sendWaiting(now: false);
      }
      toast(context, kept ? S.of(context)('outboxKept') : errorText(S.of(context), e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<bool> _keep(Map<String, dynamic> body, Post parent, String key, {required bool tried}) async {
    try {
      await Outbox.add(account: _account, kind: 'post', thread: _thread, data: {...body, '_reply': ?parent.raw}, key: key, tried: tried);
      return true;
    } catch (e) {
      debugPrint('outbox add: $e');
      return false;
    }
  }

  Future<void> _full() async {
    final parent = _replyTo ?? widget.post;
    final image = _replyTo == null ? widget.image?.id : null;
    final root = Navigator.of(context, rootNavigator: true);
    Navigator.of(context).pop();
    final ok = await root.push<bool>(MaterialPageRoute(builder: (_) => ComposeScreen(replyTo: parent, image: image), fullscreenDialog: true));
    if (ok == true) {
      if (image != null) _count(1);
      widget.post.replyCount++;
      widget.onChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final app = context.read<AppState>();
    final me = app.active!;
    final locked = widget.post.meta.repliesLocked;
    Widget body;
    if (_error != null) {
      body = SingleChildScrollView(child: Notice(icon: Symbols.cloud_off, text: errorText(s, _error!), onRetry: _load));
    } else if (_replies == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_replies!.isEmpty) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Symbols.forum, size: 48, color: cs.onSurfaceVariant),
          const SizedBox(height: 8),
          Text(s('noComments'), style: TextStyle(color: cs.onSurfaceVariant)),
        ]),
      );
    } else {
      body = CustomScrollView(controller: _scroll, slivers: [
        ThreadReplies(
          root: widget.post,
          replies: _replies!,
          showImages: widget.image == null,
          onRemoved: (r) {
            setState(() => _replies!.remove(r));
            if (r.parentId == widget.post.id) _count(-1);
            widget.onChanged?.call();
          },
          onLongPress: locked || app.guest ? null : (r) => setState(() => _replyTo = r),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
      ]);
    }

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
        child: Row(children: [
          Expanded(child: Row(children: [
          Flexible(child: Text(
            widget.image == null ? s('commentsTitle') : s.f('imageComments', {'n': widget.post.media.indexWhere((m) => m.id == widget.image!.id) + 1}),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )),
          const SizedBox(width: 8),
          Text('${widget.image == null ? widget.post.replyCount : widget.post.meta.imageReplies[widget.image!.id] ?? 0}', textDirection: TextDirection.ltr, style: TextStyle(color: cs.onSurfaceVariant)),
          ])),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Symbols.close), tooltip: s('cancel')),
        ]),
      ),
      Divider(height: 1, color: cs.outlineVariant),
      Expanded(child: body),
      for (final i in _waiting.take(3))
        ListTile(
          dense: true,
          leading: Icon(i.state == OutboxState.failed ? Symbols.error : Symbols.schedule_send, color: i.state == OutboxState.failed ? cs.error : cs.onSurfaceVariant),
          title: Text(i.text, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(outboxStatus(s, i)),
          onTap: () => outboxActions(context, i),
        ),
      Divider(height: 1, color: cs.outlineVariant),
      if (locked)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Symbols.speaker_notes_off, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(s('repliesLocked'), style: TextStyle(color: cs.onSurfaceVariant)),
          ]),
        )
      else if (app.guest)
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: TextButton(onPressed: () => needsAccount(context), child: Text(s('guestComment'))),
          ),
        )
      else
        Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (_replyTo != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: InputChip(
                      label: Text(s.f('replyTo', {'name': _replyTo!.account.name})),
                      onDeleted: () => setState(() => _replyTo = null),
                    ),
                  ),
                SuggestBar(_text),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Padding(padding: const EdgeInsets.only(bottom: 6), child: Avatar(me.avatarUrl, size: 28, fallback: me.displayName ?? me.handle)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: cs.surface,
                        border: Border.all(color: cs.outlineVariant),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Expanded(
                          child: AutoDirection(
                            controller: _text,
                            builder: (dir) => TextField(
                              controller: _text,
                              textDirection: dir,
                              minLines: 1,
                              maxLines: 5,
                              style: const TextStyle(fontSize: 16),
                              decoration: InputDecoration(
                                hintText: s('writeComment'),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 10, 4, 10),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _full,
                          icon: const Icon(Symbols.open_in_full, size: 20),
                          tooltip: s('openFullComposer'),
                          visualDensity: VisualDensity.compact,
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: IconButton.filled(
                      padding: EdgeInsets.zero,
                      onPressed: _sending || _text.text.trim().isEmpty ? null : _send,
                      icon: _sending
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Symbols.send, size: 20),
                      tooltip: s('reply'),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        ),
    ]);
  }
}
