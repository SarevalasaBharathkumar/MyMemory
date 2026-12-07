import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../data/models.dart';
import '../data/note_text.dart';
import '../state/providers.dart';
import 'common.dart';
import 'link_utils.dart';
import 'scroll_hint.dart';

class NoteEditorScreen extends ConsumerStatefulWidget {
  const NoteEditorScreen({super.key, required this.note, this.isNew = false});
  final Note note;
  final bool isNew;

  @override
  ConsumerState<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends ConsumerState<NoteEditorScreen> {
  late Note _note = widget.note;
  late final _title = TextEditingController(text: _note.title);
  late final EditorState _editor =
      EditorState(document: _documentFrom(_note.content));
  late final _repo = ref.read(repositoryProvider);
  StreamSubscription<dynamic>? _sub;
  Timer? _debounce;
  bool _dirty = false;
  bool _contentEdited = false;
  bool _deleted = false;
  bool _linking = false;
  final _lastLen = <String, int>{};

  /// Older notes and notes written by Orbi are plain text; rich notes are the
  /// editor's document JSON. Both open here.
  static Document _documentFrom(String content) {
    if (NoteText.isRich(content)) {
      try {
        return Document.fromJson(jsonDecode(content) as Map<String, dynamic>);
      } catch (_) {
        // fall through and show the raw text instead of failing
      }
    }
    final lines = content.split('\n');
    return Document(
      root: pageNode(children: [for (final l in lines) paragraphNode(text: l)]),
    );
  }

  @override
  void initState() {
    super.initState();
    _repo; // capture now: ref must not be used in dispose()
    _sub = _editor.transactionStream.listen((_) {
      _contentEdited = true;
      _onEdit();
      _scheduleAutoLink();
    });
    _title.addListener(_onEdit);
    _editor.selectionNotifier.addListener(_scheduleAutoLink);
  }

  void _onEdit() {
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), _save);
  }

  Future<void> _save() async {
    _debounce?.cancel();
    if (_deleted) return;
    final content =
        _contentEdited ? jsonEncode(_editor.document.toJson()) : _note.content;
    final draft = _note.copyWith(title: _title.text, content: content);
    if (draft.isEmpty) {
      // Never keep blank notes; remove an existing one that was emptied.
      if (!widget.isNew || _dirty) {
        final existing = await _repo.getNote(draft.id);
        if (existing != null) await _repo.deleteNote(draft.id);
      }
      return;
    }
    if (!_dirty && !widget.isNew) return;
    _note = await _repo.save(draft);
    _dirty = false;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _editor.selectionNotifier.removeListener(_scheduleAutoLink);
    _debounce?.cancel();
    // Fire-and-forget final save (route is closing). The note is read
    // synchronously at the start of _save, before the editor is disposed.
    if (_dirty) _save();
    _editor.dispose();
    _title.dispose();
    super.dispose();
  }

  // ------------------------------------------------------- automatic links

  void _scheduleAutoLink() {
    if (_linking) return;
    Future.microtask(_autoLink);
  }

  static bool _hasHref(Delta delta, int start, int end) {
    var pos = 0;
    for (final op in delta) {
      final next = pos + op.length;
      if (next > start && pos < end) {
        final h = op.attributes?[AppFlowyRichTextKeys.href];
        if (h is! String || h.isEmpty) return false;
      }
      pos = next;
      if (pos >= end) break;
    }
    return true;
  }

  /// Turns web addresses in the line being edited (and the one above it) into
  /// links. An address is only linked once it is finished (a space or new line
  /// follows it, or the cursor has moved away), so half-typed addresses are left
  /// alone. A large paste is linked straight away.
  void _autoLink() {
    if (!mounted || _linking) return;
    _linking = true;
    try {
      final sel = _editor.selection;
      if (sel == null) return;
      final current = _editor.getNodeAtPath(sel.start.path);
      if (current == null) return;
      final nodes = <Node>[current, if (current.previous != null) current.previous!];

      for (final node in nodes) {
        final delta = node.delta;
        if (delta == null) continue;
        final text = delta.toPlainText();
        final key = node.path.join('.');
        final grew = text.length - (_lastLen[key] ?? text.length);
        _lastLen[key] = text.length;
        final pasted = grew >= 6;

        for (final span in findUrls(text)) {
          final cursorInside = identical(node, current) &&
              sel.isCollapsed &&
              sel.start.offset > span.start &&
              sel.start.offset <= span.end;
          final followedBySpace =
              span.end < text.length && text[span.end].trim().isEmpty;
          if (cursorInside && !followedBySpace && !pasted) continue; // still typing
          if (_hasHref(delta, span.start, span.end)) continue;
          _editor.apply(_editor.transaction
            ..formatText(node, span.start, span.end - span.start,
                {AppFlowyRichTextKeys.href: span.url}));
          return; // one change per pass; that change triggers the next pass
        }
      }
    } finally {
      _linking = false;
    }
  }

  Widget _folderButton(String name, ColorScheme cs) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: _changeFolder,
          style: TextButton.styleFrom(
            foregroundColor: cs.onSurface,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.folder_outlined, size: 22),
            const SizedBox(width: 8),
            Flexible(
              child: Text(name,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            const Icon(Icons.arrow_drop_down),
          ]),
        ),
      );

  void _removeImage(Node node) {
    final t = _editor.transaction..deleteNode(node);
    if (_editor.document.root.children.length <= 1) {
      t.insertNode(<int>[0], paragraphNode());
    }
    _editor.apply(t);
  }

  Future<void> _changeFolder() async {
    final choice = await pickFolder(context, ref, currentId: _note.folderId);
    if (choice == null) return;
    setState(() {
      _note = _note.copyWith(folderId: choice.id);
      _dirty = true;
    });
    await _save();
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete note?'),
        content: const Text('This note will be removed from this device and your backup.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    _deleted = true;
    _debounce?.cancel();
    await _repo.deleteNote(_note.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
    final folderName = folders
            .where((f) => f.id == (_note.folderId ?? 'home'))
            .firstOrNull
            ?.name ??
        'Home';
    final bg = NoteColors.of(context, _note.color);

    final style = EditorStyle.mobile(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      cursorColor: cs.primary,
      dragHandleColor: cs.primary,
      selectionColor: cs.primary.withValues(alpha: 0.30),
      textStyleConfiguration: TextStyleConfiguration(
        text: TextStyle(fontSize: 16, color: cs.onSurface),
        href: TextStyle(
            color: cs.primary, decoration: TextDecoration.underline),
        code: TextStyle(
          fontFamily: 'monospace',
          color: cs.onSurface,
          backgroundColor: cs.primary.withValues(alpha: 0.15),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        titleSpacing: 0,
        title: _folderButton(folderName, cs),
        actions: [
          IconButton(
            tooltip: _note.pinned ? 'Unpin' : 'Pin',
            icon: Icon(_note.pinned ? Icons.push_pin : Icons.push_pin_outlined),
            onPressed: () => setState(() {
              _note = _note.copyWith(pinned: !_note.pinned);
              _dirty = true;
              _save();
            }),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'color') _pickColor();
              if (v == 'delete') _delete();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'color', child: Text('Colour')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: AppFlowyEditor(
              editorState: _editor,
              editorStyle: style,
              blockComponentBuilders: {
                ...standardBlockComponentBuilderMap,
                // An always-visible remove button on every image.
                ImageBlockKeys.type: ImageBlockComponentBuilder(
                  showMenu: true,
                  menuBuilder: (node, state) => Positioned(
                    top: 10,
                    right: 10,
                    child: Material(
                      color: Colors.black54,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => _removeImage(node),
                        child: const Padding(
                          padding: EdgeInsets.all(6),
                          child: Icon(Icons.close, size: 20, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ),
              },
              autoFocus: widget.isNew,
              header: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: TextField(
                  controller: _title,
                  textCapitalization: TextCapitalization.sentences,
                  style: Theme.of(context).textTheme.headlineSmall,
                  decoration: const InputDecoration(
                      hintText: 'Title', border: InputBorder.none),
                ),
              ),
            ),
          ),
          _EditorToolbar(editor: _editor),
        ],
      ),
    );
  }

  Future<void> _pickColor() async {
    final idx = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (var i = 0; i < NoteColors.count; i++)
                GestureDetector(
                  onTap: () => Navigator.pop(ctx, i),
                  child: CircleAvatar(
                    radius: 22,
                    backgroundColor: NoteColors.of(ctx, i) ??
                        Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    child: _note.color == i ? const Icon(Icons.check) : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (idx == null) return;
    setState(() {
      _note = _note.copyWith(color: idx);
      _dirty = true;
    });
    await _save();
  }
}

/// Formatting bar above the keyboard: text styles, headings, lists,
/// checklists, quote, tables and images. When the cursor is inside a table a
/// second row appears with add / delete row and column.
class _EditorToolbar extends StatefulWidget {
  const _EditorToolbar({required this.editor});
  final EditorState editor;

  @override
  State<_EditorToolbar> createState() => _EditorToolbarState();
}

class _EditorToolbarState extends State<_EditorToolbar> {
  EditorState get ed => widget.editor;

  // ------------------------------------------------------------- state checks

  bool _styleActive(String key) {
    final sel = ed.selection;
    if (sel == null) return false;
    if (sel.isCollapsed) return ed.toggledStyle.containsKey(key);
    final nodes = ed.getNodesInSelection(sel);
    return nodes.allSatisfyInSelection(
      sel,
      (delta) => delta.everyAttributes((attrs) => attrs[key] == true),
    );
  }

  Node? get _currentBlock {
    final sel = ed.selection;
    if (sel == null) return null;
    return ed.getNodeAtPath(sel.start.path);
  }

  bool _blockIs(String type, {int? level}) {
    final n = _currentBlock;
    if (n == null || n.type != type) return false;
    if (level != null) return n.attributes[HeadingBlockKeys.level] == level;
    return true;
  }

  // ------------------------------------------------------------------ actions

  void _toggleStyle(String key) {
    ed.toggleAttribute(key);
    setState(() {});
  }

  /// Turn the current block into [type], or back into a paragraph if it
  /// already is that type.
  void _toggleBlock(String type, {Attributes extra = const {}, int? level}) {
    final sel = ed.selection;
    if (sel == null) return;
    final already = _blockIs(type, level: level);
    ed.formatNode(
      sel,
      (node) => node.copyWith(
        type: already ? ParagraphBlockKeys.type : type,
        attributes: {
          ParagraphBlockKeys.delta: (node.delta ?? Delta()).toJson(),
          if (!already) ...extra,
        },
      ),
    );
    setState(() {});
  }

  /// Insert whole blocks after the current top-level block (replacing it if it
  /// is an empty paragraph), then leave an empty paragraph to keep typing in.
  void _insertBlocks(List<Node> nodes, {bool refocus = false}) {
    final sel = ed.selection;
    final root = ed.document.root;
    int index = root.children.length;
    Node? replace;
    if (sel != null && sel.end.path.isNotEmpty) {
      index = sel.end.path.first;
      final top = ed.getNodeAtPath([index]);
      final isEmptyParagraph = top != null &&
          top.type == ParagraphBlockKeys.type &&
          (top.delta?.toPlainText() ?? '').isEmpty &&
          top.children.isEmpty;
      if (isEmptyParagraph) {
        replace = top;
      } else {
        index += 1;
      }
    }
    final t = ed.transaction;
    if (replace != null) t.deleteNode(replace);
    var p = <int>[index];
    for (final n in nodes) {
      t.insertNode(p, n);
      p = <int>[p.first + 1];
    }
    t.insertNode(p, paragraphNode());
    final after = Selection.collapsed(Position(path: p));
    t.afterSelection = after;
    ed.apply(t);
    if (refocus) {
      // Coming back from the gallery/camera, Android drops the keyboard
      // connection while the editor still thinks the cursor is in place, so
      // tapping does nothing. Re-selecting reattaches it.
      Future<void>(() async {
        await ed.updateSelectionWithReason(null,
            reason: SelectionUpdateReason.uiEvent);
        await ed.updateSelectionWithReason(after,
            reason: SelectionUpdateReason.uiEvent);
      });
    }
  }

  void _insertTable() {
    final cells = List.generate(3, (_) => List.generate(3, (_) => ''));
    _insertBlocks([TableNode.fromList(cells).node]);
  }

  Future<void> _addImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
        ]),
      ),
    );
    if (source == null) return;
    try {
      // Resized and compressed, then stored inside the note itself so it is
      // backed up to Drive together with the text.
      final picked = await ImagePicker()
          .pickImage(source: source, maxWidth: 1280, imageQuality: 75);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      _insertBlocks([imageNode(url: base64Encode(bytes))], refocus: true);
    } catch (e) {
      if (mounted) snack(context, 'Could not add the image: $e');
    }
  }

  // --------------------------------------------------------------------- link

  /// The link under the cursor / selection start, if there is one.
  ({Node node, int start, int length, String text, String href})? _linkAtSelection() {
    final sel = ed.selection;
    if (sel == null) return null;
    final node = ed.getNodeAtPath(sel.start.path);
    final delta = node?.delta;
    if (node == null || delta == null) return null;
    final pos = sel.start.offset;
    var at = 0;
    for (final op in delta) {
      final len = op.length;
      final href = op.attributes?[AppFlowyRichTextKeys.href];
      if (href is String && href.isNotEmpty && op is TextInsert) {
        final inside = sel.isCollapsed ? (pos > at && pos <= at + len) : (pos >= at && pos < at + len);
        if (inside) {
          return (node: node, start: at, length: len, text: op.text, href: href);
        }
      }
      at += len;
    }
    return null;
  }

  Future<void> _editLink() async {
    final sel = ed.selection;
    if (sel == null) return;
    if (!sel.isSingle) {
      snack(context, 'Select text within one line to add a link.');
      return;
    }
    final node = ed.getNodeAtPath(sel.start.path);
    final delta = node?.delta;
    if (node == null || delta == null) return;

    final existing = _linkAtSelection();
    final selected = sel.isCollapsed
        ? ''
        : delta.slice(sel.startIndex, sel.endIndex).toPlainText();
    final askText = existing != null || sel.isCollapsed;

    final result = await _linkDialog(
      text: existing?.text ?? selected,
      url: existing?.href ?? '',
      askText: askText,
      canRemove: existing != null,
    );
    if (result == null) return;

    if (result.remove && existing != null) {
      ed.apply(ed.transaction
        ..formatText(existing.node, existing.start, existing.length,
            {AppFlowyRichTextKeys.href: null}));
      setState(() {});
      return;
    }

    final url = normalizeUrl(result.url);
    if (url.isEmpty) return;

    if (existing != null) {
      final t = ed.transaction;
      if (result.text.isNotEmpty && result.text != existing.text) {
        t.replaceText(existing.node, existing.start, existing.length, result.text,
            attributes: {AppFlowyRichTextKeys.href: url});
      } else {
        t.formatText(existing.node, existing.start, existing.length,
            {AppFlowyRichTextKeys.href: url});
      }
      ed.apply(t);
    } else if (sel.isCollapsed) {
      final label = result.text.isNotEmpty ? result.text : url;
      final offset = sel.start.offset;
      final t = ed.transaction
        ..insertText(node, offset, label,
            attributes: {AppFlowyRichTextKeys.href: url});
      t.afterSelection =
          Selection.collapsed(Position(path: node.path, offset: offset + label.length));
      ed.apply(t);
    } else {
      await ed.formatDelta(sel, {AppFlowyRichTextKeys.href: url});
    }
    setState(() {});
  }

  Future<({String text, String url, bool remove})?> _linkDialog({
    required String text,
    required String url,
    required bool askText,
    required bool canRemove,
  }) {
    final textCtl = TextEditingController(text: text);
    final urlCtl = TextEditingController(text: url);
    return showDialog<({String text, String url, bool remove})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(canRemove ? 'Edit link' : 'Add link'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (askText) ...[
              TextField(
                controller: textCtl,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Text to show'),
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: urlCtl,
              autofocus: !askText || text.isNotEmpty,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                  labelText: 'Link', hintText: 'https://… or instagram.com/…'),
              onSubmitted: (_) => Navigator.pop(
                  ctx, (text: textCtl.text.trim(), url: urlCtl.text.trim(), remove: false)),
            ),
          ],
        ),
        actions: [
          if (canRemove)
            TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: () => Navigator.pop(ctx, (text: '', url: '', remove: true)),
              child: const Text('Remove link'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(
                ctx, (text: textCtl.text.trim(), url: urlCtl.text.trim(), remove: false)),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------- table

  ({Node table, int row, int col})? _tableContext() {
    final sel = ed.selection;
    if (sel == null) return null;
    Node? n = ed.getNodeAtPath(sel.end.path);
    while (n != null) {
      if (n.type == TableCellBlockKeys.type) {
        final table = n.parent;
        if (table != null && table.type == TableBlockKeys.type) {
          return (
            table: table,
            row: (n.attributes[TableCellBlockKeys.rowPosition] as int?) ?? 0,
            col: (n.attributes[TableCellBlockKeys.colPosition] as int?) ?? 0,
          );
        }
      }
      n = n.parent;
    }
    return null;
  }

  void _deleteTable(Node table) {
    final t = ed.transaction..deleteNode(table);
    if (ed.document.root.children.length <= 1) {
      t.insertNode(<int>[0], paragraphNode());
    }
    ed.apply(t);
  }

  // ----------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<Selection?>(
      valueListenable: ed.selectionNotifier,
      builder: (context, sel, _) {
        if (sel == null) return const SizedBox.shrink();
        final table = _tableContext();
        return Material(
          color: appAccentColor(context),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (table != null) _tableRow(table, cs),
                SizedBox(
                  height: 48,
                  child: ScrollHint(
                    fadeColor: appAccentColor(context),
                    builder: (context, controller) => ListView(
                    controller: controller,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    children: [
                      _btn(Icons.undo, 'Undo', false, () => ed.undoManager.undo()),
                      _btn(Icons.redo, 'Redo', false, () => ed.undoManager.redo()),
                      _gap(),
                      _btn(Icons.format_bold, 'Bold',
                          _styleActive(AppFlowyRichTextKeys.bold),
                          () => _toggleStyle(AppFlowyRichTextKeys.bold)),
                      _btn(Icons.format_italic, 'Italic',
                          _styleActive(AppFlowyRichTextKeys.italic),
                          () => _toggleStyle(AppFlowyRichTextKeys.italic)),
                      _btn(Icons.format_underlined, 'Underline',
                          _styleActive(AppFlowyRichTextKeys.underline),
                          () => _toggleStyle(AppFlowyRichTextKeys.underline)),
                      _btn(Icons.format_strikethrough, 'Strikethrough',
                          _styleActive(AppFlowyRichTextKeys.strikethrough),
                          () => _toggleStyle(AppFlowyRichTextKeys.strikethrough)),
                      _btn(Icons.link, 'Link', _linkAtSelection() != null, _editLink),
                      _gap(),
                      _btn(Icons.title, 'Heading',
                          _blockIs(HeadingBlockKeys.type, level: 1),
                          () => _toggleBlock(HeadingBlockKeys.type,
                              extra: {HeadingBlockKeys.level: 1}, level: 1)),
                      _btn(Icons.text_fields, 'Subheading',
                          _blockIs(HeadingBlockKeys.type, level: 2),
                          () => _toggleBlock(HeadingBlockKeys.type,
                              extra: {HeadingBlockKeys.level: 2}, level: 2)),
                      _gap(),
                      _btn(Icons.check_box_outlined, 'Checklist',
                          _blockIs(TodoListBlockKeys.type),
                          () => _toggleBlock(TodoListBlockKeys.type,
                              extra: {TodoListBlockKeys.checked: false})),
                      _btn(Icons.format_list_bulleted, 'Bullet list',
                          _blockIs(BulletedListBlockKeys.type),
                          () => _toggleBlock(BulletedListBlockKeys.type)),
                      _btn(Icons.format_list_numbered, 'Numbered list',
                          _blockIs(NumberedListBlockKeys.type),
                          () => _toggleBlock(NumberedListBlockKeys.type)),
                      _btn(Icons.format_quote, 'Quote',
                          _blockIs(QuoteBlockKeys.type),
                          () => _toggleBlock(QuoteBlockKeys.type)),
                      _gap(),
                      _btn(Icons.table_chart_outlined, 'Table', table != null,
                          _insertTable),
                      _btn(Icons.image_outlined, 'Image', false, _addImage),
                      _btn(Icons.horizontal_rule, 'Divider', false,
                          () => _insertBlocks([dividerNode()])),
                    ],
                  ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _gap() => const SizedBox(width: 6);

  Widget _btn(IconData icon, String tip, bool active, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tip,
      onPressed: onTap,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        backgroundColor: active ? cs.primary : null,
        foregroundColor: active ? cs.onPrimary : cs.onSurface,
      ),
    );
  }

  Widget _tableRow(({Node table, int row, int col}) t, ColorScheme cs) {
    final rows = (t.table.attributes[TableBlockKeys.rowsLen] as int?) ?? 1;
    final cols = (t.table.attributes[TableBlockKeys.colsLen] as int?) ?? 1;
    Widget chip(String label, IconData icon, VoidCallback? onTap) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ActionChip(
            avatar: Icon(icon, size: 16),
            label: Text(label),
            onPressed: onTap,
            visualDensity: VisualDensity.compact,
          ),
        );
    return SizedBox(
      height: 44,
      child: ScrollHint(
        fadeColor: appAccentColor(context),
        builder: (context, controller) => ListView(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 2),
        children: [
          chip('Row below', Icons.add, () {
            TableActions.add(t.table, t.row + 1, ed, TableDirection.row);
            setState(() {});
          }),
          chip('Column right', Icons.add, () {
            TableActions.add(t.table, t.col + 1, ed, TableDirection.col);
            setState(() {});
          }),
          chip('Delete row', Icons.remove,
              rows > 1 ? () => TableActions.delete(t.table, t.row, ed, TableDirection.row) : null),
          chip('Delete column', Icons.remove,
              cols > 1 ? () => TableActions.delete(t.table, t.col, ed, TableDirection.col) : null),
          chip('Delete table', Icons.delete_outline, () => _deleteTable(t.table)),
        ],
      ),
      ),
    );
  }
}
