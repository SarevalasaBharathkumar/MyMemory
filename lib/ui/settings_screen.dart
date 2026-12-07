import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ai/ai_settings.dart';
import '../ai/builtin_provider.dart';
import '../ai/gemini_provider.dart';
import '../ai/llm_provider.dart';
import '../ai/openrouter.dart';
import '../state/providers.dart';
import 'common.dart';

/// Public privacy policy (also entered in the Play Console).
const kPrivacyPolicyUrl = 'https://mymemory-applink.vercel.app/privacy';

/// Google AI Studio keys are a single token of letters, digits, '_', '-' or '.'.
final _keyLike = RegExp(r'^[A-Za-z0-9_\-.]{30,100}$');

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 4));
  bool _isFreeTier = true;
  int _ddReset = 0;
  String? _hintFor; // provider whose card shows the "set this up first" message
  Timer? _hintTimer;
  final _anchors = <String, GlobalKey>{
    'builtin': GlobalKey(),
    'openrouter': GlobalKey(),
    'gemini': GlobalKey(),
  };
  final _geminiCtl = TextEditingController();
  bool _busy = false;
  bool _builtInChecked = false;
  bool _builtInReady = false;
  bool _builtInDownloadable = false;
  bool _waitingForGeminiKey = false;
  bool _checkingKey = false;
  bool _showSteps = false;
  String? _geminiError;
  String? _quotaText;
  int? _downloadPct;

  AiSettings get _ai => ref.read(aiSettingsProvider);

  bool get _showBuiltIn => _builtInReady || _builtInDownloadable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _geminiCtl.addListener(() => setState(() {}));
    _refreshBuiltIn();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _spin.dispose();
    _hintTimer?.cancel();
    _geminiCtl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from AI Studio: pick up a copied key automatically.
    if (state == AppLifecycleState.resumed && _waitingForGeminiKey) {
      _autoPasteGeminiKey();
    }
  }

  Future<void> _refreshBuiltIn() async {
    final ready = await BuiltInProvider().isAvailable();
    final dl = await BuiltInProvider.needsDownload();
    if (mounted) {
      setState(() {
        _builtInChecked = true;
        _builtInReady = ready;
        _builtInDownloadable = dl;
      });
    }
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      if (mounted) {
        snack(context,
            e.toString().replaceFirst('Exception: ', '').replaceFirst('Instance of ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------- OpenRouter

  Future<void> _connectOpenRouter() => _run(() async {
        final key = await OpenRouterAuth.signIn();
        await _ai.setOpenRouterKey(key);
        if (mounted) snack(context, 'OpenRouter connected');
        await _checkQuota();
      });

  Future<void> _checkQuota({bool manual = false}) async {
    if (manual) setState(() => _quotaText = 'Checking…');
    try {
      final info = await _ai.openRouter.keyInfo();
      final free = info['is_free_tier'] == true;
      if (mounted) {
        setState(() {
          _isFreeTier = free;
          _quotaText = null; // back to the plain "used today" line
        });
      }
      if (manual && mounted) snack(context, 'OpenRouter is working');
    } on LlmException catch (e) {
      if (e.unauthorized) await _ai.setOpenRouterKey(null);
      if (mounted) {
        setState(() => _quotaText = e.message);
        snack(context, e.message);
      }
    } catch (e) {
      final msg = 'Could not check quota: $e';
      if (mounted) {
        setState(() => _quotaText = msg);
        snack(context, msg);
      }
    }
  }

  bool _isConfigured(AiSettings ai, String id) {
    switch (id) {
      case 'builtin':
        return _builtInReady;
      case 'openrouter':
        return (ai.openRouterKey ?? '').isNotEmpty;
      case 'gemini':
        return (ai.geminiKey ?? '').isNotEmpty;
      default:
        return true; // automatic
    }
  }

  /// Picking a provider that isn't set up keeps the current choice, says so,
  /// and scrolls to that provider's card.
  void _pickProvider(AiSettings ai, String? v) {
    if (v == null) return;
    if (!_isConfigured(ai, v)) {
      setState(() {
        _ddReset++; // snap the field back to the current choice
        _hintFor = v;
      });
      _hintTimer?.cancel();
      _hintTimer = Timer(const Duration(seconds: 6), () {
        if (mounted) setState(() => _hintFor = null);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _anchors[v]?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOut,
              alignment: 0.05);
        }
      });
      return;
    }
    ai.setPreference(v);
  }

  static const _hintText = {
    'builtin': 'Download & enable it below to choose it.',
    'openrouter': 'Sign in with OpenRouter below to choose it.',
    'gemini': 'Add your Gemini key below to choose it.',
  };

  String _usageLine(AiSettings ai) => _isFreeTier
      ? 'Used today: ${ai.openRouterUsedToday} of about 50 questions'
      : 'Used today: ${ai.openRouterUsedToday} questions';

  // ----------------------------------------------------------------- Gemini

  Future<void> _openAiStudio() async {
    setState(() => _waitingForGeminiKey = true);
    await launchUrl(Uri.parse('https://aistudio.google.com/apikey'),
        mode: LaunchMode.inAppBrowserView);
  }

  Future<String?> _readClipboardKey() async {
    // Right after returning to the app the clipboard can be briefly
    // unavailable, so retry a few times.
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(Duration(milliseconds: i == 0 ? 350 : 300));
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
      if (text != null && _keyLike.hasMatch(text)) return text;
    }
    return null;
  }

  Future<void> _autoPasteGeminiKey() async {
    final key = await _readClipboardKey();
    if (key == null || !mounted) return;
    _waitingForGeminiKey = false;
    _geminiCtl.text = key;
    await _saveGeminiKey();
  }

  Future<void> _pasteButton() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (mounted) snack(context, 'Nothing to paste. Copy your key first.');
      return;
    }
    setState(() {
      _geminiError = null;
      _geminiCtl.text = text;
    });
  }

  /// Verifies the key with Google first, so a wrong key is never saved.
  Future<void> _saveGeminiKey() async {
    final k = _geminiCtl.text.trim();
    if (k.isEmpty) return;
    setState(() {
      _checkingKey = true;
      _geminiError = null;
    });
    try {
      final ok = await GeminiProvider.validateKey(k);
      if (!mounted) return;
      if (ok) {
        await _ai.setGeminiKey(k);
        if (!mounted) return;
        _geminiCtl.clear();
        snack(context, 'Gemini key saved');
      } else {
        setState(() => _geminiError =
            'Google rejected this key. Clear it and paste the right one.');
      }
    } on LlmException catch (e) {
      if (mounted) setState(() => _geminiError = e.message);
    } finally {
      if (mounted) setState(() => _checkingKey = false);
    }
  }

  String _mask(String key) => key.length <= 8
      ? '••••'
      : '${key.substring(0, 4)}••••••${key.substring(key.length - 4)}';

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final ai = ref.watch(aiSettingsProvider);

    // The preferred-provider list only offers providers that can work here.
    final prefs = <String, String>{
      'auto': 'Automatic (with fallback)',
      if (_showBuiltIn) 'builtin': 'On-device AI',
      'openrouter': 'OpenRouter',
      'gemini': 'Gemini',
    };
    final prefValue = prefs.containsKey(ai.preference) ? ai.preference : 'auto';
    if (MediaQuery.of(context).disableAnimations) {
      if (_spin.isAnimating) _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
    final orbiReady = (ai.openRouterKey ?? '').isNotEmpty ||
        (ai.geminiKey ?? '').isNotEmpty ||
        _builtInReady;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: ai,
        builder: (context, _) => Column(children: [
          Expanded(
            child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy) const LinearProgressIndicator(),
            _section(context, orbiReady ? 'Orbi AI is ready' : 'Unlock Orbi AI',
                Icons.auto_awesome,
                connected: orbiReady,
                badge: 'Ready', [
              Text(orbiReady
                  ? 'Orbi is connected. Choose which one to use, or leave it on Automatic.'
                  : 'Connect any one option below (all free) so Orbi can answer from your notes.'),
              const SizedBox(height: 8),
              Theme(
                // the selected row in the open menu uses the app indigo, not grey
                data: Theme.of(context).copyWith(focusColor: appAccentColor(context)),
                child: DropdownButtonFormField<String>(
                  key: ValueKey('$prefValue-$_ddReset-${prefs.length}'),
                  initialValue: prefValue,
                  dropdownColor: appCardColor(context),
                  decoration: const InputDecoration(
                      labelText: 'Preferred provider', border: OutlineInputBorder()),
                  items: [
                    for (final e in prefs.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Row(children: [
                          Expanded(child: Text(e.value)),
                          if (!_isConfigured(ai, e.key))
                            Text('Not set up',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(context).colorScheme.outline)),
                        ]),
                      ),
                  ],
                  onChanged: (v) => _pickProvider(ai, v),
                ),
              ),
            ]),
            if (_builtInChecked && _showBuiltIn) ...[
              const SizedBox(height: 12),
              _section(context, 'On-device AI', Icons.smartphone,
                  connected: _builtInReady,
                  notSetUp: !_builtInReady,
                  hint: _hintFor == 'builtin' ? _hintText['builtin'] : null,
                  badge: 'Ready',
                  anchor: _anchors['builtin'],
                  selected: ai.preference == 'builtin', [
                Text(_builtInReady
                    ? 'Runs on your phone, no account needed.'
                    : 'Your phone supports it but needs a one-time system download.'),
                if (_builtInDownloadable) ...[
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                              await BuiltInProvider.prepare(
                                  onProgress: (p) =>
                                      mounted ? setState(() => _downloadPct = p) : null);
                              await _refreshBuiltIn();
                            }),
                    child: Text(_downloadPct == null
                        ? 'Download & enable'
                        : 'Downloading $_downloadPct%'),
                  ),
                ],
              ]),
            ],
            const SizedBox(height: 12),
            _section(context, 'OpenRouter', Icons.bolt,
                connected: (ai.openRouterKey ?? '').isNotEmpty,
                notSetUp: (ai.openRouterKey ?? '').isEmpty,
                hint: _hintFor == 'openrouter' ? _hintText['openrouter'] : null,
                anchor: _anchors['openrouter'],
                selected: ai.preference == 'openrouter', [
              if ((ai.openRouterKey ?? '').isEmpty)
                const Text('One tap sign-in. Free models, about 50 questions per day.')
              else
                Text(_quotaText ?? _usageLine(ai)),
              const SizedBox(height: 8),
              if ((ai.openRouterKey ?? '').isEmpty)
                FilledButton.icon(
                    onPressed: _busy ? null : _connectOpenRouter,
                    icon: const Icon(Icons.link),
                    label: const Text('Sign in with OpenRouter'))
              else
                Wrap(spacing: 8, children: [
                  OutlinedButton(
                      onPressed: () => _checkQuota(manual: true),
                      child: const Text('Check quota')),
                  OutlinedButton(
                      onPressed: () => ai.setOpenRouterKey(null),
                      child: const Text('Disconnect')),
                ]),
            ]),
            const SizedBox(height: 12),
            _section(context, 'Gemini key (backup)', Icons.key,
                connected: (ai.geminiKey ?? '').isNotEmpty,
                notSetUp: (ai.geminiKey ?? '').isEmpty,
                hint: _hintFor == 'gemini' ? _hintText['gemini'] : null,
                anchor: _anchors['gemini'],
                selected: ai.preference == 'gemini', [
              if ((ai.geminiKey ?? '').isNotEmpty)
                Row(children: [
                  Expanded(child: Text('Key: ${_mask(ai.geminiKey!)}')),
                  IconButton(
                    tooltip: 'Delete key',
                    icon: const Icon(Icons.delete_outline),
                    color: Theme.of(context).colorScheme.primary,
                    onPressed: () => ai.setGeminiKey(null),
                  ),
                ])
              else ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _showSteps = !_showSteps),
                    icon: Icon(_showSteps ? Icons.expand_less : Icons.expand_more),
                    label: Text(_showSteps ? 'Hide steps' : 'Show steps'),
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: _showSteps
                      ? Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('1. Tap “Open Google AI Studio” and sign in.'),
                              Text('2. Tap “Create API key”, then copy it.'),
                              Text('3. Come back here. We paste and check it for you.'),
                            ],
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                FilledButton.icon(
                    onPressed: _openAiStudio,
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open Google AI Studio')),
                const SizedBox(height: 8),
                TextField(
                  controller: _geminiCtl,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Gemini API key',
                    border: const OutlineInputBorder(),
                    errorText: _geminiError,
                    errorMaxLines: 3,
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_geminiCtl.text.isNotEmpty)
                          IconButton(
                            tooltip: 'Clear',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() {
                              _geminiCtl.clear();
                              _geminiError = null;
                            }),
                          ),
                        IconButton(
                          tooltip: 'Paste',
                          icon: const Icon(Icons.content_paste),
                          onPressed: _pasteButton,
                        ),
                      ],
                    ),
                  ),
                  onSubmitted: (_) => _saveGeminiKey(),
                ),
                const SizedBox(height: 8),
                FilledButton.tonal(
                  onPressed: (_checkingKey || _geminiCtl.text.trim().isEmpty)
                      ? null
                      : _saveGeminiKey,
                  child: Text(_checkingKey ? 'Checking key…' : 'Check & save key'),
                ),
              ],
            ]),
          ],
        ),
          ),
          // Always at the bottom of the screen, not after the cards.
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Privacy: your notes stay on this phone and in your own Google Drive app folder. '
                    'When you ask Orbi, only your question and a few matching snippets are sent to the AI provider you chose.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    onPressed: () => launchUrl(Uri.parse(kPrivacyPolicyUrl),
                        mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Privacy policy'),
                  ),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  /// A settings card. When [connected], it gets a green border and a small
  /// status badge in the header instead of a separate status line.
  Widget _section(BuildContext context, String title, IconData icon,
      List<Widget> children,
      {bool connected = false,
      String badge = 'Connected',
      Key? anchor,
      bool notSetUp = false,
      String? hint,
      bool selected = false}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final green = dark ? const Color(0xFF6FD08C) : const Color(0xFF1E8E3E);
    final amber = dark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00);
    final cs = Theme.of(context).colorScheme;
    final card = Card(
      margin: selected ? EdgeInsets.zero : const EdgeInsets.all(4),
      elevation: 0,
      color: appCardColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: (connected && !selected)
            ? BorderSide(color: green.withValues(alpha: 0.8), width: 1.5)
            : BorderSide.none,
      ),
      child: Padding(
        // the gradient border adds 2dp, so keep the content aligned with other cards
        padding: EdgeInsets.all(selected ? 14 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, size: 20),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(title,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600))),
              if (connected)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: green.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.check_circle, size: 14, color: green),
                    const SizedBox(width: 4),
                    Text(badge,
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600, color: green)),
                  ]),
                ),
              if (!connected && notSetUp)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: amber.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.info_outline, size: 14, color: amber),
                    const SizedBox(width: 4),
                    Text('Not set up',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600, color: amber)),
                  ]),
                ),
            ]),
            if (hint != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: amber.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: amber.withValues(alpha: 0.7)),
                ),
                child: Row(children: [
                  Icon(Icons.info_outline, size: 18, color: amber),
                  const SizedBox(width: 8),
                  Expanded(child: Text(hint, style: TextStyle(color: amber))),
                ]),
              ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
    if (!selected) return KeyedSubtree(key: anchor, child: card);
    // The provider you picked gets a slowly rotating gradient border.
    return AnimatedBuilder(
      key: anchor,
      animation: _spin,
      builder: (context, child) => Container(
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: SweepGradient(
            transform: GradientRotation(_spin.value * 2 * math.pi),
            colors: [
              cs.primary,
              cs.tertiary,
              cs.secondary.withValues(alpha: 0.35),
              cs.primary,
            ],
          ),
        ),
        child: child,
      ),
      child: card,
    );
  }
}
