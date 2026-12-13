import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/branding.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/core/servers.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('ServerDirectory.normalize', () {
    test('accepts plain, URL and handle forms', () {
      expect(ServerDirectory.normalize('bassam.social'), 'bassam.social');
      expect(ServerDirectory.normalize(' https://Bassam.Social/explore?x=1 '), 'bassam.social');
      expect(ServerDirectory.normalize('@saleh@bassam.social'), 'bassam.social');
      expect(ServerDirectory.normalize('bassam.social:443'), 'bassam.social');
    });
    test('rejects junk', () {
      expect(ServerDirectory.normalize(''), isNull);
      expect(ServerDirectory.normalize('localhost'), isNull);
      expect(ServerDirectory.normalize('not a domain'), isNull);
    });
  });

  group('parseColor', () {
    test('hex forms', () {
      expect(parseColor('#6c3edd'), const Color(0xFF6C3EDD));
      expect(parseColor('#fff'), const Color(0xFFFFFFFF));
      expect(parseColor('#6c3edd80'), const Color(0x806C3EDD));
      expect(parseColor('nope'), isNull);
      expect(parseColor(null), isNull);
    });
  });

  test('Branding uses the server primary colour', () {
    final b = Branding(ServerTheme.fromJson({'color_primary': '#6c3edd', 'color_bg': '#ffffff', 'mode': 'dark'}));
    expect(b.light().colorScheme.primary, const Color(0xFF6C3EDD));
    expect(b.light().colorScheme.surface, const Color(0xFFFFFFFF));
    expect(b.operatorMode, ThemeMode.dark);
    // Light backgrounds must not leak into dark mode.
    expect(b.dark().colorScheme.surface, isNot(const Color(0xFFFFFFFF)));
  });

  group('Post.fromJson', () {
    final account = {'id': 'a1', 'handle': 'saleh', 'display_name': 'صالح', 'avatar_url': 'https://x/a.png'};

    test('native HybridSocial shape', () {
      final p = Post.fromJson({
        'id': 'p1',
        'content_html': '<p>مرحبا</p>',
        'created_at': '2026-12-13T07:45:53Z',
        'account': account,
        'boost_count': 3,
        'reaction_count': 5,
        'reply_count': 1,
        'is_boosted': true,
        'current_user_reaction': 'love',
        'media_attachments': [
          {'id': 'm', 'type': 'image', 'url': 'https://x/i.png', 'meta': {'original': {'width': 400, 'height': 200}}},
        ],
      });
      expect(p.contentHtml, '<p>مرحبا</p>');
      expect(p.boostCount, 3);
      expect(p.reactionCount, 5);
      expect(p.isBoosted, isTrue);
      expect(p.myReaction, 'love');
      expect(p.media.single.aspect, 2.0);
      expect(p.account.name, 'صالح');
      expect(p.account.acct, '@saleh');
    });

    test('Mastodon shape with reblog wrapper', () {
      final p = Post.fromJson({
        'id': 'wrap',
        'content': '',
        'created_at': '2026-12-13T07:45:53Z',
        'account': {'id': 'b', 'acct': 'booster@other.social', 'display_name': ''},
        'reblog': {
          'id': 'orig',
          'content': '<p>hi</p>',
          'created_at': '2026-12-13T07:00:00Z',
          'account': {'id': 'c', 'acct': 'author'},
          'reblogs_count': 2,
          'favourites_count': 4,
          'favourited': true,
        },
      });
      expect(p.id, 'orig');
      expect(p.boostedBy?.handle, 'booster@other.social');
      expect(p.boostedBy?.name, 'booster@other.social');
      expect(p.boostCount, 2);
      expect(p.reactionCount, 4);
      expect(p.myReaction, 'like');
    });
  });

  test('ServerInfo reads title, limits and VAPID key', () {
    final i = ServerInfo.fromJson('bassam.social', {
      'title': 'منصة بسّام',
      'short_description': 'صُنع من أجل الحريّة',
      'max_toot_chars': 5000,
      'registrations': true,
      'pleroma': {'vapid_public_key': 'BKEY'},
      'theme': {'color_primary': '#6c3edd', 'logo_url': 'https://x/logo.svg', 'empty': ''},
      'og_image_url': 'https://x/og.png',
    });
    expect(i.title, 'منصة بسّام');
    expect(i.maxPostLength, 5000);
    expect(i.registrationsOpen, isTrue);
    expect(i.vapidKey, 'BKEY');
    expect(i.theme.logoUrl, 'https://x/logo.svg');
    expect(i.theme.raw.containsKey('empty'), isFalse);
    expect(i.thumbnail, 'https://x/og.png');
  });
}
