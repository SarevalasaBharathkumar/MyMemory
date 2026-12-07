import 'package:flutter_test/flutter_test.dart';
import 'package:my_memory_ask_your_notes/data/notes_repository.dart';

void main() {
  stemTests();
  test('chunkText returns nothing for an empty note', () {
    expect(NotesRepository.chunkText('', '  '), isEmpty);
  });

  test('chunkText keeps the title in the first chunk', () {
    final c = NotesRepository.chunkText('Groceries', 'milk\neggs');
    expect(c.first, contains('Groceries'));
    expect(c.first, contains('milk'));
  });

  test('chunkText splits long text into bounded chunks', () {
    final long = List.filled(400, 'word').join(' ');
    final c = NotesRepository.chunkText('T', long, maxLen: 600);
    expect(c.length, greaterThan(1));
    expect(c.every((x) => x.length <= 600), isTrue);
  });

  test('tokens drops stopwords and short words', () {
    expect(NotesRepository.tokens('What is my WiFi password?'),
        containsAll(['wifi', 'password']));
    expect(NotesRepository.tokens('what is my'), isEmpty);
  });
}

void stemTests() {
  test('stem matches word forms: groceries/grocery, fruits/fruit', () {
    expect(NotesRepository.stem('groceries'), 'grocer');
    expect('grocery'.startsWith(NotesRepository.stem('groceries')), isTrue);
    expect('fruit'.startsWith(NotesRepository.stem('fruits')), isTrue);
    expect('fruits'.startsWith(NotesRepository.stem('fruit')), isTrue);
    expect(NotesRepository.stem('milk'), 'milk'); // short words unchanged
  });
}
