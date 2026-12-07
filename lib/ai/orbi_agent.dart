import 'dart:convert';

import '../data/models.dart';
import '../data/note_edit.dart';
import '../data/notes_repository.dart';
import 'ai_settings.dart';
import 'llm_provider.dart';

enum OrbiActionType {
  none,
  openNote,
  createdNote,
  addedToNote,
  movedNote,
  createdFolder,

  /// Orbi asks the user to confirm deleting [OrbiReply.note]; nothing is
  /// deleted until the user taps the button in the chat.
  confirmDelete,
}

class OrbiReply {
  final String text;
  final OrbiActionType action;
  final Note? note; // note opened / created / changed / moved / to delete
  final Folder? folder; // destination folder when moved/created into one
  final List<Note> sources;
  final String? providerLabel;
  const OrbiReply(
    this.text, {
    this.action = OrbiActionType.none,
    this.note,
    this.folder,
    this.sources = const [],
    this.providerLabel,
  });
}

class NoAiConnectedException implements Exception {
  const NoAiConnectedException();
  @override
  String toString() => 'No AI is connected yet.';
}

/// Orbi AI: retrieves the best matching local note chunks, asks the LLM for a
/// grounded answer or a structured action, and carries the action out.
class OrbiAgent {
  OrbiAgent(this._repo, this._ai);
  final NotesRepository _repo;
  final AiSettings _ai;

  static const _system = '''
You are Orbi AI, the assistant inside the MyMemory notes app. You help the user find, understand and organise their own notes.

You are given NOTES (snippets from the user's notes, each with a ref like N1) and FOLDERS (the user's folder names).
Answer ONLY from the NOTES. If they do not contain the answer, say you could not find it in the notes. Never invent note content.
You may use common knowledge to understand what a note means. For example, a grocery list containing papaya and guava answers a question about fruits, because those are fruits.

Reply with ONE JSON object and nothing else, using this shape:
{"action": "answer" | "open_note" | "create_note" | "add_to_note" | "move_note" | "create_folder" | "delete_note",
 "reply": "short message to the user",
 "note": "N1",          // open_note / add_to_note / move_note / delete_note: the ref of the note
 "title": "",           // create_note
 "content": "",         // create_note: the note text; add_to_note: ONLY the new text to add
 "format": "text",      // create_note / add_to_note: "text" | "bullets" | "numbered" | "checklist"
 "folder": "",          // move_note / create_folder (required): folder name; create_note: ONLY if the user named a folder
 "sources": ["N1"]      // answer: refs of ONLY the notes you actually used; [] if none
}
Rules:
- Use "open_note" when the user asks to open/show/go to a note. Pick the best matching ref.
- Use "move_note" when the user asks to move/put a note into a folder.
- Use "create_note" only when the user explicitly asks you to write or save a NEW note. Leave "folder" empty unless the user named a folder; the note is then saved in Home.
- Use "add_to_note" when the user asks to add, append or put something into an EXISTING note. Set "note" to that note's ref and "content" to only the new text. NEVER create a new note for this.
- Use "delete_note" when the user asks to delete or remove a note. Set "note" to its ref. The app asks the user to confirm, so never say the note is already deleted.
- Use "create_folder" when the user asks to create, make or add a new folder. Put its name in "folder".
- Lists: when the user asks for a list, set "format" to "checklist" for to-do, shopping or grocery items, "bullets" for other lists, or "numbered" for steps in order; otherwise "text". Put ONE ITEM PER LINE in "content" without bullet characters or numbers.
- Otherwise use "answer".
- In a checklist, "[checked]" means the item is ticked: selected, bought, done or completed. "[unchecked]" means it is not ticked yet. When asked which items are selected, bought or done, list ONLY the [checked] ones. When asked which are not selected, not bought or still to do, list ONLY the [unchecked] ones.
- In "sources", never list a note you did not use for the answer.''';

  Future<OrbiReply> ask(String question, List<ChatMessage> history) async {
    final providers = await _ai.orderedProviders();
    if (providers.isEmpty) throw const NoAiConnectedException();

    final matches = await _repo.search(question, limit: 5);
    // Few keyword matches: also give Orbi the most recent notes, so it can work
    // out answers the exact words don't reveal ("fruits" vs "papaya, guava").
    final extra = matches.length >= 3
        ? const <SearchHit>[]
        : await _repo.recentNotes(
            limit: 8 - matches.length,
            exclude: {for (final h in matches) h.note.id});
    final hits = [...matches, ...extra];
    final folders = await _repo.folders();
    final folderNames = {for (final f in folders) f.id: f.name};

    final refs = <String, Note>{};
    final ctx = StringBuffer('NOTES:\n');
    if (hits.isEmpty) ctx.writeln('(no matching notes found)');
    for (var i = 0; i < hits.length; i++) {
      final ref = 'N${i + 1}';
      final n = hits[i].note;
      refs[ref] = n;
      final folder = n.folderId == null ? 'Home' : (folderNames[n.folderId] ?? 'Home');
      final snippet = hits[i].snippet.length > 700
          ? hits[i].snippet.substring(0, 700)
          : hits[i].snippet;
      ctx.writeln('[$ref] title="${n.title.isEmpty ? 'Untitled' : n.title}" folder="$folder"');
      ctx.writeln(snippet);
      ctx.writeln();
    }
    ctx.writeln('FOLDERS: ${folders.isEmpty ? '(none)' : folders.map((f) => f.name).join(', ')}');

    final recent = history.length > 6 ? history.sublist(history.length - 6) : history;
    final messages = [
      ...recent,
      ChatMessage('user', '$ctx\nUSER REQUEST: $question'),
    ];

    LlmException? lastError;
    for (final p in providers) {
      try {
        final raw = await p.complete(system: _system, messages: messages);
        return await _interpret(raw, refs, p.label);
      } on LlmException catch (e) {
        lastError = e;
        if (e.quotaExceeded || e.unauthorized) continue; // try next provider
        rethrow;
      }
    }
    throw lastError ?? const LlmException('No AI provider could answer.');
  }

  Map<String, dynamic>? _extractJson(String raw) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final v = jsonDecode(raw.substring(start, end + 1));
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  Future<Folder> _folderByName(String name) async =>
      await _repo.findFolderByName(name) ?? await _repo.createFolder(name);

  static String _label(Note n) => n.title.trim().isEmpty ? 'your note' : '“${n.title}”';

  Future<OrbiReply> _interpret(
      String raw, Map<String, Note> refs, String providerLabel) async {
    final j = _extractJson(raw);
    if (j == null) {
      // Model ignored the format: show its text, with no citations.
      return OrbiReply(raw, providerLabel: providerLabel);
    }
    // Only the notes the model says it actually used are shown as sources.
    final sources = <Note>{
      for (final r in (j['sources'] as List? ?? const []))
        if (refs[r.toString().trim().toUpperCase()] != null)
          refs[r.toString().trim().toUpperCase()]!,
    }.toList();
    final reply = (j['reply'] as String?)?.trim();
    final action = (j['action'] as String?)?.trim();
    final note = refs[(j['note'] as String?)?.trim().toUpperCase()];
    final text = (reply == null || reply.isEmpty) ? 'Done.' : reply;

    switch (action) {
      case 'open_note':
        if (note != null) {
          return OrbiReply(text,
              action: OrbiActionType.openNote,
              note: note,
              sources: sources,
              providerLabel: providerLabel);
        }
        return OrbiReply(
            reply == null ? "I couldn't find a matching note to open." : text,
            sources: sources,
            providerLabel: providerLabel);

      case 'move_note':
        final fname = (j['folder'] as String?)?.trim() ?? '';
        if (note != null && fname.isNotEmpty) {
          final folder = await _folderByName(fname);
          await _repo.moveNote(note.id, folder.id);
          return OrbiReply('Moved ${_label(note)} to ${folder.name}.',
              action: OrbiActionType.movedNote,
              note: note,
              folder: folder,
              sources: sources,
              providerLabel: providerLabel);
        }
        return OrbiReply("I couldn't tell which note or folder you meant.",
            sources: sources, providerLabel: providerLabel);

      case 'create_folder':
        final name = (j['folder'] as String?)?.trim() ?? '';
        if (name.isEmpty) {
          return OrbiReply('What should the new folder be called?',
              providerLabel: providerLabel);
        }
        final existing = await _repo.findFolderByName(name);
        if (existing != null) {
          return OrbiReply('You already have a folder called “${existing.name}”.',
              providerLabel: providerLabel);
        }
        final created = await _repo.createFolder(name);
        return OrbiReply('Created the folder “${created.name}”.',
            action: OrbiActionType.createdFolder,
            folder: created,
            providerLabel: providerLabel);

      case 'create_note':
        final content = (j['content'] as String?)?.trim() ?? '';
        final title = (j['title'] as String?)?.trim() ?? '';
        if (title.isEmpty && content.isEmpty) {
          return OrbiReply(text, sources: sources, providerLabel: providerLabel);
        }
        final fname = (j['folder'] as String?)?.trim() ?? '';
        final folder = fname.isEmpty ? null : await _folderByName(fname);
        final format = NoteEditing.parseFormat(j['format'] as String?);
        final saved = await _repo.save(_repo.newNote(
            folderId: folder?.id,
            title: title,
            content: NoteEditing.build(content, format)));
        // Deterministic confirmation: say exactly where it went (Home by default).
        return OrbiReply('Saved ${_label(saved)} in ${folder?.name ?? 'Home'}.',
            action: OrbiActionType.createdNote,
            note: saved,
            folder: folder,
            sources: sources,
            providerLabel: providerLabel);

      case 'add_to_note':
        final addition = (j['content'] as String?)?.trim() ?? '';
        if (note == null || addition.isEmpty) {
          return OrbiReply(
              "I couldn't tell which note to add to, or what to add. Try naming the note.",
              providerLabel: providerLabel);
        }
        final format = NoteEditing.parseFormat(j['format'] as String?);
        final current = await _repo.getNote(note.id) ?? note;
        final updated = await _repo.save(current.copyWith(
            content: NoteEditing.append(current.content, addition, format)));
        return OrbiReply('Added to ${_label(updated)}.',
            action: OrbiActionType.addedToNote,
            note: updated,
            sources: sources,
            providerLabel: providerLabel);

      case 'delete_note':
        if (note == null) {
          return OrbiReply("I couldn't tell which note you want to delete.",
              providerLabel: providerLabel);
        }
        // Never deletes by itself: the chat shows Delete / Keep buttons.
        return OrbiReply('Delete ${_label(note)}? This can’t be undone.',
            action: OrbiActionType.confirmDelete,
            note: note,
            providerLabel: providerLabel);

      default:
        return OrbiReply(text, sources: sources, providerLabel: providerLabel);
    }
  }
}
