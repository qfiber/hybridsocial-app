import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/hashtags.dart';

void main() {
  test('trailing hashtags are removed, inline ones kept', () {
    const h = '<p>Hello <a href="https://x/tags/a" class="hashtag">#a</a> world</p>'
        '<p><a href="https://x/tags/b" class="hashtag">#<span>b</span></a> <a href="https://x/tags/c">#c</a></p>';
    final out = stripTrailingHashtags(h);
    expect(out, contains('#a'));
    expect(out, isNot(contains('tags/b')));
    expect(out, isNot(contains('tags/c')));
  });

  test('hashtag-only line inside a paragraph is dropped', () {
    const h = '<p>نص عربي<br><a href="https://x/tags/gaza">#Gaza</a> <a href="https://x/tags/news">#news</a><br>المزيد</p>';
    final out = stripTrailingHashtags(h);
    expect(out, isNot(contains('Gaza')));
    expect(out, contains('نص عربي'));
    expect(out, contains('المزيد'));
  });

  test('a sentence ending in a tag keeps its words', () {
    const h = '<p>Read the news today <a href="https://x/tags/news">#news</a></p>';
    expect(stripTrailingHashtags(h), contains('Read the news today'));
    expect(stripTrailingHashtags(h), isNot(contains('#news')));
  });
}
