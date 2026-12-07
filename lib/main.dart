import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ai/ai_settings.dart';
import 'ai/builtin_provider.dart';
import 'app.dart';
import 'data/app_database.dart';
import 'data/notes_repository.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await AppDatabase.open();
  final repo = NotesRepository(db);
  await repo.ensureHomeFolder();
  await repo.reindexAllIfNeeded();
  final ai = AiSettings();
  await ai.load();
  await BuiltInProvider.initEngine();

  runApp(ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      aiSettingsProvider.overrideWithValue(ai),
    ],
    child: const MyMemoryApp(),
  ));
}
