import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// Port of the web's frontend/src/lib/utils/hashtag-footer.ts.
///
/// When a post has tags, the hashtags at the end of its body and any line
/// or paragraph made only of hashtags are removed from the text; the card
/// then shows every tag as a chip under the body. Hashtags inside a
/// sentence stay where they are.
String stripTrailingHashtags(String source) {
  if (source.isEmpty) return source;
  final root = html.parseFragment(source);

  var guard = 50;
  while (guard-- > 0) {
    final leaf = _deepestLast(root);
    if (leaf == null) break;
    // Mastodon wraps the tag text: <a class="hashtag">#<span>tag</span></a>.
    final tag = _enclosingHashtag(leaf, root);
    if (tag != null) {
      _removeWithPrecedingWhitespace(tag);
      continue;
    }
    if (_isWhitespace(leaf)) {
      leaf.remove();
      continue;
    }
    break;
  }
  _removeEmptyTrailing(root);
  _removeHashtagOnlyParagraphs(root);
  return root.outerHtml;
}

const _trimmable = {'p', 'div', 'blockquote', 'section'};
const _blocking = {'img', 'video', 'iframe', 'audio', 'blockquote', 'pre', 'code'};
final _tagHref = RegExp(r'/tags?/[^/?#]+$');
final _sentenceEnd = RegExp(r'[.!?،؛؟。！？]');

bool isHashtagLink(dom.Node n) {
  if (n is! dom.Element || n.localName != 'a') return false;
  if (n.classes.contains('hashtag')) return true;
  return _tagHref.hasMatch(n.attributes['href'] ?? '');
}

bool _isWhitespace(dom.Node n) {
  if (n is dom.Text) return n.text.replaceAll(' ', ' ').trim().isEmpty;
  return n is dom.Element && n.localName == 'br';
}

dom.Node? _deepestLast(dom.Node root) {
  var n = root.nodes.isEmpty ? null : root.nodes.last;
  while (n is dom.Element && n.nodes.isNotEmpty) {
    n = n.nodes.last;
  }
  return n;
}

dom.Element? _enclosingHashtag(dom.Node leaf, dom.Node root) {
  dom.Node? n = leaf;
  while (n != null && n != root) {
    if (isHashtagLink(n)) return n as dom.Element;
    // Only climb while [n] is the last child: otherwise text follows the tag.
    final p = n.parentNode;
    if (p == null || p.nodes.isEmpty || p.nodes.last != n) return null;
    n = p;
  }
  return null;
}

void _removeWithPrecedingWhitespace(dom.Node n) {
  final parent = n.parentNode;
  if (parent == null) return;
  var i = parent.nodes.indexOf(n) - 1;
  while (i >= 0 && _isWhitespace(parent.nodes[i])) {
    parent.nodes[i].remove();
    i--;
  }
  n.remove();
}

void _removeEmptyTrailing(dom.Node root) {
  var safety = 20;
  while (safety-- > 0 && root.nodes.isNotEmpty) {
    final last = root.nodes.last;
    if (last is dom.Element &&
        _trimmable.contains(last.localName) &&
        last.text.trim().isEmpty &&
        last.querySelector('img, video, iframe, audio') == null) {
      last.remove();
      continue;
    }
    if (last is dom.Text && last.text.trim().isEmpty) {
      last.remove();
      continue;
    }
    break;
  }
}

void _removeHashtagOnlyParagraphs(dom.DocumentFragment root) {
  for (final el in root.querySelectorAll('p, div, blockquote, section').toList()) {
    if (el.parentNode == null) continue;
    _stripHashtagOnlyLines(el);
    if (_isHashtagOnly(el)) el.remove();
  }
}

/// A <br>-separated line made only of hashtags is dropped with its <br>.
void _stripHashtagOnlyLines(dom.Element el) {
  final segments = <(List<dom.Node>, dom.Node?)>[];
  var current = <dom.Node>[];
  for (final c in el.nodes.toList()) {
    if (c is dom.Element && c.localName == 'br') {
      segments.add((current, c));
      current = [];
    } else {
      current.add(c);
    }
  }
  if (current.isNotEmpty) segments.add((current, null));
  if (segments.length < 2) return;
  for (final (nodes, br) in segments) {
    if (_segmentHashtagOnly(nodes)) {
      for (final n in nodes) {
        n.remove();
      }
      br?.remove();
    }
  }
}

bool _segmentHashtagOnly(List<dom.Node> nodes) {
  var saw = false;
  for (final n in nodes) {
    final (count, residue, blocked) = _countNode(n);
    if (blocked) return false;
    saw = saw || count > 0;
    if (residue.trim().isNotEmpty) return false;
  }
  return saw;
}

(int, String, bool) _countNode(dom.Node n) {
  if (isHashtagLink(n)) return (1, '', false);
  if (_isWhitespace(n)) return (0, '', false);
  if (n is dom.Text) return (0, n.text, false);
  if (n is! dom.Element) return (0, '', false);
  if (_blocking.contains(n.localName) || n.localName == 'a') return (0, '', true);
  final (c, r) = _countContent(n);
  return (c, r, false);
}

(int, String) _countContent(dom.Node node) {
  var count = 0;
  var residue = '';
  for (final c in node.nodes) {
    if (isHashtagLink(c)) {
      count++;
      continue;
    }
    if (_isWhitespace(c)) continue;
    if (c is dom.Text) {
      residue += c.text;
      continue;
    }
    if (c is dom.Element) {
      if (_blocking.contains(c.localName) || c.localName == 'a') return (0, c.text);
      final (ic, ir) = _countContent(c);
      count += ic;
      residue += ir;
    }
  }
  return (count, residue);
}

bool _isHashtagOnly(dom.Element el) {
  final (count, residue) = _countContent(el);
  if (count == 0) return false;
  if (residue.isEmpty) return true;
  final t = residue.trim();
  if (count < 2) return false;
  if (_sentenceEnd.hasMatch(t)) return false;
  if (t.isEmpty) return true;
  return t.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).length <= count;
}
