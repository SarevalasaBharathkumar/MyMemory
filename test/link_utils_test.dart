import 'package:flutter_test/flutter_test.dart';
import 'package:my_memory_ask_your_notes/ui/link_utils.dart';

void main() {
  test('normalizeUrl adds https only when there is no scheme', () {
    expect(normalizeUrl('www.example.com'), 'https://www.example.com');
    expect(normalizeUrl('instagram.com/p/abc'), 'https://instagram.com/p/abc');
    expect(normalizeUrl('https://a.com'), 'https://a.com');
    expect(normalizeUrl('http://a.com'), 'http://a.com');
    expect(normalizeUrl('mailto:a@b.com'), 'mailto:a@b.com');
  });

  test('findUrls finds full and bare addresses and drops trailing punctuation', () {
    const text = 'see https://www.instagram.com/reel/abc123/, then youtu.be/xyz or '
        'visit www.example.com.';
    final urls = findUrls(text).map((u) => u.url).toList();
    expect(urls, contains('https://www.instagram.com/reel/abc123/'));
    expect(urls, contains('https://www.example.com'));
    expect(urls.any((u) => u.endsWith(',') || u.endsWith('.')), isFalse);
  });

  test('findUrls reports exact positions', () {
    const text = 'go to www.example.com now';
    final span = findUrls(text).single;
    expect(text.substring(span.start, span.end), 'www.example.com');
  });

  test('findUrls ignores email addresses and ordinary words', () {
    expect(findUrls('mail me at john@gmail.com please'), isEmpty);
    expect(findUrls('buy milk, eggs and bread'), isEmpty);
    expect(findUrls('version 1.2 of the plan'), isEmpty);
  });
}
