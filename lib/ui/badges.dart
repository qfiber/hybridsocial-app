import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../l10n/strings.dart';
import 'forms.dart';

/// The marks after an account's name, as on the website: its roles, then its
/// highest level of verification.
class AccountBadges extends StatelessWidget {
  final Account account;
  final double size;
  const AccountBadges(this.account, {super.key, this.size = 16});

  /// The website's own drawings (frontend/static/badges).
  static const _art = {
    'owner': 'owner',
    'admin': 'admin',
    'moderator': 'moderator',
    'bot': 'robot',
    'verified_l0': 'basic',
    'verified_l1': 'init',
    'verified_l2': 'pro',
    'verified_l3': 'max',
  };

  /// What a badge says. On a post in a group or a page the server's label also
  /// names it: "Admin of Gardeners".
  static String label(S s, AccountBadge b) {
    final key = 'badge_${b.type}', own = s(key);
    if (own == key) return b.label ?? b.type;
    final place = RegExp(r'^\w+ of (.+)$').firstMatch(b.label ?? '')?[1];
    return place == null ? own : s.f('badgeOf', {'role': own, 'name': isolated(place)});
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final (:badges, :verified) = account.shownBadges;
    if (badges.isEmpty && !verified) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (verified)
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
          child: Icon(Symbols.verified, size: size, fill: 1, color: cs.primary, semanticLabel: s('badge_verified_l1')),
        ),
      for (final b in badges)
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
          child: Tooltip(
            message: label(s, b),
            child: _art[b.type] == null
                ? Icon(Symbols.label, size: size, color: cs.primary)
                : SvgPicture.asset('assets/badges/${_art[b.type]}.svg', height: size),
          ),
        ),
    ]);
  }
}
