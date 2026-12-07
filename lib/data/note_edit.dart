import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';

import 'note_text.dart';

/// How lines of text should be turned into a note's content.
enum NoteListFormat { text, bullets, numbered, checklist }

/// Builds and edits note content without opening the editor. Used by Orbi to
/// create real lists (checklists / bullets) and to add to existing notes.
class NoteEditing {
  const NoteEditing._();

  static NoteListFormat parseFormat(String? s) {
    switch (s?.trim().toLowerCase()) {
      case 'checklist':
      case 'todo':
      case 'checkbox':
      case 'checkboxes':
        return NoteListFormat.checklist;
      case 'bullets':
      case 'bullet':
      case 'list':
        return NoteListFormat.bullets;
      case 'numbered':
      case 'numbers':
      case 'steps':
        return NoteListFormat.numbered;
      default:
        return NoteListFormat.text;
    }
  }

  // Leading list markers a model might add: "- ", "* ", "• ", "1. ", "[ ] ", "☐ ".
  static final _marker = RegExp(r'^\s*(?:[-*•–]|\d+[.)]|\[[ xX]?\]|☐|☑)\s*');

  static List<String> _items(String content) => content
      .split(RegExp(r'\r?\n'))
      .map((l) => l.replaceFirst(_marker, '').trim())
      .where((l) => l.isNotEmpty)
      .toList();

  static Node _node(String line, NoteListFormat f) {
    switch (f) {
      case NoteListFormat.checklist:
        return todoListNode(checked: false, text: line);
      case NoteListFormat.bullets:
        return bulletedListNode(text: line);
      case NoteListFormat.numbered:
        return numberedListNode(delta: Delta()..insert(line));
      case NoteListFormat.text:
        return paragraphNode(text: line);
    }
  }

  static List<Node> _nodes(String content, NoteListFormat f) {
    if (f == NoteListFormat.text) {
      return [for (final l in content.split('\n')) paragraphNode(text: l)];
    }
    return [for (final l in _items(content)) _node(l, f)];
  }

  /// Content for a brand-new note. Plain text stays plain; lists become a real
  /// editor document so they open as checklists / bullets.
  static String build(String content, NoteListFormat f) {
    if (f == NoteListFormat.text) return content;
    return jsonEncode(Document(root: pageNode(children: _nodes(content, f))).toJson());
  }

  static Document _documentFrom(String content) {
    if (NoteText.isRich(content)) {
      try {
        return Document.fromJson(jsonDecode(content) as Map<String, dynamic>);
      } catch (_) {
        // fall through: treat as plain text
      }
    }
    return Document(
      root: pageNode(children: [for (final l in content.split('\n')) paragraphNode(text: l)]),
    );
  }

  /// [existing] with [addition] added at the end, keeping any formatting.
  static String append(String existing, String addition, NoteListFormat f) {
    if (f == NoteListFormat.text && !NoteText.isRich(existing)) {
      return existing.trim().isEmpty ? addition : '${existing.trimRight()}\n$addition';
    }
    final doc = _documentFrom(existing);
    final children = doc.root.children;
    // A trailing empty paragraph would leave a gap before the new items.
    if (children.isNotEmpty) {
      final last = children.last;
      final empty = last.type == ParagraphBlockKeys.type &&
          (last.delta?.toPlainText() ?? '').isEmpty &&
          last.children.isEmpty;
      if (empty && children.length > 1) doc.delete([children.length - 1]);
    }
    doc.insert([doc.root.children.length], _nodes(addition, f));
    return jsonEncode(doc.toJson());
  }
}
