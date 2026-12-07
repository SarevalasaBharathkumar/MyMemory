import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models.dart';
import '../state/providers.dart';

/// Note background colours (index 0 = default surface).
class NoteColors {
  static const light = <Color?>[
    null,
    Color(0xFFFFE0E0),
    Color(0xFFFFEFCC),
    Color(0xFFFFF9C4),
    Color(0xFFDDF5DD),
    Color(0xFFD6F0F5),
    Color(0xFFE3E0FF),
    Color(0xFFF6DFF0),
  ];
  static const dark = <Color?>[
    null,
    Color(0xFF5C2B29),
    Color(0xFF614A19),
    Color(0xFF5B5A1F),
    Color(0xFF2D5B30),
    Color(0xFF1F5560),
    Color(0xFF3F3A7A),
    Color(0xFF5A2F55),
  ];

  static Color? of(BuildContext context, int index) {
    final list =
        Theme.of(context).brightness == Brightness.dark ? dark : light;
    return list[index.clamp(0, list.length - 1)];
  }

  static int get count => light.length;
}

/// The indigo used by the app bars, and by selected / accent surfaces.
Color appAccentColor(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return Color.alphaBlend(cs.primaryContainer.withValues(alpha: 0.55), cs.surface);
}

/// The one card colour used across the app: a light tint of the indigo that
/// the app bars and buttons already use.
Color appCardColor(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return Color.alphaBlend(cs.primaryContainer.withValues(alpha: 0.30), cs.surface);
}

void snack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<String?> promptForName(BuildContext context,
    {required String title, String initial = '', String action = 'Save'}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Folder name'),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: Text(action)),
      ],
    ),
  ).then((v) => (v == null || v.isEmpty) ? null : v);
}

/// Result of the folder picker: `id == null` means "no folder".
typedef FolderChoice = ({String? id});

Future<FolderChoice?> pickFolder(BuildContext context, WidgetRef ref,
    {String? currentId}) {
  return showModalBottomSheet<FolderChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => Consumer(builder: (ctx, ref, _) {
      final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
      return SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('Move to folder',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              ),
              for (final f in folders)
                ListTile(
                  leading: Icon(f.id == 'home'
                      ? Icons.home_outlined
                      : Icons.folder_outlined),
                  title: Text(f.name),
                  trailing: (currentId ?? 'home') == f.id ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(ctx, (id: f.id)),
                ),
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('New folder…'),
                onTap: () async {
                  final name = await promptForName(ctx,
                      title: 'New folder', action: 'Create');
                  if (name == null) return;
                  final repo = ref.read(repositoryProvider);
                  final existing = await repo.findFolderByName(name);
                  final f = existing ?? await repo.createFolder(name);
                  if (ctx.mounted) Navigator.pop(ctx, (id: f.id));
                },
              ),
            ],
          ),
        ),
      );
    }),
  );
}
