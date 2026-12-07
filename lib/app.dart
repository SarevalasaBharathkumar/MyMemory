import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' show AppFlowyEditorLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'state/providers.dart';
import 'ui/home_screen.dart';
import 'ui/splash_gate.dart';

class MyMemoryApp extends ConsumerStatefulWidget {
  const MyMemoryApp({super.key});

  @override
  ConsumerState<MyMemoryApp> createState() => _MyMemoryAppState();
}

class _MyMemoryAppState extends ConsumerState<MyMemoryApp>
    with WidgetsBindingObserver {
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Restore Google session, then pull/push once at startup.
    Future(() async {
      final backup = ref.read(backupServiceProvider);
      await backup.init().catchError((_) {});
      _syncQuietly();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncQuietly();
    if (state == AppLifecycleState.paused) _syncQuietly();
  }

  Future<void> _syncQuietly() async {
    final backup = ref.read(backupServiceProvider);
    if (!backup.signedIn) return;
    try {
      await backup.syncNow();
    } catch (_) {
      // Offline or auth expired: local notes are unaffected; retry next time.
    }
  }

  static const _seed = Color(0xFF5B5BD6);

  /// One colour family (the indigo seed). Every top bar uses the same opaque
  /// tint, so the app bars never differ from page to page.
  ThemeData _theme(Brightness brightness) {
    final scheme =
        ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
    final barColor = Color.alphaBlend(
        scheme.primaryContainer.withValues(alpha: 0.55), scheme.surface);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      appBarTheme: AppBarTheme(
        backgroundColor: barColor,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: false,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(20))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Debounced auto-backup after edits.
    ref.listen<int>(repoVersionProvider, (_, _) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 20), _syncQuietly);
    });

    return MaterialApp(
      title: 'MyMemory Ask Your Notes',
      debugShowCheckedModeBanner: false,
      // The rich-text editor needs its own localizations to be registered.
      localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
      supportedLocales: AppFlowyEditorLocalizations.delegate.supportedLocales,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: const SplashGate(child: HomeScreen()),
    );
  }
}
