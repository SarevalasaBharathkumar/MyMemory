import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../data/models.dart';
import '../data/note_text.dart';
import '../data/notes_repository.dart';
import '../state/providers.dart';
import 'common.dart';
import 'note_editor_screen.dart';
import 'orbi_chat_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _searching = false;
  final _searchCtl = TextEditingController();

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  void _openNote(Note note, {bool isNew = false}) {
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => NoteEditorScreen(note: note, isNew: isNew)));
  }

  void _newNote() {
    final sel = ref.read(selectedFolderProvider);
    final note = ref.read(repositoryProvider).newNote(folderId: sel);
    _openNote(note, isNew: true);
  }

  void _openOrbi() {
    Navigator.push(
      context,
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => const OrbiChatScreen(),
        transitionsBuilder: (_, anim, _, child) {
          final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.12), end: Offset.zero)
                  .animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  void _stopSearch() {
    setState(() => _searching = false);
    _searchCtl.clear();
    ref.read(searchQueryProvider.notifier).set('');
  }

  @override
  Widget build(BuildContext context) {
    final notes = ref.watch(notesProvider);
    final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
    final query = ref.watch(searchQueryProvider);

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchCtl,
                autofocus: true,
                decoration: const InputDecoration(
                    hintText: 'Search your notes', border: InputBorder.none),
                onChanged: ref.read(searchQueryProvider.notifier).set,
              )
            : const _Wordmark(),
        actions: [
          if (_searching)
            IconButton(icon: const Icon(Icons.close), onPressed: _stopSearch)
          else
            IconButton(
                tooltip: 'Search',
                icon: const Icon(Icons.search),
                onPressed: () => setState(() => _searching = true)),
        ],
      ),
      drawer: const _FolderDrawer(),
      bottomNavigationBar: _BottomBar(onNote: _newNote, onAsk: _openOrbi),
      body: notes.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Something went wrong: $e')),
        data: (list) {
          if (list.isEmpty) {
            return _Empty(searching: query.trim().isNotEmpty);
          }
          return _NotesMasonry(
            notes: list,
            folders: folders,
            onTap: _openNote,
            onLongPress: (n) => _noteMenu(n),
          );
        },
      ),
    );
  }

  Future<void> _noteMenu(Note n) async {
    final repo = ref.read(repositoryProvider);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(n.pinned ? Icons.push_pin_outlined : Icons.push_pin),
            title: Text(n.pinned ? 'Unpin' : 'Pin'),
            onTap: () {
              Navigator.pop(ctx);
              repo.setPinned(n.id, !n.pinned);
            },
          ),
          ListTile(
            leading: const Icon(Icons.drive_file_move_outline),
            title: const Text('Move to folder'),
            onTap: () async {
              Navigator.pop(ctx);
              final choice = await pickFolder(context, ref, currentId: n.folderId);
              if (choice != null) await repo.moveNote(n.id, choice.id);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Delete'),
            onTap: () async {
              Navigator.pop(ctx);
              await repo.deleteNote(n.id);
              if (!mounted) return;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                  content: const Text('Note deleted'),
                  action: SnackBarAction(
                      label: 'Undo',
                      onPressed: () => repo.save(n.copyWith(deleted: false))),
                ));
            },
          ),
        ]),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.searching});
  final bool searching;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(searching ? Icons.search_off : Icons.lightbulb_outline,
              size: 64, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(searching ? 'No notes match your search' : 'No notes here yet',
              style: Theme.of(context).textTheme.titleMedium),
          if (!searching)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Tap “Note” to write your first one.',
                  textAlign: TextAlign.center),
            ),
        ]),
      ),
    );
  }
}

class _NotesMasonry extends StatelessWidget {
  const _NotesMasonry({
    required this.notes,
    required this.folders,
    required this.onTap,
    required this.onLongPress,
  });
  final List<Note> notes;
  final List<Folder> folders;
  final void Function(Note) onTap;
  final void Function(Note) onLongPress;

  @override
  Widget build(BuildContext context) {
    final left = <Widget>[];
    final right = <Widget>[];
    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      final card = _NoteCard(
        note: n,
        folderName: folders
            .where((f) => f.id == (n.folderId ?? NotesRepository.homeId))
            .firstOrNull
            ?.name,
        onTap: () => onTap(n),
        onLongPress: () => onLongPress(n),
      );
      (i.isEven ? left : right).add(card);
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 96),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Column(children: left)),
          Expanded(child: Column(children: right)),
        ],
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({
    required this.note,
    required this.folderName,
    required this.onTap,
    required this.onLongPress,
  });
  final Note note;
  final String? folderName;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        color: NoteColors.of(context, note.color) ?? appCardColor(context),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      note.title.isEmpty ? 'Untitled' : note.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (note.pinned)
                    const Icon(Icons.push_pin, size: 16),
                ]),
                if (NoteText.preview(note.content).isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(NoteText.preview(note.content),
                      maxLines: 7,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall),
                ],
                if (folderName != null) ...[
                  const SizedBox(height: 8),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.folder_outlined, size: 14, color: cs.primary),
                    const SizedBox(width: 4),
                    Flexible(
                        child: Text(folderName!,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: cs.primary))),
                  ]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom bar: a wide, thumb-friendly "Ask Orbi" pill plus the new-note button.
class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.onNote, required this.onAsk});
  final VoidCallback onNote;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(
          children: [
            Expanded(child: _OrbiPill(onTap: onAsk)),
            const SizedBox(width: 12),
            FloatingActionButton(
              heroTag: 'note',
              tooltip: 'New note',
              onPressed: onNote,
              child: const Icon(Icons.add),
            ),
          ],
        ),
      ),
    );
  }
}

/// The animated "Ask Orbi" bar: a softly rotating gradient border, a pulsing
/// sparkle, and example questions that fade through inside it.
class _OrbiPill extends StatefulWidget {
  const _OrbiPill({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_OrbiPill> createState() => _OrbiPillState();
}

class _OrbiPillState extends State<_OrbiPill>
    with SingleTickerProviderStateMixin {
  static const _hints = [
    'Ask Orbi about your notes…',
    'What\'s my router password?',
    'Open my shopping list',
    'Move my gym note to Home',
    'Save a note: call mom at 6',
  ];

  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 5));
  Timer? _hintTimer;
  int _hint = 0;

  @override
  void initState() {
    super.initState();
    _hintTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() => _hint = (_hint + 1) % _hints.length);
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Respect the system "remove animations" setting.
    final reduce = MediaQuery.of(context).disableAnimations;
    if (reduce) {
      if (_c.isAnimating) _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }

    return Semantics(
      button: true,
      label: 'Ask Orbi AI',
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final pulse = 1 + 0.14 * math.sin(_c.value * 2 * math.pi * 2);
          return Container(
            height: 56,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: SweepGradient(
                transform: GradientRotation(_c.value * 2 * math.pi),
                colors: [
                  cs.primary,
                  cs.tertiary,
                  cs.secondary.withValues(alpha: 0.35),
                  cs.primary,
                ],
              ),
            ),
            child: Material(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(26),
              child: InkWell(
                borderRadius: BorderRadius.circular(26),
                onTap: widget.onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Transform.scale(
                        scale: pulse,
                        child: Icon(Icons.auto_awesome, color: cs.primary),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 450),
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                      begin: const Offset(0, 0.4), end: Offset.zero)
                                  .animate(anim),
                              child: child,
                            ),
                          ),
                          child: Align(
                            key: ValueKey(_hint),
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _hints[_hint],
                                maxLines: 1,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(fontSize: 14, color: cs.onSurfaceVariant),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The app name, set in the same bold-italic Poppins as the splash screen.
/// (This font is used for the app name only; the rest of the app is unchanged.)
class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: 'My ', style: TextStyle(color: cs.onSurface)),
        TextSpan(text: 'Memory', style: TextStyle(color: cs.primary)),
      ]),
      style: const TextStyle(
        fontFamily: 'Poppins',
        fontWeight: FontWeight.w700,
        fontStyle: FontStyle.italic,
        fontSize: 24,
        letterSpacing: 0.2,
      ),
    );
  }
}

class _FolderDrawer extends ConsumerWidget {
  const _FolderDrawer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Home first, then the rest by how often they are opened (see repository).
    final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
    final counts = ref.watch(folderCountsProvider).value ?? const <String, int>{};
    final sel = ref.watch(selectedFolderProvider);
    final repo = ref.read(repositoryProvider);
    final totalNotes = counts.values.fold<int>(0, (a, b) => a + b);
    final width = math.min(MediaQuery.of(context).size.width * 0.74, 290.0);

    void select(String? id) {
      ref.read(selectedFolderProvider.notifier).select(id);
      if (id != null) {
        repo.recordFolderView(id).then((_) => ref.invalidate(foldersProvider));
      }
      Navigator.pop(context);
    }

    return Drawer(
      width: width,
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: appAccentColor(context),
                        foregroundColor: Theme.of(context).colorScheme.onSurface,
                      ),
                      icon: const Icon(Icons.create_new_folder_outlined),
                      label: const Text('New folder'),
                      onPressed: () async {
                        final name = await promptForName(context,
                            title: 'New folder', action: 'Create');
                        if (name == null) return;
                        final existing = await repo.findFolderByName(name);
                        if (existing != null) {
                          if (context.mounted) {
                            snack(context, 'That folder already exists');
                          }
                          return;
                        }
                        await repo.createFolder(name);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _DrawerItem(
                    icon: Icons.notes,
                    label: 'All',
                    count: totalNotes,
                    selected: sel == null,
                    onTap: () => select(null),
                  ),
                  for (final f in folders)
                    _DrawerItem(
                      icon: f.id == NotesRepository.homeId
                          ? Icons.home_outlined
                          : Icons.folder_outlined,
                      label: f.name,
                      count: counts[f.id] ?? 0,
                      selected: sel == f.id,
                      onTap: () => select(f.id),
                      // Home is the default folder and can't be renamed or deleted.
                      menu: f.id == NotesRepository.homeId
                          ? null
                          : PopupMenuButton<String>(
                              onSelected: (v) async {
                                if (v == 'rename') {
                                  final name = await promptForName(context,
                                      title: 'Rename folder', initial: f.name);
                                  if (name != null) {
                                    await repo.renameFolder(f.id, name);
                                  }
                                } else if (v == 'delete') {
                                  final ok = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      title: Text('Delete “${f.name}”?'),
                                      content: const Text(
                                          'Notes inside will not be deleted. They move to Home.'),
                                      actions: [
                                        TextButton(
                                            onPressed: () => Navigator.pop(ctx, false),
                                            child: const Text('Cancel')),
                                        FilledButton(
                                            onPressed: () => Navigator.pop(ctx, true),
                                            child: const Text('Delete folder')),
                                      ],
                                    ),
                                  );
                                  if (ok == true) {
                                    if (sel == f.id) {
                                      ref
                                          .read(selectedFolderProvider.notifier)
                                          .select(NotesRepository.homeId);
                                    }
                                    await repo.deleteFolder(f.id);
                                  }
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'rename', child: Text('Rename')),
                                PopupMenuItem(value: 'delete', child: Text('Delete')),
                              ],
                            ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SidebarCard(
                    child: ListTile(
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                      leading: const Icon(Icons.settings_outlined),
                      title: const Text('Settings'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const SettingsScreen()));
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  const _SidebarCard(child: _ProfileTile()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A rounded, softly tinted card used for the Settings and profile entries at
/// the bottom of the sidebar, so they read as separate things.
class _SidebarCard extends StatelessWidget {
  const _SidebarCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: appCardColor(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Bottom-of-sidebar account tile: avatar + name, opens sign in / sign out.
class _ProfileTile extends ConsumerWidget {
  const _ProfileTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backup = ref.watch(backupServiceProvider);
    return ListenableBuilder(
      listenable: backup,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final signedIn = backup.signedIn;
        final label = (backup.displayName ?? backup.email ?? '?').trim();
        final initial = label.isEmpty ? '?' : label.substring(0, 1).toUpperCase();
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
          leading: CircleAvatar(
            backgroundColor:
                signedIn ? cs.primaryContainer : cs.surfaceContainerHighest,
            foregroundImage:
                backup.photoUrl != null ? NetworkImage(backup.photoUrl!) : null,
            child: signedIn
                ? Text(initial)
                : Icon(Icons.person_outline, color: cs.onSurfaceVariant),
          ),
          title: Text(
            signedIn ? (backup.displayName ?? backup.email ?? 'Signed in') : 'Sign in',
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            signedIn
                ? (backup.syncing ? 'Syncing…' : (backup.email ?? ''))
                : 'Back up & restore with Google',
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.expand_less),
          onTap: () => _showAccountSheet(context, ref),
        );
      },
    );
  }

  void _showAccountSheet(BuildContext context, WidgetRef ref) {
    final backup = ref.read(backupServiceProvider);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListenableBuilder(
          listenable: backup,
          builder: (ctx, _) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (backup.signedIn) ...[
                  Text(backup.displayName ?? 'Google account',
                      style: Theme.of(ctx).textTheme.titleMedium),
                  Text(backup.email ?? ''),
                  const SizedBox(height: 4),
                  Text(
                    backup.lastSynced == null
                        ? 'Not synced yet'
                        : 'Last synced ${DateFormat.yMMMd('en_US').add_jm().format(backup.lastSynced!)}',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.sync),
                        label: Text(backup.syncing ? 'Syncing…' : 'Sync now'),
                        onPressed: backup.syncing
                            ? null
                            : () async {
                                try {
                                  final r = await backup.syncNow();
                                  if (ctx.mounted) {
                                    snack(ctx,
                                        'Synced: ${r.pulled} restored, ${r.pushed} backed up');
                                  }
                                } catch (e) {
                                  if (ctx.mounted) snack(ctx, 'Sync failed: $e');
                                }
                              },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.logout),
                        label: const Text('Sign out'),
                        onPressed: () async {
                          await backup.signOut();
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                    ),
                  ]),
                ] else ...[
                  Text('Sign in with Google',
                      style: Theme.of(ctx).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  const Text(
                      'Back up your notes to your private Google Drive app folder. '
                      'On a new phone, signing in restores everything.'),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.login),
                      label: const Text('Sign in with Google'),
                      onPressed: () async {
                        try {
                          final r = await backup.signInAndSync();
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                            snack(ctx,
                                'Synced: ${r.pulled} restored, ${r.pushed} backed up');
                          }
                        } catch (e) {
                          if (ctx.mounted) {
                            snack(ctx, e.toString().replaceFirst('Exception: ', ''));
                          }
                        }
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.menu,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        tileColor: selected ? appAccentColor(context) : null,
        leading: Icon(icon),
        title: Text(label, overflow: TextOverflow.ellipsis),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (count != null) Text('$count'),
          ?menu,
        ]),
        onTap: onTap,
      ),
    );
  }
}
