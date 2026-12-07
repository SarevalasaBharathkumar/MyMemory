import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'ai_settings.dart';
import 'llm_provider.dart';

const _callbackUrl = 'https://mymemory-applink.vercel.app/callback';

/// One-tap "Sign in with OpenRouter" using OAuth PKCE. OpenRouter redirects to
/// an https address we own; Android's verified App Link opens MyMemory directly
/// with the code, even if the app was suspended in the background.
class OpenRouterAuth {
  static String _randomVerifier() {
    final r = Random.secure();
    final bytes = List<int>.generate(48, (_) => r.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static Future<String> signIn() async {
    final verifier = _randomVerifier();
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');

    // Listen before opening the browser so the link can't be missed.
    final links = AppLinks();
    final codeCompleter = Completer<String>();
    final sub = links.uriLinkStream.listen((uri) {
      if (uri.path.startsWith('/callback')) {
        final code = uri.queryParameters['code'];
        if (code != null && code.isNotEmpty && !codeCompleter.isCompleted) {
          codeCompleter.complete(code);
        }
      }
    });

    try {
      final authUrl = Uri.https('openrouter.ai', '/auth', {
        'callback_url': _callbackUrl,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
      });
      final launched =
          await launchUrl(authUrl, mode: LaunchMode.inAppBrowserView);
      if (!launched) {
        throw const LlmException('Could not open the browser for OpenRouter.');
      }

      final String code;
      try {
        code = await codeCompleter.future.timeout(const Duration(minutes: 5));
      } on TimeoutException {
        throw const LlmException('OpenRouter sign-in timed out. Please try again.');
      }
      // Close the in-app browser tab if it is still showing.
      try {
        await closeInAppWebView();
      } catch (_) {}

      final res = await http
          .post(
            Uri.https('openrouter.ai', '/api/v1/auth/keys'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'code': code,
              'code_verifier': verifier,
              'code_challenge_method': 'S256',
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw LlmException('OpenRouter key exchange failed (${res.statusCode}).');
      }
      final key = (jsonDecode(res.body) as Map)['key'] as String?;
      if (key == null || key.isEmpty) {
        throw const LlmException('OpenRouter returned no key.');
      }
      return key;
    } finally {
      await sub.cancel();
    }
  }
}

class OpenRouterProvider implements LlmProvider {
  OpenRouterProvider(this._settings);
  final AiSettings _settings;

  /// `openrouter/free` routes to whichever free model is available.
  static const model = 'openrouter/free';

  @override
  String get id => 'openrouter';
  @override
  String get label => 'OpenRouter (free)';

  @override
  Future<bool> isAvailable() async => (_settings.openRouterKey ?? '').isNotEmpty;

  Map<String, String> get _headers => {
        'Authorization': 'Bearer ${_settings.openRouterKey}',
        'Content-Type': 'application/json',
        'X-Title': 'MyMemory Ask Your Notes',
      };

  /// GET /api/v1/key — validates the key and returns credit info when present.
  /// Throws [LlmException] with `unauthorized` if the key was revoked.
  Future<Map<String, dynamic>> keyInfo() async {
    final res = await http
        .get(Uri.https('openrouter.ai', '/api/v1/key'), headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const LlmException('OpenRouter key was rejected. Please reconnect.',
          unauthorized: true);
    }
    if (res.statusCode != 200) {
      throw LlmException('Could not check OpenRouter quota (${res.statusCode}).');
    }
    return ((jsonDecode(res.body) as Map)['data'] as Map).cast<String, dynamic>();
  }

  @override
  Future<String> complete({
    required String system,
    required List<ChatMessage> messages,
  }) async {
    final res = await http
        .post(
          Uri.https('openrouter.ai', '/api/v1/chat/completions'),
          headers: _headers,
          body: jsonEncode({
            'model': model,
            'messages': [
              {'role': 'system', 'content': system},
              for (final m in messages) {'role': m.role, 'content': m.content},
            ],
          }),
        )
        .timeout(const Duration(seconds: 90));

    if (res.statusCode == 429) {
      throw const LlmException(
          'OpenRouter free limit reached for today. It resets at midnight UTC.',
          quotaExceeded: true);
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const LlmException('OpenRouter key was rejected. Please reconnect.',
          unauthorized: true);
    }
    if (res.statusCode != 200) {
      throw LlmException('OpenRouter error (${res.statusCode}).');
    }
    final body = jsonDecode(res.body) as Map;
    final choices = body['choices'] as List?;
    final text = choices == null || choices.isEmpty
        ? null
        : ((choices.first as Map)['message'] as Map?)?['content'] as String?;
    if (text == null || text.trim().isEmpty) {
      throw const LlmException('OpenRouter returned an empty answer.');
    }
    await _settings.bumpOpenRouterUsage();
    return text.trim();
  }
}
