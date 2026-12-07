import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'app_database.dart';
import 'models.dart';
import 'note_text.dart';

const _stopwords = {
  'the', 'and', 'for', 'are', 'was', 'what', 'when', 'where', 'who', 'how',
  'why', 'which', 'with', 'about', 'from', 'that', 'this', 'have', 'has',
  'did', 'does', 'you', 'your', 'can', 'could', 'would', 'should', 'please',
  'show', 'open', 'find', 'note', 'notes', 'my', 'me', 'tell', 'give', 'any',
  'all', 'is', 'in', 'on', 'of', 'to', 'a', 'an', 'it', 'do', 'i',
};

/// All local persistence: notes, folders, chunk indexing and search.
class NotesRepository {
  NotesRepository(this._adb, {this.onChanged});

  final AppDatabase _adb;
  final void Function()? onChanged;
  final _uuid = const Uuid();

  /// The default folder every note lives in unless it is moved elsewhere.
  static const homeId = 'home';

  Database get _db => _adb.db;
  int _now() => DateTime.now().millisecondsSinceEpoch;
  void _changed() => onChanged?.call();

  // ---------------------------------------------------------------- folders

  Future<List<Folder>> folders() async {
    final rows = await _db.query('folders',
        where: 'deleted = 0',
        orderBy: "(id = 'home') DESC, views DESC, name COLLATE NOCASE");
    return rows.map(Folder.fromMap).toList();
  }

  Future<Folder> createFolder(String name) async {
    final now = _now();
    final f = Folder(
        id: _uuid.v4(), name: name.trim(), createdAt: now, updatedAt: now);
    await _db.insert('folders', f.toMap());
    _changed();
    return f;
  }

  Future<void> renameFolder(String id, String name) async {
    if (id == homeId) return;
    await _db.update('folders', {'name': name.trim(), 'updated_at': _now()},
        where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  /// Deleting a folder never deletes its notes; they become unfiled.
  Future<void> deleteFolder(String id) async {
    if (id == homeId) return;
    final now = _now();
    await _db.transaction((txn) async {
      await txn.update('notes', {'folder_id': homeId, 'updated_at': now},
          where: 'folder_id = ?', whereArgs: [id]);
      await txn.update('folders', {'deleted': 1, 'updated_at': now},
          where: 'id = ?', whereArgs: [id]);
    });
    _changed();
  }

  Future<Folder?> findFolderByName(String name) async {
    final rows = await _db.query('folders',
        where: 'deleted = 0 AND name = ? COLLATE NOCASE',
        whereArgs: [name.trim()]);
    return rows.isEmpty ? null : Folder.fromMap(rows.first);
  }

  /// Creates the Home folder if needed, merges any older duplicate "Home"
  /// folder into it, and moves loose notes (no folder) into Home.
  Future<void> ensureHomeFolder() async {
    final now = _now();
    final existing =
        await _db.query('folders', where: 'id = ?', whereArgs: [homeId]);
    if (existing.isEmpty) {
      await _db.insert('folders', {
        'id': homeId,
        'name': 'Home',
        'created_at': now,
        'updated_at': now,
        'deleted': 0,
      });
    } else if ((existing.first['deleted'] as int? ?? 0) == 1) {
      await _db.update('folders', {'deleted': 0, 'updated_at': now},
          where: 'id = ?', whereArgs: [homeId]);
    }
    final dups = await _db.query('folders',
        where: 'deleted = 0 AND id != ? AND name = ? COLLATE NOCASE',
        whereArgs: [homeId, 'Home']);
    for (final d in dups) {
      await _db.update('notes', {'folder_id': homeId, 'updated_at': now},
          where: 'folder_id = ?', whereArgs: [d['id']]);
      await _db.update('folders', {'deleted': 1, 'updated_at': now},
          where: 'id = ?', whereArgs: [d['id']]);
    }
    await _db.update('notes', {'folder_id': homeId, 'updated_at': now},
        where: 'folder_id IS NULL AND deleted = 0');
  }

  /// Re-indexes every note once after the indexed text format changes.
  Future<void> reindexAllIfNeeded() async {
    const version = '2'; // 2: checklist items spelled "[checked]" / "[unchecked]"
    if (await getMeta('index_version') == version) return;
    final rows = await _db.query('notes', where: 'deleted = 0');
    await _db.transaction((txn) async {
      for (final r in rows) {
        await _reindex(txn, Note.fromMap(r));
      }
    });
    await setMeta('index_version', version);
  }

  /// Counts a folder open (local only) so the sidebar can order by most viewed.
  Future<void> recordFolderView(String id) => _db.rawUpdate(
      'UPDATE folders SET views = views + 1 WHERE id = ?', [id]);

  Future<Map<String, int>> noteCountsByFolder() async {
    final rows = await _db.rawQuery(
        "SELECT COALESCE(folder_id, 'home') AS f, COUNT(*) AS c FROM notes WHERE deleted = 0 GROUP BY f");
    return {for (final r in rows) r['f'] as String: r['c'] as int};
  }

  // ------------------------------------------------------------------ notes

  /// [folderId]: null = all notes, '' = unfiled only, otherwise that folder.
  Future<List<Note>> notes({String? folderId}) async {
    String where = 'deleted = 0';
    final args = <Object?>[];
    if (folderId == '') {
      where += ' AND folder_id IS NULL';
    } else if (folderId == homeId) {
      where += ' AND (folder_id = ? OR folder_id IS NULL)';
      args.add(homeId);
    } else if (folderId != null) {
      where += ' AND folder_id = ?';
      args.add(folderId);
    }
    final rows = await _db.query('notes',
        where: where,
        whereArgs: args,
        orderBy: 'pinned DESC, updated_at DESC');
    return rows.map(Note.fromMap).toList();
  }

  Future<Note?> getNote(String id) async {
    final rows = await _db.query('notes', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Note.fromMap(rows.first);
  }

  Note newNote({String? folderId, String title = '', String content = ''}) {
    final now = _now();
    return Note(
        id: _uuid.v4(),
        title: title,
        content: content,
        folderId: folderId ?? homeId,
        createdAt: now,
        updatedAt: now);
  }

  /// Insert or update a note and re-index its chunks.
  Future<Note> save(Note note, {bool touch = true}) async {
    final n = touch ? note.copyWith(updatedAt: _now()) : note;
    await _db.transaction((txn) async {
      await txn.insert('notes', n.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
      await _reindex(txn, n);
    });
    _changed();
    return n;
  }

  Future<void> deleteNote(String id) async {
    final n = await getNote(id);
    if (n == null) return;
    await save(n.copyWith(deleted: true));
  }

  Future<void> moveNote(String id, String? folderId) async {
    final n = await getNote(id);
    if (n == null) return;
    await save(n.copyWith(folderId: folderId));
  }

  Future<void> setPinned(String id, bool pinned) async {
    final n = await getNote(id);
    if (n == null) return;
    await save(n.copyWith(pinned: pinned));
  }

  // --------------------------------------------------------------- indexing

  static List<String> chunkText(String title, String content,
      {int maxLen = 600}) {
    final text = '${title.trim()}\n${content.trim()}'.trim();
    if (text.isEmpty) return const [];
    final chunks = <String>[];
    var buf = StringBuffer();
    void flush() {
      final s = buf.toString().trim();
      if (s.isNotEmpty) chunks.add(s);
      buf = StringBuffer();
    }

    for (final para in text.split(RegExp(r'\n+'))) {
      var rest = para.trim();
      while (rest.length > maxLen) {
        if (buf.isNotEmpty) flush();
        var cut = rest.lastIndexOf(' ', maxLen);
        if (cut < maxLen ~/ 2) cut = maxLen;
        chunks.add(rest.substring(0, cut).trim());
        rest = rest.substring(cut).trim();
      }
      if (rest.isEmpty) continue;
      if (buf.length + rest.length + 1 > maxLen) flush();
      if (buf.isNotEmpty) buf.write('\n');
      buf.write(rest);
    }
    flush();
    return chunks;
  }

  Future<void> _reindex(DatabaseExecutor txn, Note n) async {
    await txn.delete('note_chunks', where: 'note_id = ?', whereArgs: [n.id]);
    if (_adb.hasFts) {
      await txn.delete('chunks_fts', where: 'note_id = ?', whereArgs: [n.id]);
    }
    if (n.deleted) return;
    final chunks = chunkText(n.title, NoteText.plain(n.content));
    for (var i = 0; i < chunks.length; i++) {
      await txn.insert(
          'note_chunks', {'note_id': n.id, 'idx': i, 'text': chunks[i]});
      if (_adb.hasFts) {
        await txn.insert(
            'chunks_fts', {'text': chunks[i], 'note_id': n.id});
      }
    }
  }

  // ----------------------------------------------------------------- search

  static List<String> tokens(String query) => RegExp(r'[\p{L}\p{N}]+',
          unicode: true)
      .allMatches(query.toLowerCase())
      .map((m) => m.group(0)!)
      .where((t) => t.length > 1 && !_stopwords.contains(t))
      .toSet()
      .toList();

  /// Crude stemming for matching word forms: "groceries" and "grocery" both
  /// become "grocer", "fruits" becomes "fruit". The result is used as a prefix.
  static String stem(String t) {
    if (t.length <= 4) return t;
    final keep = t.length - (t.length >= 8 ? 3 : 2);
    return t.substring(0, keep < 4 ? 4 : keep);
  }

  /// Returns the best chunk per note, ranked. Used by the search bar and as
  /// retrieval for Orbi AI. [folderId] has the same meaning as in [notes].
  Future<List<SearchHit>> search(String query,
      {int limit = 5, String? folderId}) async {
    final toks = tokens(query).map(stem).toSet().toList();
    if (toks.isEmpty) return const [];

    final rows = <Map<String, Object?>>[];
    if (_adb.hasFts) {
      final match = toks.map((t) => '"$t"*').join(' OR ');
      try {
        rows.addAll(await _db.rawQuery(
            'SELECT note_id, text FROM chunks_fts WHERE chunks_fts MATCH ? '
            'ORDER BY bm25(chunks_fts) LIMIT 60',
            [match]));
      } catch (_) {
        // malformed query: fall through to LIKE
      }
    }
    if (rows.isEmpty) {
      final where = toks.map((_) => 'text LIKE ?').join(' OR ');
      rows.addAll(await _db.rawQuery(
          'SELECT note_id, text FROM note_chunks WHERE $where LIMIT 60',
          toks.map((t) => '%$t%').toList()));
    }

    final bestChunk = <String, String>{};
    final order = <String>[];
    for (final r in rows) {
      final id = r['note_id'] as String;
      if (!bestChunk.containsKey(id)) {
        bestChunk[id] = r['text'] as String;
        order.add(id);
      }
    }

    final hits = <SearchHit>[];
    for (final id in order) {
      final note = await getNote(id);
      if (note == null || note.deleted) continue;
      if (folderId == '' && note.folderId != null) continue;
      if (folderId != null && folderId != '' && note.folderId != folderId) {
        continue;
      }
      hits.add(SearchHit(note, bestChunk[id]!));
      if (hits.length >= limit) break;
    }
    return hits;
  }

  /// The most recently edited notes, as search hits (snippet = start of the
  /// note). Gives Orbi something to reason over when keyword search finds
  /// little, e.g. "what fruits did I buy" against a note that only lists
  /// "papaya, guava".
  Future<List<SearchHit>> recentNotes(
      {int limit = 8, Set<String> exclude = const {}}) async {
    if (limit <= 0) return const [];
    final rows = await _db.query('notes',
        where: 'deleted = 0',
        orderBy: 'updated_at DESC',
        limit: limit + exclude.length);
    final out = <SearchHit>[];
    for (final r in rows) {
      final n = Note.fromMap(r);
      if (exclude.contains(n.id)) continue;
      final text = NoteText.plain(n.content).trim();
      final snippet = text.length > 600 ? text.substring(0, 600) : text;
      out.add(SearchHit(n, snippet));
      if (out.length >= limit) break;
    }
    return out;
  }

  // ------------------------------------------------------------- sync state

  Future<String?> getMeta(String key) async {
    final r = await _db.query('meta', where: 'key = ?', whereArgs: [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  Future<void> setMeta(String key, String value) => _db.insert(
      'meta', {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace);

  /// Every note/folder row including tombstones (for backup).
  Future<List<Note>> allNotesRaw() async =>
      (await _db.query('notes')).map(Note.fromMap).toList();

  Future<List<Folder>> allFoldersRaw() async =>
      (await _db.query('folders')).map(Folder.fromMap).toList();

  /// Merge a remote folder; newer `updatedAt` wins.
  Future<bool> mergeFolder(Folder remote) async {
    final rows =
        await _db.query('folders', where: 'id = ?', whereArgs: [remote.id]);
    if (rows.isNotEmpty &&
        Folder.fromMap(rows.first).updatedAt >= remote.updatedAt) {
      return false;
    }
    if (rows.isEmpty) {
      await _db.insert('folders', remote.toMap());
    } else {
      // update (not replace) so the local view counter is kept
      await _db.update('folders', remote.toMap(),
          where: 'id = ?', whereArgs: [remote.id]);
    }
    return true;
  }

  /// Merge a remote note; newer `updatedAt` wins.
  Future<bool> mergeNote(Note remote) async {
    final local = await getNote(remote.id);
    if (local != null && local.updatedAt >= remote.updatedAt) return false;
    await save(remote, touch: false);
    return true;
  }

  void notifyChanged() => _changed();
}
