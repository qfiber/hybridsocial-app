import 'models.dart';

/// Places a filter applies to, in the server's names.
const filterContexts = ['home', 'public', 'notifications', 'thread'];

/// A word or phrase to hide, or to cover with a warning
/// (`/api/v1/accounts/filters`). The server stores them; matching is the
/// app's job, as it is the website's.
class ContentFilter {
  final String id, phrase;
  final bool hide, wholeWord;
  final List<String> contexts;
  final DateTime? expiresAt;
  ContentFilter({this.id = '', required this.phrase, this.hide = false, this.wholeWord = true, this.contexts = filterContexts, this.expiresAt});

  factory ContentFilter.fromJson(Map<String, dynamic> j) => ContentFilter(
        id: '${j['id']}',
        phrase: '${j['phrase'] ?? ''}',
        hide: j['action'] == 'hide',
        wholeWord: j['whole_word'] == true,
        contexts: [for (final c in (j['context'] as List?) ?? const []) '$c'],
        expiresAt: DateTime.tryParse('${j['expires_at']}')?.toLocal(),
      );

  bool get expired => expiresAt != null && expiresAt!.isBefore(DateTime.now());

  /// Everything the server said, to tell whether a filter changed.
  Object get all => (id, phrase, hide, wholeWord, contexts.join(','), expiresAt);

  /// Letters and marks of any script count as part of a word: \b knows only
  /// Latin ones, so a filter for an Arabic word would never match.
  late final RegExp _pattern = () {
    final p = RegExp.escape(phrase.trim());
    const w = r'[\p{L}\p{M}\p{N}_]';
    return RegExp(wholeWord ? '(?<!$w)$p(?!$w)' : p, caseSensitive: false, unicode: true);
  }();

  bool matches(String text) => phrase.trim().isNotEmpty && _pattern.hasMatch(text);
}

/// What the filters say of [p] in [context]: the one that hides it, else the
/// first that warns, else null.
ContentFilter? filterFor(Post p, List<ContentFilter> filters, String context) {
  if (filters.isEmpty) return null;
  ContentFilter? warn;
  String? text;
  for (final f in filters) {
    if (f.expired || !f.contexts.contains(context)) continue;
    text ??= '${p.spoilerText ?? ''} ${p.contentHtml.replaceAll(RegExp(r'<(br|/p|/li|/div)[^>]*>'), ' ').replaceAll(RegExp(r'<[^>]*>'), '').replaceAll('&amp;', '&').replaceAll('&#39;', "'").replaceAll('&quot;', '"')}';
    if (!f.matches(text)) continue;
    if (f.hide) return f;
    warn ??= f;
  }
  return warn;
}
