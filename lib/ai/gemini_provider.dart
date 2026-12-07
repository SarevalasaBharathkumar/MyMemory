import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ai_settings.dart';
import 'llm_provider.dart';

/// Gemini via the user's own (free) AI Studio key, called over Google's REST
/// API directly (the old Dart SDK is deprecated and lags behind new models).
class GeminiProvider implements LlmProvider {
  GeminiProvider(this._settings);
  final AiSettings _settings;

  /// Google's current Flash-Lite model. `gemini-2.5-flash*` is being retired
  /// (requests are re-routed to this model from December 1, 2026).
  static const model = 'gemini-3.5-flash-lite';

  static const _host = 'generativelanguage.googleapis.com';

  /// Checks a key with a cheap "list models" call. Returns false if Google
  /// rejects it; throws [LlmException] if the check itself could not run.
  static Future<bool> validateKey(String key) async {
    try {
      final res = await http
          .get(Uri.https(_host, '/v1beta/models', {'pageSize': '1'}),
              headers: {'x-goog-api-key': key})
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) return true;
      if (res.statusCode == 400 || res.statusCode == 401 || res.statusCode == 403) {
        return false;
      }
      throw LlmException('Could not check the key (error ${res.statusCode}).');
    } on LlmException {
      rethrow;
    } catch (_) {
      throw const LlmException('Could not check the key. Are you online?');
    }
  }

  @override
  String get id => 'gemini';
  @override
  String get label => 'Gemini (your key)';

  @override
  Future<bool> isAvailable() async => (_settings.geminiKey ?? '').isNotEmpty;

  @override
  Future<String> complete({
    required String system,
    required List<ChatMessage> messages,
  }) async {
    final http.Response res;
    try {
      res = await http
          .post(
            Uri.https(_host, '/v1beta/models/$model:generateContent'),
            headers: {
              'x-goog-api-key': _settings.geminiKey ?? '',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'systemInstruction': {
                'parts': [
                  {'text': system}
                ]
              },
              'contents': [
                for (final m in messages)
                  {
                    'role': m.role == 'assistant' ? 'model' : 'user',
                    'parts': [
                      {'text': m.content}
                    ],
                  },
              ],
            }),
          )
          .timeout(const Duration(seconds: 90));
    } catch (_) {
      throw const LlmException('Could not reach Gemini. Are you online?');
    }

    if (res.statusCode == 429) {
      throw const LlmException('Gemini free quota reached. Try again later.',
          quotaExceeded: true);
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const LlmException('Gemini key was rejected. Please re-enter it.',
          unauthorized: true);
    }
    if (res.statusCode == 400 && res.body.contains('API_KEY_INVALID')) {
      throw const LlmException('Gemini key was rejected. Please re-enter it.',
          unauthorized: true);
    }
    if (res.statusCode == 404) {
      throw const LlmException(
          'The Gemini model is not available for your key. Update the app.');
    }
    if (res.statusCode != 200) {
      throw LlmException('Gemini error (${res.statusCode}). Try again shortly.');
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final candidates = body['candidates'] as List?;
    if (candidates == null || candidates.isEmpty) {
      final block = (body['promptFeedback'] as Map?)?['blockReason'];
      throw LlmException(block != null
          ? 'Gemini declined to answer this request.'
          : 'Gemini returned an empty answer.');
    }
    final parts =
        ((candidates.first as Map)['content'] as Map?)?['parts'] as List? ?? const [];
    final text = parts
        .whereType<Map>()
        .where((p) => p['thought'] != true) // skip reasoning summaries
        .map((p) => (p['text'] as String?) ?? '')
        .join()
        .trim();
    if (text.isEmpty) {
      throw const LlmException('Gemini returned an empty answer.');
    }
    return text;
  }
}
