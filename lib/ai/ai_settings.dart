import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'builtin_provider.dart';
import 'gemini_provider.dart';
import 'llm_provider.dart';
import 'openrouter.dart';

/// Keys + provider preference, stored in the OS keystore.
class AiSettings extends ChangeNotifier {
  AiSettings() {
    openRouter = OpenRouterProvider(this);
    gemini = GeminiProvider(this);
    builtIn = BuiltInProvider();
  }

  static const _kOr = 'openrouter_key';
  static const _kGem = 'gemini_key';
  static const _kPref = 'ai_provider_pref'; // auto | builtin | openrouter | gemini
  static const _kUsage = 'or_usage'; // "YYYY-MM-DD:count" (UTC day)

  final _store = const FlutterSecureStorage();

  late final OpenRouterProvider openRouter;
  late final GeminiProvider gemini;
  late final BuiltInProvider builtIn;

  String? openRouterKey;
  String? geminiKey;
  String preference = 'auto';

  String _usageDay = '';
  int _usageCount = 0;

  String _today() => DateTime.now().toUtc().toIso8601String().substring(0, 10);

  /// Orbi questions answered through OpenRouter today (UTC day, like OpenRouter's
  /// own daily reset). Counted on this phone only.
  int get openRouterUsedToday => _usageDay == _today() ? _usageCount : 0;

  Future<void> bumpOpenRouterUsage() async {
    final today = _today();
    if (_usageDay != today) {
      _usageDay = today;
      _usageCount = 0;
    }
    _usageCount++;
    await _store.write(key: _kUsage, value: '$today:$_usageCount');
    notifyListeners();
  }

  Future<void> load() async {
    try {
      openRouterKey = await _store.read(key: _kOr);
      geminiKey = await _store.read(key: _kGem);
      preference = await _store.read(key: _kPref) ?? 'auto';
      final usage = (await _store.read(key: _kUsage) ?? '').split(':');
      if (usage.length == 2) {
        _usageDay = usage[0];
        _usageCount = int.tryParse(usage[1]) ?? 0;
      }
    } catch (_) {
      // The key store could not be decrypted (for example after a storage
      // library change or a restored backup). Never block the app on that:
      // start with nothing connected so the user can simply reconnect.
      openRouterKey = null;
      geminiKey = null;
      preference = 'auto';
      try {
        await _store.deleteAll();
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> setOpenRouterKey(String? key) async {
    openRouterKey = key;
    key == null
        ? await _store.delete(key: _kOr)
        : await _store.write(key: _kOr, value: key);
    notifyListeners();
  }

  Future<void> setGeminiKey(String? key) async {
    geminiKey = key?.trim();
    key == null
        ? await _store.delete(key: _kGem)
        : await _store.write(key: _kGem, value: key.trim());
    notifyListeners();
  }

  Future<void> setPreference(String p) async {
    preference = p;
    await _store.write(key: _kPref, value: p);
    notifyListeners();
  }

  /// Providers to try, in order. 'auto': OS AI first (if ready), then
  /// OpenRouter, then Gemini — so a 429 on one falls back to the next.
  Future<List<LlmProvider>> orderedProviders() async {
    final all = <LlmProvider>[builtIn, openRouter, gemini];
    final usable = <LlmProvider>[];
    for (final p in all) {
      if (await p.isAvailable()) usable.add(p);
    }
    if (preference != 'auto') {
      usable.sort((a, b) =>
          (a.id == preference ? 0 : 1).compareTo(b.id == preference ? 0 : 1));
    }
    return usable;
  }
}
