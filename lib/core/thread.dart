import 'models.dart';

// How the replies under a post are laid out, after the web's
// ThreadedReplies.svelte. Pure functions, so they can be tested alone.

/// One reply in the nested layout, ready to draw.
class ThreadRow {
  final Post post;

  /// 0 for a direct reply to the open post.
  final int depth;

  /// Another reply to the same post follows: its line goes on down.
  final bool more;

  /// For each ancestor, by depth: whether a sibling of it follows, so its
  /// line passes beside this row.
  final List<bool> through;

  /// Replies under this one that are not shown yet (0 when all are).
  final int hidden;
  const ThreadRow(this.post, {this.depth = 0, this.more = false, this.through = const [], this.hidden = 0});
}

/// The conversation seen from [post]: what it answers, from the first post
/// down to its parent, and every reply under it at any depth. [all] is the
/// rest of the conversation in any order.
({List<Post> ancestors, List<Post> descendants}) threadAround(Post post, Iterable<Post> all) {
  final byId = {for (final p in all) p.id: p}..remove(post.id);
  final up = <Post>[];
  for (var p = byId.remove(post.parentId); p != null; p = byId.remove(p.parentId)) {
    up.add(p);
  }
  // A deleted post in between breaks the chain: still start from the first.
  final root = byId.remove(post.rootId);
  if (root != null) up.add(root);
  final under = {post.id};
  final down = <Post>[];
  for (var found = true; found;) {
    found = false;
    for (final p in byId.values) {
      if (!under.contains(p.id) && under.contains(p.parentId)) {
        under.add(p.id);
        found = true;
      }
    }
  }
  for (final p in byId.values) {
    if (under.contains(p.id)) down.add(p);
  }
  return (ancestors: up.reversed.toList(), descendants: down);
}

/// Levels shown before "show more replies", and how many each tap adds.
const threadDepth = 4, threadStep = 5;

class _Node {
  final Post post;
  final children = <_Node>[];
  _Node(this.post);
  int get count => children.fold(0, (n, c) => n + 1 + c.count);
}

/// Nested layout: the visible replies top to bottom. [expanded] holds, by
/// post id, the extra levels opened under that reply.
List<ThreadRow> threadRows(List<Post> replies, {Map<String, int> expanded = const {}}) {
  final nodes = {for (final p in replies) p.id: _Node(p)};
  final roots = <_Node>[];
  for (final n in nodes.values) {
    final parent = nodes[n.post.parentId];
    (parent == null || parent == n ? roots : parent.children).add(n);
  }
  final rows = <ThreadRow>[];
  void walk(List<_Node> level, int depth, int budget, List<bool> through) {
    for (var i = 0; i < level.length; i++) {
      final n = level[i];
      final extra = depth + (expanded[n.post.id] ?? 0);
      final limit = extra > budget ? extra : budget;
      final open = depth < limit;
      final more = i < level.length - 1;
      rows.add(ThreadRow(n.post, depth: depth, more: more, through: through, hidden: open ? 0 : n.count));
      if (open) walk(n.children, depth + 1, limit, [...through, more]);
    }
  }

  walk(roots, 0, threadDepth, const []);
  return rows;
}

/// Flat layout: every reply, oldest first. [replyTo] names who it answers
/// when that isn't the open post's author, as nesting no longer shows it.
List<({Post post, String? replyTo})> flatReplies(List<Post> replies, String rootAccountId) {
  final byId = {for (final p in replies) p.id: p};
  final sorted = [...replies]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  return [
    for (final p in sorted)
      (
        post: p,
        replyTo: switch (byId[p.parentId]) {
          final parent? when parent.account.id != rootAccountId => parent.account.acct,
          _ => null,
        },
      ),
  ];
}
