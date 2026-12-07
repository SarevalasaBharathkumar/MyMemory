/// A web address found inside some text.
class UrlSpan {
  final int start;
  final int end; // exclusive
  final String url; // normalised, always has a scheme
  const UrlSpan(this.start, this.end, this.url);
}

// Full addresses ("https://…", "www.…") and bare domains with a common ending
// ("instagram.com/reel/abc"). A bare domain must not follow "@" (an email) or a
// letter/dot (the middle of a longer word).
final _urlRe = RegExp(
  r'(?:https?://|www\.)[^\s<>"]+'
  r'|(?<![@\w.\-])(?:[a-z0-9](?:[a-z0-9\-]*[a-z0-9])?\.)+'
  r'(?:com|org|net|in|io|co|app|dev|me|ly|gg|tv|ai|edu|gov|info|xyz|be)'
  r'(?::\d+)?(?:/[^\s<>"]*)?(?![\w@\-])',
  caseSensitive: false,
);

final _hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*://');

/// Adds `https://` when there is no scheme, so "www.site.com" opens correctly.
String normalizeUrl(String input) {
  final t = input.trim();
  if (t.isEmpty) return t;
  if (_hasScheme.hasMatch(t) || t.startsWith('mailto:') || t.startsWith('tel:')) {
    return t;
  }
  return 'https://$t';
}

String _trimEnd(String s) {
  var t = s;
  while (t.isNotEmpty && '.,;:!?\'")]}>'.contains(t[t.length - 1])) {
    // keep a closing bracket that belongs to the address, e.g. .../wiki/Foo_(bar)
    if (t.endsWith(')') && t.contains('(')) break;
    t = t.substring(0, t.length - 1);
  }
  return t;
}

/// Every web address in [text], with trailing punctuation removed.
List<UrlSpan> findUrls(String text) {
  final out = <UrlSpan>[];
  for (final m in _urlRe.allMatches(text)) {
    final trimmed = _trimEnd(m[0]!);
    if (trimmed.length < 4) continue;
    out.add(UrlSpan(m.start, m.start + trimmed.length, normalizeUrl(trimmed)));
  }
  return out;
}
