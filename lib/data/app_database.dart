import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Opens the local SQLite database. Notes are split into chunks which are
/// indexed with FTS5 (falls back to LIKE search if the device SQLite has no
/// FTS5 support).
class AppDatabase {
  AppDatabase._(this.db, this.hasFts);

  final Database db;
  final bool hasFts;

  static Future<AppDatabase> open() async {
    final path = p.join(await getDatabasesPath(), 'mymemory.db');
    var fts = true;
    final db = await openDatabase(
      path,
      version: 2,
      onUpgrade: (db, oldV, newV) async {
        if (oldV < 2) {
          await db.execute(
              'ALTER TABLE folders ADD COLUMN views INTEGER NOT NULL DEFAULT 0');
        }
      },
      onCreate: (db, v) async {
        await db.execute('''
          CREATE TABLE folders(
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            views INTEGER NOT NULL DEFAULT 0,
            deleted INTEGER NOT NULL DEFAULT 0
          )''');
        await db.execute('''
          CREATE TABLE notes(
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            content TEXT NOT NULL,
            folder_id TEXT,
            pinned INTEGER NOT NULL DEFAULT 0,
            color INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )''');
        await db.execute('CREATE INDEX idx_notes_folder ON notes(folder_id)');
        await db.execute('''
          CREATE TABLE note_chunks(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            note_id TEXT NOT NULL,
            idx INTEGER NOT NULL,
            text TEXT NOT NULL
          )''');
        await db.execute('CREATE INDEX idx_chunks_note ON note_chunks(note_id)');
        await db.execute('CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT)');
        try {
          await db.execute(
              "CREATE VIRTUAL TABLE chunks_fts USING fts5(text, note_id UNINDEXED, tokenize='porter unicode61')");
        } catch (_) {
          fts = false;
        }
      },
      onOpen: (db) async {
        final r = await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE name='chunks_fts'");
        fts = r.isNotEmpty;
      },
    );
    return AppDatabase._(db, fts);
  }
}
