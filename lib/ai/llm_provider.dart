class ChatMessage {
  final String role; // 'user' | 'assistant'
  final String content;
  const ChatMessage(this.role, this.content);
}

class LlmException implements Exception {
  final String message;

  /// True when the provider's quota/rate limit is exhausted (HTTP 429), so the
  /// caller may fall back to another provider.
  final bool quotaExceeded;

  /// True when the stored credential was rejected (401/403).
  final bool unauthorized;

  const LlmException(this.message,
      {this.quotaExceeded = false, this.unauthorized = false});

  @override
  String toString() => message;
}

abstract class LlmProvider {
  String get id;
  String get label;

  /// Whether this provider can be used right now (key present / OS AI ready).
  Future<bool> isAvailable();

  Future<String> complete({
    required String system,
    required List<ChatMessage> messages,
  });
}
