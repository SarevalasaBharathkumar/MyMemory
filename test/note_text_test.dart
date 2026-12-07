import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_memory_ask_your_notes/data/models.dart';
import 'package:my_memory_ask_your_notes/data/note_text.dart';

String rich(List<Node> nodes) =>
    jsonEncode(Document(root: pageNode(children: nodes)).toJson());

Note noteWith(String content, {String title = ''}) => Note(
      id: 'n',
      title: title,
      content: content,
      createdAt: 0,
      updatedAt: 0,
    );

void main() {
  test('plain text passes through unchanged', () {
    expect(NoteText.isRich('just a note'), isFalse);
    expect(NoteText.plain('just a note'), 'just a note');
  });

  test('rich text: paragraphs, headings, checklists and bullets', () {
    final c = rich([
      headingNode(level: 1, text: 'Shopping'),
      paragraphNode(text: 'Weekend list'),
      todoListNode(checked: true, text: 'Milk'),
      todoListNode(checked: false, text: 'Eggs'),
      bulletedListNode(text: 'Bread'),
    ]);
    expect(NoteText.isRich(c), isTrue);
    expect(NoteText.plain(c), 'Shopping\nWeekend list\n[checked] Milk\n[unchecked] Eggs\n• Bread');
  });

  test('images show as [image] and dividers are skipped', () {
    final c = rich([
      paragraphNode(text: 'Receipt'),
      imageNode(url: 'AAAA'),
      dividerNode(),
    ]);
    expect(NoteText.plain(c), 'Receipt\n[image]');
  });

  test('tables become " | " separated rows', () {
    // fromList takes columns: [[a, b], [c, d]] is column 1 = a,b and column 2 = c,d
    final c = rich([
      TableNode.fromList([
        ['Name', 'Ann'],
        ['Age', '31'],
      ]).node,
    ]);
    expect(NoteText.plain(c), 'Name | Age\nAnn | 31');
  });

  test('a blank rich note counts as empty, a note with an image does not', () {
    expect(noteWith(rich([paragraphNode(text: '')])).isEmpty, isTrue);
    expect(noteWith(rich([imageNode(url: 'AAAA')])).isEmpty, isFalse);
    expect(noteWith(rich([paragraphNode(text: '')]), title: 'Hi').isEmpty, isFalse);
    expect(noteWith('').isEmpty, isTrue);
  });
}
