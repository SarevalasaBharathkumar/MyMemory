import 'dart:collection';
import 'dart:convert';

/// Notes are stored in `Note.content` either as plain text (older notes, and
/// notes Orbi writes) or as the rich editor's document JSON
/// (`{"document": {...}}`). Search, Orbi and the note cards only ever need
/// readable text, so everything goes through [plain].
class NoteText {
  const NoteText._();

  static bool isRich(String content) => content.trimLeft().startsWith('{"document"');

  // Cards rebuild often and rich notes can be large, so remember results.
  // (A String's hashCode is computed once and cached, so this lookup is cheap.)
  static final _cache = <int, String>{};

  /// Readable text for any note content. Checklist items become "[checked] ..." /
  /// "[unchecked] ..." lines (spelled out so an AI can't misread them),
  /// tables become " | "-separated rows and images become "[image]".
  static String plain(String content) {
    if (!isRich(content)) return content;
    final key = content.hashCode ^ content.length;
    final hit = _cache[key];
    if (hit != null) return hit;

    String out;
    try {
      final doc = (jsonDecode(content) as Map)['document'] as Map;
      final lines = <String>[];
      _walk((doc['children'] as List?) ?? const [], lines);
      out = lines.join('\n').trim();
    } catch (_) {
      out = content; // unreadable: better to show something than nothing
    }
    _cache[key] = out;
    if (_cache.length > 300) _cache.remove(_cache.keys.first);
    return out;
  }

  /// The same text with checklist words turned into ☑ / ☐, for note cards.
  static String preview(String content) => plain(content).replaceAllMapped(
        RegExp(r'^\[(un)?checked\] ', multiLine: true),
        (m) => m[1] == null ? '☑ ' : '☐ ',
      );

  static String _deltaText(Map node) {
    final attrs = (node['data'] ?? node['attributes']) as Map?;
    final delta = attrs?['delta'] as List?;
    if (delta == null) return '';
    return delta.map((op) => op is Map ? (op['insert']?.toString() ?? '') : '').join();
  }

  static void _walk(List nodes, List<String> lines) {
    for (final n in nodes) {
      if (n is! Map) continue;
      final type = n['type'] as String? ?? '';
      final attrs = ((n['data'] ?? n['attributes']) as Map?) ?? const {};
      final children = (n['children'] as List?) ?? const [];

      switch (type) {
        case 'image':
          lines.add('[image]');
          continue;
        case 'divider':
          continue;
        case 'table':
          _table(children, lines);
          continue;
        case 'todo_list':
          final text = _deltaText(n);
          lines.add(
              '${attrs['checked'] == true ? '[checked]' : '[unchecked]'} $text'.trimRight());
        case 'bulleted_list':
          lines.add('• ${_deltaText(n)}'.trimRight());
        default:
          final text = _deltaText(n);
          if (text.isNotEmpty) lines.add(text);
      }
      if (children.isNotEmpty) _walk(children, lines);
    }
  }

  /// A table's children are its cells; each cell knows its row.
  static void _table(List cells, List<String> lines) {
    final rows = SplayTreeMap<int, List<String>>();
    for (final c in cells) {
      if (c is! Map) continue;
      final attrs = ((c['data'] ?? c['attributes']) as Map?) ?? const {};
      final row = (attrs['rowPosition'] as int?) ?? 0;
      final cellLines = <String>[];
      _walk((c['children'] as List?) ?? const [], cellLines);
      rows.putIfAbsent(row, () => []).add(cellLines.join(' ').trim());
    }
    for (final r in rows.values) {
      final line = r.join(' | ').trim();
      if (line.replaceAll('|', '').trim().isNotEmpty) lines.add(line);
    }
  }
}
