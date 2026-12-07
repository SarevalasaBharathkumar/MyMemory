import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/ai_settings.dart';
import '../ai/orbi_agent.dart';
import '../data/app_database.dart';
import '../data/backup_service.dart';
import '../data/models.dart';
import '../data/notes_repository.dart';
import 'chat_store.dart';

/// Overridden in main() with the opened database.
final databaseProvider = Provider<AppDatabase>((ref) => throw UnimplementedError());

/// Overridden in main() with the loaded settings.
final aiSettingsProvider = Provider<AiSettings>((ref) => throw UnimplementedError());

class RepoVersion extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final repoVersionProvider =
    NotifierProvider<RepoVersion, int>(RepoVersion.new);

final repositoryProvider = Provider<NotesRepository>((ref) {
  return NotesRepository(ref.watch(databaseProvider),
      onChanged: () => ref.read(repoVersionProvider.notifier).bump());
});

final backupServiceProvider = Provider<BackupService>(
    (ref) => BackupService(ref.watch(repositoryProvider)));

/// Orbi's chat history (kept until cleared, or 30 minutes without activity).
final chatStoreProvider = Provider<ChatStore>((ref) {
  final store = ChatStore(ref.watch(repositoryProvider));
  ref.onDispose(store.dispose);
  return store;
});

final orbiProvider = Provider<OrbiAgent>((ref) =>
    OrbiAgent(ref.watch(repositoryProvider), ref.watch(aiSettingsProvider)));

/// null = all notes, '' = unfiled, otherwise a folder id.
class SelectedFolder extends Notifier<String?> {
  @override
  String? build() => NotesRepository.homeId;
  void select(String? v) => state = v;
}

final selectedFolderProvider =
    NotifierProvider<SelectedFolder, String?>(SelectedFolder.new);

class SearchQuery extends Notifier<String> {
  @override
  String build() => '';
  void set(String v) => state = v;
}

final searchQueryProvider =
    NotifierProvider<SearchQuery, String>(SearchQuery.new);

final foldersProvider = FutureProvider<List<Folder>>((ref) {
  ref.watch(repoVersionProvider);
  return ref.watch(repositoryProvider).folders();
});

final folderCountsProvider = FutureProvider<Map<String, int>>((ref) {
  ref.watch(repoVersionProvider);
  return ref.watch(repositoryProvider).noteCountsByFolder();
});

final notesProvider = FutureProvider<List<Note>>((ref) async {
  ref.watch(repoVersionProvider);
  final repo = ref.watch(repositoryProvider);
  final folder = ref.watch(selectedFolderProvider);
  final query = ref.watch(searchQueryProvider).trim();
  if (query.isNotEmpty) {
    final hits = await repo.search(query, limit: 50);
    return hits.map((h) => h.note).toList();
  }
  return repo.notes(folderId: folder);
});
