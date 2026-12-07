import 'package:flutter_test/flutter_test.dart';
import 'package:my_memory_ask_your_notes/data/note_edit.dart';
import 'package:my_memory_ask_your_notes/data/note_text.dart';

void main() {
  test('format names map to the right list type', () {
    expect(NoteEditing.parseFormat('checklist'), NoteListFormat.checklist);
    expect(NoteEditing.parseFormat('Bullets'), NoteListFormat.bullets);
    expect(NoteEditing.parseFormat('numbered'), NoteListFormat.numbered);
    expect(NoteEditing.parseFormat(null), NoteListFormat.text);
    expect(NoteEditing.parseFormat('anything else'), NoteListFormat.text);
  });

  test('a requested checklist becomes real checklist items, markers stripped', () {
    final c = NoteEditing.build('- Papaya\n2. Guava\n\n[ ] Mango', NoteListFormat.checklist);
    expect(NoteText.isRich(c), isTrue);
    expect(NoteText.plain(c), '[unchecked] Papaya\n[unchecked] Guava\n[unchecked] Mango');
  });

  test('a requested bullet list becomes bullets', () {
    final c = NoteEditing.build('Bike\nCar', NoteListFormat.bullets);
    expect(NoteText.plain(c), '• Bike\n• Car');
  });

  test('plain text notes stay plain', () {
    expect(NoteEditing.build('hello\nworld', NoteListFormat.text), 'hello\nworld');
  });

  test('adding text to a plain note keeps it plain', () {
    expect(NoteEditing.append('Hello', 'World', NoteListFormat.text), 'Hello\nWorld');
    expect(NoteEditing.append('', 'World', NoteListFormat.text), 'World');
  });

  test('adding items to a checklist keeps the existing items', () {
    final base = NoteEditing.build('Papaya\nGuava', NoteListFormat.checklist);
    final out = NoteEditing.append(base, 'Mango', NoteListFormat.checklist);
    expect(NoteText.plain(out),
        '[unchecked] Papaya\n[unchecked] Guava\n[unchecked] Mango');
  });

  test('adding a list to a plain note keeps its text and adds the list', () {
    final out = NoteEditing.append('Shopping', 'Milk\nEggs', NoteListFormat.checklist);
    expect(NoteText.plain(out), 'Shopping\n[unchecked] Milk\n[unchecked] Eggs');
  });
}
