import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ai/orbi_agent.dart';
import '../data/notes_repository.dart';

class ChatSource {
  final String id;
  final String title;
  const ChatSource(this.id, this.title);

  Map<String, Object?> toJson() => {'id': id, 'title': title};
  factory ChatSource.fromJson(Map<String, dynamic> j) =>
      ChatSource(j['id'] as String, j['title'] as String? ?? '');
}

/// One chat bubble, in a form that can be saved and restored.
class ChatEntry {
  final bool fromUser;
  final String text;
  final bool needsAi; // show the "Connect AI" button
  final String action; // OrbiActionType name
  final String? noteId;
  final String? noteTitle;
  final List<ChatSource> sources;
  final String? providerLabel;

  /// For a delete confirmation: null while waiting, then 'deleted' or 'kept'.
  final String? resolution;

  const ChatEntry({
    required this.fromUser,
    required this.text,
    this.needsAi = false,
    this.action = 'none',
    this.noteId,
    this.noteTitle,
    this.sources = const [],
    this.providerLabel,
    this.resolution,
  });

  factory ChatEntry.user(String text) => ChatEntry(fromUser: true, text: text);

  factory ChatEntry.assistant(String text, {bool needsAi = false}) =>
      ChatEntry(fromUser: false, text: text, needsAi: needsAi);

  factory ChatEntry.fromReply(OrbiReply r) => ChatEntry(
        fromUser: false,
        text: r.text,
        action: r.action.name,
        noteId: r.note?.id,
        noteTitle: r.note?.title,
        sources: [for (final n in r.sources) ChatSource(n.id, n.title)],
        providerLabel: r.providerLabel,
      );

  ChatEntry withResolution(String value) => ChatEntry(
        fromUser: fromUser,
        text: text,
        needsAi: needsAi,
        action: action,
        noteId: noteId,
        noteTitle: noteTitle,
        sources: sources,
        providerLabel: providerLabel,
        resolution: value,
      );

  Map<String, Object?> toJson() => {
        'u': fromUser,
        't': text,
        'ai': needsAi,
        'a': action,
        'n': noteId,
        'nt': noteTitle,
        's': [for (final s in sources) s.toJson()],
        'p': providerLabel,
        'r': resolution,
      };

  factory ChatEntry.fromJson(Map<String, dynamic> j) => ChatEntry(
        fromUser: j['u'] as bool? ?? false,
        text: j['t'] as String? ?? '',
        needsAi: j['ai'] as bool? ?? false,
        action: j['a'] as String? ?? 'none',
        noteId: j['n'] as String?,
        noteTitle: j['nt'] as String?,
        sources: [
          for (final s in (j['s'] as List? ?? const []))
            ChatSource.fromJson(s as Map<String, dynamic>)
        ],
        providerLabel: j['p'] as String?,
        resolution: j['r'] as String?,
      );
}

/// Orbi's chat history. It is kept until the user clears it or until 30
/// minutes pass without any activity, and it survives closing the chat screen
/// and restarting the app.
class ChatStore extends ChangeNotifier {
  ChatStore(this._repo);

  static const _key = 'orbi_chat';
  static const idleLimit = Duration(minutes: 30);

  final NotesRepository _repo;
  List<ChatEntry> entries = const [];
  DateTime? _lastActivity;
  bool _loaded = false;
  Timer? _timer;

  Future<void> load() async {
    if (!_loaded) {
      _loaded = true;
      final raw = await _repo.getMeta(_key);
      if (raw != null && raw.isNotEmpty) {
        try {
          final m = jsonDecode(raw) as Map<String, dynamic>;
          _lastActivity = DateTime.fromMillisecondsSinceEpoch(m['ts'] as int);
          entries = [
            for (final e in (m['entries'] as List))
              ChatEntry.fromJson(e as Map<String, dynamic>)
          ];
        } catch (_) {
          entries = const [];
        }
      }
      _timer = Timer.periodic(const Duration(minutes: 1), (_) => expireIfIdle());
    }
    await expireIfIdle();
    notifyListeners();
  }

  /// Clears the chat when nothing has happened for [idleLimit].
  Future<void> expireIfIdle() async {
    final last = _lastActivity;
    if (entries.isNotEmpty &&
        last != null &&
        DateTime.now().difference(last) >= idleLimit) {
      await clear();
    }
  }

  Future<void> add(ChatEntry e) async {
    entries = [...entries, e];
    _lastActivity = DateTime.now();
    await _save();
    notifyListeners();
  }

  /// Marks a delete-confirmation bubble as answered.
  Future<void> resolve(int index, String resolution) async {
    if (index < 0 || index >= entries.length) return;
    final copy = [...entries];
    copy[index] = copy[index].withResolution(resolution);
    entries = copy;
    _lastActivity = DateTime.now();
    await _save();
    notifyListeners();
  }

  Future<void> clear() async {
    entries = const [];
    _lastActivity = null;
    await _repo.setMeta(_key, '');
    notifyListeners();
  }

  Future<void> _save() => _repo.setMeta(
        _key,
        jsonEncode({
          'ts': (_lastActivity ?? DateTime.now()).millisecondsSinceEpoch,
          'entries': [for (final e in entries) e.toJson()],
        }),
      );

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
