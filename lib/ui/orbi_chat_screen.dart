import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/llm_provider.dart';
import '../ai/orbi_agent.dart';
import '../state/chat_store.dart';
import '../state/providers.dart';
import 'common.dart';
import 'note_editor_screen.dart';
import 'settings_screen.dart';

class OrbiChatScreen extends ConsumerStatefulWidget {
  const OrbiChatScreen({super.key});

  @override
  ConsumerState<OrbiChatScreen> createState() => _OrbiChatScreenState();
}

class _OrbiChatScreenState extends ConsumerState<OrbiChatScreen> {
  static const _greeting =
      "Hi, I'm Orbi AI. Ask me anything about your notes, tell me to open a note, "
      "add to one, move one into a folder, create a folder, delete a note, "
      "or save a new one.";

  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _busy = false;

  ChatStore get _store => ref.read(chatStoreProvider);

  @override
  void initState() {
    super.initState();
    _store.load().then((_) => _scrollDown());
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureConsent());
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _ensureConsent() async {
    final repo = ref.read(repositoryProvider);
    if (await repo.getMeta('ai_consent') == '1') return;
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Before you ask Orbi'),
        content: const Text(
            'To answer, Orbi sends your question and a few matching snippets from your notes '
            'to the AI provider you connected (on-device AI, OpenRouter or Google Gemini). '
            'Free AI tiers may log or use prompts to improve their models, so avoid asking about '
            'highly sensitive notes. Your notes are otherwise stored only on this phone and in '
            'your private Google Drive app folder.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Not now')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('I understand')),
        ],
      ),
    );
    if (ok == true) {
      await repo.setMeta('ai_consent', '1');
    } else if (mounted) {
      Navigator.pop(context);
    }
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _openNoteById(String id) async {
    final note = await ref.read(repositoryProvider).getNote(id);
    if (note == null || note.deleted) {
      if (mounted) snack(context, 'That note no longer exists.');
      return;
    }
    if (!mounted) return;
    Navigator.push(
        context, MaterialPageRoute(builder: (_) => NoteEditorScreen(note: note)));
  }

  Future<void> _send() async {
    final q = _input.text.trim();
    if (q.isEmpty || _busy) return;
    _input.clear();
    final store = _store;
    final history = <ChatMessage>[
      for (final e in store.entries)
        if (!e.needsAi) ChatMessage(e.fromUser ? 'user' : 'assistant', e.text),
    ];
    await store.add(ChatEntry.user(q));
    setState(() => _busy = true);
    _scrollDown();

    try {
      final reply = await ref.read(orbiProvider).ask(q, history);
      await store.add(ChatEntry.fromReply(reply));
      _scrollDown();
      if (mounted && reply.action == OrbiActionType.openNote && reply.note != null) {
        await _openNoteById(reply.note!.id);
      }
    } on NoAiConnectedException {
      await store.add(ChatEntry.assistant(
          'Orbi needs an AI connection first. It only takes a minute.',
          needsAi: true));
    } on LlmException catch (e) {
      await store.add(ChatEntry.assistant(e.message,
          needsAi: e.unauthorized || e.quotaExceeded));
    } catch (e) {
      await store.add(ChatEntry.assistant('Sorry, something went wrong: $e'));
    } finally {
      if (mounted) setState(() => _busy = false);
      _scrollDown();
    }
  }

  Future<void> _answerDelete(int index, ChatEntry e, {required bool delete}) async {
    final store = _store;
    if (delete && e.noteId != null) {
      await ref.read(repositoryProvider).deleteNote(e.noteId!);
    }
    await store.resolve(index, delete ? 'deleted' : 'kept');
    final name = (e.noteTitle ?? '').trim().isEmpty ? 'the note' : '“${e.noteTitle}”';
    await store.add(ChatEntry.assistant(
        delete ? 'Deleted $name.' : 'Okay, I kept $name.'));
    _scrollDown();
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear this chat?'),
        content: const Text('Your notes are not affected.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) await _store.clear();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final store = ref.watch(chatStoreProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.auto_awesome, size: 20),
          SizedBox(width: 8),
          Text('Orbi AI'),
        ]),
        actions: [
          ListenableBuilder(
            listenable: store,
            builder: (context, _) => store.entries.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: 'Clear chat',
                    icon: const Icon(Icons.delete_sweep_outlined),
                    onPressed: _confirmClear,
                  ),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              final entries = store.entries;
              final count = entries.isEmpty ? 1 : entries.length + 1; // +1 header/greeting
              return ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(12),
                itemCount: count + (_busy ? 1 : 0),
                itemBuilder: (ctx, i) {
                  if (_busy && i == count) {
                    return const Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2)),
                      ),
                    );
                  }
                  if (i == 0) {
                    return entries.isEmpty
                        ? _Bubble(
                            entry: const ChatEntry(fromUser: false, text: _greeting),
                            onOpen: (_) {},
                            onConnect: () {},
                            onDelete: (_, {required delete}) {})
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Chats stay until you clear them, or after 30 minutes without activity.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(color: cs.outline),
                            ),
                          );
                  }
                  final index = i - 1;
                  return _Bubble(
                    entry: entries[index],
                    onOpen: _openNoteById,
                    onConnect: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => const SettingsScreen())),
                    onDelete: (e, {required delete}) =>
                        _answerDelete(index, e, delete: delete),
                  );
                },
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  autofocus: true,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: 'Ask Orbi about your notes…',
                    filled: true,
                    fillColor: cs.surfaceContainerHigh,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: BorderSide.none),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _busy ? null : _send,
                icon: const Icon(Icons.arrow_upward),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.entry,
    required this.onOpen,
    required this.onConnect,
    required this.onDelete,
  });

  final ChatEntry entry;
  final void Function(String noteId) onOpen;
  final VoidCallback onConnect;
  final void Function(ChatEntry entry, {required bool delete}) onDelete;

  String _title(String? t) => (t == null || t.trim().isEmpty) ? 'Untitled' : t;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final user = entry.fromUser;

    // A chip that opens the note Orbi just opened / created / changed / moved.
    String? chipLabel;
    if (entry.noteId != null) {
      switch (entry.action) {
        case 'createdNote':
        case 'addedToNote':
        case 'openNote':
        case 'movedNote':
          chipLabel = 'Open: ${_title(entry.noteTitle)}';
      }
    }
    final waitingForDelete =
        entry.action == 'confirmDelete' && entry.resolution == null;

    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.85),
        decoration: BoxDecoration(
          color: user ? cs.primaryContainer : appCardColor(context),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(entry.text),
            if (waitingForDelete) ...[
              const SizedBox(height: 10),
              Row(mainAxisSize: MainAxisSize.min, children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.error,
                    foregroundColor: cs.onError,
                  ),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Delete'),
                  onPressed: () => onDelete(entry, delete: true),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => onDelete(entry, delete: false),
                  child: const Text('Keep it'),
                ),
              ]),
            ],
            if (chipLabel != null) ...[
              const SizedBox(height: 8),
              ActionChip(
                avatar: const Icon(Icons.description_outlined, size: 18),
                label: Text(chipLabel, overflow: TextOverflow.ellipsis),
                onPressed: () => onOpen(entry.noteId!),
              ),
            ],
            if (entry.action == 'none' && entry.sources.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('From your notes', style: Theme.of(context).textTheme.labelSmall),
              Wrap(spacing: 6, children: [
                for (final s in entry.sources.take(3))
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(_title(s.title), overflow: TextOverflow.ellipsis),
                    onPressed: () => onOpen(s.id),
                  ),
              ]),
            ],
            if (entry.needsAi) ...[
              const SizedBox(height: 8),
              FilledButton.tonal(
                  onPressed: onConnect, child: const Text('Connect AI')),
            ],
            if (entry.providerLabel != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(entry.providerLabel!,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: cs.outline)),
              ),
          ],
        ),
      ),
    );
  }
}
