import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../markdown.dart';
import '../fonts.dart';
import '../models.dart';
import '../state.dart';
import 'canvas_editor.dart';
import 'common.dart';
import 'dialogs.dart';
import 'md_editor.dart';
import 'profile.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  final _scaffold = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final st = AppScope.read(context);
    if (s == AppLifecycleState.resumed) {
      st.scheduleAutoSync(Duration.zero);
    } else if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      st.flush().then((_) => st.scheduleAutoSync(Duration.zero));
    } else {
      st.flush();
    }
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts(AppState st) {
    final out = <ShortcutActivator, VoidCallback>{};
    void add(LogicalKeyboardKey k, VoidCallback f, {bool shift = false}) {
      out[SingleActivator(k, control: true, shift: shift)] = f;
      out[SingleActivator(k, meta: true, shift: shift)] = f;
    }

    add(LogicalKeyboardKey.keyN, () => st.createNote());
    add(LogicalKeyboardKey.keyK, () => showPalette(context));
    add(LogicalKeyboardKey.keyF, st.toggleZen, shift: true);
    add(LogicalKeyboardKey.keyH, () => st.createNote(type: 'canvas'), shift: true);
    add(LogicalKeyboardKey.keyG, () => showPromptNote(context), shift: true);
    add(LogicalKeyboardKey.slash, () => showShortcutsHelp(context));
    add(LogicalKeyboardKey.keyS, () async {
      await st.flush();
      if (mounted) toast(context, 'Saved', ms: 1200);
    });
    out[const SingleActivator(LogicalKeyboardKey.keyN, alt: true)] = () => st.createNote();
    out[const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true)] = () => _step(st, -1);
    out[const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true)] = () => _step(st, 1);
    out[const SingleActivator(LogicalKeyboardKey.escape)] = () {
      if (st.zen) st.toggleZen();
    };
    return out;
  }

  void _step(AppState st, int d) {
    final arr = st.filtered();
    if (arr.isEmpty) return;
    final i = arr.indexWhere((n) => n.id == st.currentId);
    st.open(arr[(i + d).clamp(0, arr.length - 1)].id);
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 1100, narrow = w < 720;
    final note = st.current;
    // Sidebar + note list live on the home screen only; an open note gets
    // the whole screen, with a back arrow to return home.
    Widget body;
    if (note != null) {
      // ObjectKey: a newer copy of this note arriving from sync rebuilds the editor.
      body = EditorPane(key: ObjectKey(note), note: note);
    } else if (wide) {
      body = Row(children: [const SizedBox(width: 248, child: Sidebar()), const VerticalDivider(width: 1), const Expanded(child: NoteList())]);
    } else {
      body = NoteList(onMenu: () => _scaffold.currentState?.openDrawer());
    }
    return CallbackShortcuts(
      bindings: _shortcuts(st),
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: note == null && !st.zen,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (st.zen) return st.toggleZen();
            st.open(null);
          },
          child: Scaffold(
            key: _scaffold,
            drawer: wide || note != null ? null : const Drawer(width: 280, child: Sidebar()),
            body: SafeArea(bottom: false, child: body),
            floatingActionButton: narrow && note == null
                ? FloatingActionButton(onPressed: () => st.createNote(), tooltip: 'New note', child: const Icon(Icons.add))
                : null,
          ),
        ),
      ),
    );
  }
}

// ================================================================ sidebar
class Sidebar extends StatelessWidget {
  const Sidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    void go(Filter f) {
      st.setFilter(f);
      if (Scaffold.maybeOf(context)?.isDrawerOpen == true) Navigator.pop(context);
      if (MediaQuery.sizeOf(context).width < 720) st.open(null);
    }

    Widget item(IconData ic, String label, Filter f, {int? count, VoidCallback? onLong}) {
      final active = st.filter == f;
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => go(f),
        onLongPress: onLong,
        onSecondaryTap: onLong,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(color: active ? cs.primary.withValues(alpha: .13) : null, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            Icon(ic, size: 18, color: active ? cs.primary : cs.onSurface.withValues(alpha: .6)),
            const SizedBox(width: 10),
            Expanded(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: active ? FontWeight.w600 : FontWeight.w400, color: active ? cs.primary : cs.onSurface))),
            if (count != null && count > 0) Text('$count', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: .45))),
          ]),
        ),
      );
    }

    Widget head(String t, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.fromLTRB(10, 16, 4, 4),
          child: Row(children: [
            Expanded(child: Text(t.toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: .8, color: cs.onSurface.withValues(alpha: .45)))),
            ?trailing,
          ]),
        );
    final tags = st.tagCounts();
    final folders = [...st.folders]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Container(
      color: cs.surfaceContainerLowest,
      child: SafeArea(
        right: false,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(children: [
              Container(width: 26, height: 26, decoration: BoxDecoration(color: NoteVaultBrand.color, borderRadius: BorderRadius.circular(7)), child: const Icon(Icons.check_rounded, size: 18, color: Colors.white)),
              const SizedBox(width: 10),
              const Expanded(child: Text('NoteVault', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
              TB(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, 'Toggle theme', () {
                st.settings.theme = dark ? 'light' : 'dark';
                st.saveSettings();
              }),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Expanded(child: FilledButton.icon(onPressed: () => _new(context, st, 'md'), icon: const Icon(Icons.add, size: 18), label: const Text('Note'))),
              const SizedBox(width: 6),
              Tooltip(message: 'New handwriting canvas', child: OutlinedButton(onPressed: () => _new(context, st, 'canvas'), style: _sq, child: const Icon(Icons.draw_outlined, size: 18))),
              const SizedBox(width: 6),
              Tooltip(message: 'Prompt → Custom Note', child: OutlinedButton(onPressed: () => showPromptNote(context), style: _sq, child: const Icon(Icons.auto_awesome_outlined, size: 18))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => showPalette(context),
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8), color: cs.surface),
                child: Row(children: [
                  Icon(Icons.search, size: 18, color: cs.onSurface.withValues(alpha: .45)),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Search', style: TextStyle(color: cs.onSurface.withValues(alpha: .45)))),
                  Text('$modKey K', style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: .45))),
                ]),
              ),
            ),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(8, 6, 8, 8), children: [
              item(Icons.notes_outlined, 'All notes', const Filter('all'), count: st.count('all')),
              item(Icons.push_pin_outlined, 'Pinned', const Filter('pinned'), count: st.count('pinned')),
              item(Icons.star_outline, 'Favorites', const Filter('fav'), count: st.count('fav')),
              item(Icons.draw_outlined, 'Handwriting', const Filter('canvas'), count: st.count('canvas')),
              item(Icons.delete_outline, 'Trash', const Filter('trash'), count: st.count('trash')),
              head('Folders', trailing: SizedBox(width: 28, height: 28, child: IconButton(padding: EdgeInsets.zero, iconSize: 18, tooltip: 'New folder', onPressed: () => newFolderDialog(context), icon: const Icon(Icons.add)))),
              if (folders.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(10, 2, 10, 2), child: const Hint('No folders yet')),
              for (final f in folders) item(Icons.folder_outlined, f.name, Filter('folder', f.id), count: st.notes.values.where((n) => !n.trashed && n.folderId == f.id).length, onLong: () => folderMenu(context, f)),
              head('Tags'),
              if (tags.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(10, 2, 10, 2), child: const Hint('Add #tags in notes')),
              for (final e in tags.entries) item(Icons.sell_outlined, e.key, Filter('tag', e.key), count: e.value),
            ]),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(6),
            child: Row(children: [
              Expanded(flex: 3, child: _foot(context, Icons.cloud_sync_outlined, 'Sync', () => showBackup(context))),
              Expanded(flex: 3, child: _foot(context, Icons.gesture, 'Hand', () => showProfile(context))),
              Expanded(flex: 4, child: _foot(context, Icons.settings_outlined, 'Settings', () => showSettings(context))),
            ]),
          ),
        ]),
      ),
    );
  }

  static final _sq = OutlinedButton.styleFrom(minimumSize: const Size(42, 40), padding: EdgeInsets.zero, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)));

  void _new(BuildContext context, AppState st, String type) {
    if (Scaffold.maybeOf(context)?.isDrawerOpen == true) Navigator.pop(context);
    st.createNote(type: type);
  }

  Widget _foot(BuildContext context, IconData ic, String l, VoidCallback f) => TextButton.icon(
        onPressed: () {
          if (Scaffold.maybeOf(context)?.isDrawerOpen == true) Navigator.pop(context);
          f();
        },
        icon: Icon(ic, size: 17),
        label: Text(l, style: const TextStyle(fontSize: 13), maxLines: 1, softWrap: false, overflow: TextOverflow.fade),
        style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface, padding: const EdgeInsets.symmetric(horizontal: 4)),
      );
}

class NoteVaultBrand {
  static const color = Color(0xFF4F6BED);
}

Future<void> newFolderDialog(BuildContext context, {void Function(Folder)? then}) async {
  final st = AppScope.read(context);
  final name = await textDialog(context, 'New folder', 'Folder name', ok: 'Create');
  if (name == null || name.trim().isEmpty) return;
  final f = await st.addFolder(name);
  if (then != null) {
    then(f);
  } else {
    st.setFilter(Filter('folder', f.id));
  }
}

Future<void> folderMenu(BuildContext context, Folder f) async {
  final st = AppScope.read(context);
  final a = await choiceDialog(context, f.name, 'Deleting a folder keeps its notes (they move to “No folder”).', [('Cancel', ''), ('Delete folder', 'del'), ('Rename', 'ren')]);
  if (!context.mounted) return;
  if (a == 'ren') {
    final v = await textDialog(context, 'Rename folder', 'Folder name', value: f.name);
    if (v != null && v.trim().isNotEmpty) await st.renameFolder(f, v);
  } else if (a == 'del') {
    if (await confirmDialog(context, 'Delete folder?', '“${f.name}” will be removed. Its notes are kept.', 'Delete')) await st.deleteFolder(f);
  }
}

// ================================================================ note list
class NoteList extends StatelessWidget {
  final VoidCallback? onMenu;
  const NoteList({super.key, this.onMenu});

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final arr = st.filtered();
    final folder = st.filter.kind == 'folder' ? st.folders.where((f) => f.id == st.filter.id).firstOrNull : null;
    return Container(
      color: cs.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 6, 8),
          child: Row(children: [
            if (onMenu != null) TB(Icons.menu, 'Menu', onMenu) else const SizedBox(width: 8),
            const SizedBox(width: 4),
            Expanded(child: Text(st.filterLabel(), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
            if (folder != null) TB(Icons.more_horiz, 'Rename / delete folder', () => folderMenu(context, folder)),
            if (onMenu != null) TB(Icons.search, 'Search', () => showPalette(context)),
            PopupMenuButton<String>(
              tooltip: 'Sort',
              initialValue: st.settings.sort,
              onSelected: (v) {
                st.settings.sort = v;
                st.saveSettings();
              },
              itemBuilder: (_) => const [PopupMenuItem(value: 'updated', child: Text('Last edited')), PopupMenuItem(value: 'created', child: Text('Created')), PopupMenuItem(value: 'title', child: Text('Title'))],
              child: Padding(padding: const EdgeInsets.all(8), child: Icon(Icons.sort, size: 19, color: cs.onSurface.withValues(alpha: .6))),
            ),
          ]),
        ),
        const Divider(),
        if (st.filter.kind == 'trash' && arr.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () async {
                  if (await confirmDialog(context, 'Empty trash?', '${arr.length} note(s) will be permanently deleted.', 'Empty trash')) st.emptyTrash();
                },
                style: OutlinedButton.styleFrom(foregroundColor: cs.error),
                child: const Text('Empty trash'),
              ),
            ),
          ),
        Expanded(
          child: arr.isEmpty
              ? Center(child: Hint(st.filter.kind == 'trash' ? 'Trash is empty' : 'No notes here yet'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 90),
                  itemCount: arr.length,
                  itemBuilder: (_, i) => NoteTile(note: arr[i], active: arr[i].id == st.currentId),
                ),
        ),
      ]),
    );
  }
}

class NoteTile extends StatelessWidget {
  final Note note;
  final bool active;
  const NoteTile({super.key, required this.note, required this.active});
  @override
  Widget build(BuildContext context) {
    final st = AppScope.read(context);
    final cs = Theme.of(context).colorScheme;
    final muted = cs.onSurface.withValues(alpha: .55);
    final fd = note.folderId == null ? null : st.folders.where((f) => f.id == note.folderId).firstOrNull;
    final tags = note.allTags.take(3);
    Widget chip(String t) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(color: cs.onSurface.withValues(alpha: .06), borderRadius: BorderRadius.circular(20)),
          child: Text(t, style: TextStyle(fontSize: 11.5, color: muted)),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? cs.primary.withValues(alpha: .12) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => st.open(note.id),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                if (note.pinned) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.push_pin, size: 13, color: muted)),
                if (note.favorite) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.star, size: 14, color: Color(0xFFE0A516))),
                if (note.isCanvas) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.draw_outlined, size: 13, color: muted)),
                Expanded(child: Text(note.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))),
              ]),
              const SizedBox(height: 3),
              Text(note.snippet.isEmpty ? 'Empty' : note.snippet, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: muted, height: 1.35)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(fmtDate(note.updatedAt), style: TextStyle(fontSize: 11.5, color: muted)),
                if (fd != null) chip(fd.name),
                for (final t in tags) chip('#$t'),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

// ================================================================ editor
class EmptyEditor extends StatelessWidget {
  const EmptyEditor({super.key});
  @override
  Widget build(BuildContext context) {
    final st = AppScope.read(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('🗒️', style: TextStyle(fontSize: 40)),
          const SizedBox(height: 12),
          const Text('No note selected', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Hint('Create a note, sketch on a canvas, or describe the note you need.'),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
            FilledButton.icon(onPressed: () => st.createNote(), icon: const Icon(Icons.add), label: const Text('New note')),
            OutlinedButton.icon(onPressed: () => st.createNote(type: 'canvas'), icon: const Icon(Icons.draw_outlined), label: const Text('Canvas')),
            OutlinedButton.icon(onPressed: () => showPromptNote(context), icon: const Icon(Icons.auto_awesome_outlined), label: const Text('Prompt → Note')),
          ]),
          const SizedBox(height: 18),
          Hint('$modKey+N new · $modKey+K search · $modKey+Shift+F focus · $modKey+/ shortcuts'),
        ]),
      ),
    );
  }
}

/// Header (title, pin, favourite, menu) + folder/tags row + the note body.
class EditorPane extends StatefulWidget {
  final Note note;
  final VoidCallback? onMenu;
  const EditorPane({super.key, required this.note, this.onMenu});
  @override
  State<EditorPane> createState() => _EditorPaneState();
}

class _EditorPaneState extends State<EditorPane> {
  late final TextEditingController _title = TextEditingController(text: widget.note.title);
  final _tag = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _tag.dispose();
    super.dispose();
  }

  void _addTag(AppState st, String v) {
    v = v.trim().replaceFirst('#', '').toLowerCase().replaceAll(RegExp(r'\s+'), '-').replaceAll(',', '');
    if (v.isEmpty) return;
    final n = widget.note;
    if (!n.tags.contains(v)) n.tags.add(v);
    _tag.clear();
    st.touch(n);
  }

  Future<void> _more(AppState st, String a) async {
    final n = widget.note;
    switch (a) {
      case 'md':
      case 'txt':
        await exportNoteText(context, n, a);
      case 'png':
      case 'pdf':
        CanvasEditor.exportRequest.value = a;
      case 'hand':
        await writeNoteOnCanvas(context, n);
      case 'totyped':
        await switchToTyped(context, n);
      case 'tocanvas':
        await switchToCanvas(context, n);
      case 'dup':
        await st.duplicate(n);
      case 'zen':
        st.toggleZen();
      case 'trash':
        await st.trash(n);
        if (mounted) toast(context, 'Moved to trash');
      case 'restore':
        await st.restore(n);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final n = widget.note;
    final cs = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 720;
    final zen = st.zen;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
      child: Row(children: [
        if (!zen) TB(Icons.arrow_back, 'Back', () => st.open(null)),
        const SizedBox(width: 6),
        Expanded(
          child: TextField(
            controller: _title,
            readOnly: n.trashed,
            style: TextStyle(fontSize: narrow ? 19 : 22, fontWeight: FontWeight.w700),
            decoration: InputDecoration(hintText: n.isCanvas ? 'Untitled canvas' : 'Untitled', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false, isDense: true),
            onChanged: (v) {
              n.title = v;
              st.touch(n);
            },
          ),
        ),
        if (zen) TB(Icons.close_fullscreen, 'Exit focus (Esc)', st.toggleZen),
        if (!zen) ...[
          TB(n.pinned ? Icons.push_pin : Icons.push_pin_outlined, 'Pin', () {
            n.pinned = !n.pinned;
            st.touch(n, bumpTime: false);
          }, on: n.pinned),
          TB(n.favorite ? Icons.star : Icons.star_outline, 'Favorite', () {
            n.favorite = !n.favorite;
            st.touch(n, bumpTime: false);
          }, on: n.favorite),
          PopupMenuButton<String>(
            tooltip: 'More',
            icon: Icon(Icons.more_horiz, color: cs.onSurface.withValues(alpha: .7)),
            onSelected: (a) => _more(st, a),
            itemBuilder: (_) => [
              if (n.isCanvas) ...[
                const PopupMenuItem(value: 'totyped', child: ListTile(leading: Icon(Icons.keyboard_outlined), title: Text('Switch to typed note'))),
                const PopupMenuItem(value: 'png', child: ListTile(leading: Icon(Icons.image_outlined), title: Text('Export page as PNG'))),
                const PopupMenuItem(value: 'pdf', child: ListTile(leading: Icon(Icons.picture_as_pdf_outlined), title: Text('Export all pages as PDF'))),
              ] else ...[
                const PopupMenuItem(value: 'tocanvas', child: ListTile(leading: Icon(Icons.draw_outlined), title: Text('Switch to canvas (pen) note'))),
                const PopupMenuItem(value: 'md', child: ListTile(leading: Icon(Icons.download_outlined), title: Text('Export as Markdown (.md)'))),
                const PopupMenuItem(value: 'txt', child: ListTile(leading: Icon(Icons.download_outlined), title: Text('Export as text (.txt)'))),
                const PopupMenuItem(value: 'hand', child: ListTile(leading: Icon(Icons.gesture), title: Text('Write on a canvas in my handwriting'))),
              ],
              const PopupMenuItem(value: 'dup', child: ListTile(leading: Icon(Icons.copy_outlined), title: Text('Duplicate'))),
              const PopupMenuItem(value: 'zen', child: ListTile(leading: Icon(Icons.fullscreen), title: Text('Focus mode'))),
              n.trashed
                  ? const PopupMenuItem(value: 'restore', child: ListTile(leading: Icon(Icons.restore), title: Text('Restore from trash')))
                  : const PopupMenuItem(value: 'trash', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Move to trash'))),
            ],
          ),
        ],
      ]),
    );
    final meta = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
      child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Icon(Icons.folder_outlined, size: 16, color: cs.onSurface.withValues(alpha: .5)),
        DropdownButton<String>(
          value: n.folderId != null && st.folders.any((f) => f.id == n.folderId) ? n.folderId : '',
          isDense: true,
          underline: const SizedBox(),
          style: Theme.of(context).textTheme.bodyMedium!.copyWith(fontSize: 13, color: cs.onSurface.withValues(alpha: .7)),
          items: [
            const DropdownMenuItem(value: '', child: Text('No folder')),
            for (final f in st.folders) DropdownMenuItem(value: f.id, child: Text(f.name)),
            const DropdownMenuItem(value: '__new', child: Text('+ New folder…')),
          ],
          onChanged: (v) {
            if (v == '__new') {
              newFolderDialog(context, then: (f) {
                n.folderId = f.id;
                st.touch(n);
              });
              return;
            }
            n.folderId = (v == null || v.isEmpty) ? null : v;
            st.touch(n);
          },
        ),
        const SizedBox(width: 6),
        Icon(Icons.sell_outlined, size: 16, color: cs.onSurface.withValues(alpha: .5)),
        for (final t in n.tags)
          InputChip(
            label: Text('#$t', style: const TextStyle(fontSize: 12)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onDeleted: () {
              n.tags.remove(t);
              st.touch(n);
            },
          ),
        SizedBox(
          width: 120,
          child: TextField(
            controller: _tag,
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(hintText: 'Add tag…', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false, isDense: true),
            onSubmitted: (v) => _addTag(st, v),
            onChanged: (v) {
              if (v.endsWith(',')) _addTag(st, v);
            },
          ),
        ),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      header,
      if (!zen) meta,
      if (n.trashed)
        Container(
          color: cs.onSurface.withValues(alpha: .05),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(children: [
            const Expanded(child: Text('This note is in the trash.')),
            TextButton(onPressed: () => st.restore(n), child: const Text('Restore')),
            TextButton(
              onPressed: () async {
                if (await confirmDialog(context, 'Delete forever?', '“${n.displayTitle}” will be permanently deleted.', 'Delete')) st.deleteForever(n);
              },
              style: TextButton.styleFrom(foregroundColor: cs.error),
              child: const Text('Delete forever'),
            ),
          ]),
        ),
      Expanded(child: n.isCanvas ? CanvasEditor(note: n) : MdEditor(note: n)),
    ]);
  }
}

Future<void> exportNoteText(BuildContext context, Note n, String fmt) async {
  final st = AppScope.read(context);
  await st.flush();
  String body = n.content;
  if (fmt == 'md') {
    final head = '---\ntitle: "${n.displayTitle.replaceAll('"', r'\"')}"\ncreated: ${DateTime.fromMillisecondsSinceEpoch(n.createdAt).toUtc().toIso8601String()}\nupdated: ${DateTime.fromMillisecondsSinceEpoch(n.updatedAt).toUtc().toIso8601String()}\n${n.tags.isNotEmpty ? 'tags: [${n.tags.join(', ')}]\n' : ''}---\n\n';
    body = '$head${n.title.isNotEmpty ? '# ${n.title}\n\n' : ''}$body';
  } else {
    body = (n.title.isNotEmpty ? '${n.title}\n\n' : '') + markdownToPlain(body);
  }
  if (context.mounted) await saveBytes(context, '${safeName(n.displayTitle)}.$fmt', utf8.encode(body), fmt == 'md' ? 'text/markdown' : 'text/plain');
}

String markdownToPlain(String s) => s
    .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
    .replaceAllMapped(RegExp(r'\*\*([^*]+)\*\*'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'(^|\W)[*_]([^*_]+)[*_]'), (m) => '${m[1]}${m[2]}')
    .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '[image]')
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\(([^)]+)\)'), (m) => '${m[1]} (${m[2]})');

/// Canvas → typed note, after asking whether to keep the handwritten version.
Future<void> switchToTyped(BuildContext context, Note n) async {
  final st = AppScope.read(context);
  var keep = true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Switch to a typed note?'),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('All text on the pages becomes normal typed text you can edit with the keyboard. Drawings are kept as pictures in the note.'),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: keep,
              onChanged: (v) => set(() => keep = v!),
              title: const Text('Also keep the pen version as a separate note'),
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Switch'))],
      ),
    ),
  );
  if (ok != true) return;
  if (keep) await st.keepCopy(n, 'pen version');
  await st.canvasToTyped(n);
  if (context.mounted) toast(context, keep ? 'Switched to typed · pen version kept as a copy' : 'Switched to a typed note');
}

/// Typed note → canvas: the text goes on the pages as typed text boxes (in a
/// chosen font) or in the user's handwriting.
Future<void> switchToCanvas(BuildContext context, Note n) async {
  final st = AppScope.read(context);
  var keep = true;
  var how = 'typed';
  var font = n.font ?? st.settings.noteFont;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Switch to a canvas (pen) note?'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('The note becomes pages you can write and draw on. Its text is placed on the pages:'),
            RadioGroup<String>(
              groupValue: how,
              onChanged: (v) => set(() => how = v!),
              child: const Column(children: [
                RadioListTile(contentPadding: EdgeInsets.zero, value: 'typed', title: Text('As typed text'), subtitle: Text('Editable text boxes; change font and size any time')),
                RadioListTile(contentPadding: EdgeInsets.zero, value: 'hand', title: Text('In my handwriting')),
              ]),
            ),
            if (how == 'typed')
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final f in noteFonts.keys) ChoiceChip(label: fontLabel(f, size: 14), selected: font == f, onSelected: (_) => set(() => font = f)),
              ]),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: keep,
              onChanged: (v) => set(() => keep = v!),
              title: const Text('Also keep the typed version as a separate note'),
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Switch'))],
      ),
    ),
  );
  if (ok != true) return;
  if (keep) await st.keepCopy(n, 'typed version');
  // Queue the text before the switch, so the canvas finds it when it opens.
  final text = (n.title.isNotEmpty ? '${n.title}\n\n' : '') + markdownForCanvas(n.content);
  if (how == 'hand') {
    CanvasEditor.pendingText[n.id] = text;
  } else {
    CanvasEditor.pendingTyped[n.id] = (text, font);
  }
  await st.typedToCanvas(n);
}

Future<void> writeNoteOnCanvas(BuildContext context, Note n) async {
  final st = AppScope.read(context);
  final text = n.content
      .replaceAll(RegExp(r'```[\s\S]*?```'), '')
      .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
      .replaceAll(RegExp(r'^\s*[-*+]\s+\[[ xX]\]\s*', multiLine: true), '☐ ')
      .replaceAll(RegExp(r'^\s*[-*+]\s+', multiLine: true), '• ')
      .replaceAll(RegExp(r'\*\*|__|~~|==|`'), '')
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'^\|?\s*-{2,}.*$', multiLine: true), '')
      .replaceAll('|', '  ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  final c = await st.createNote(type: 'canvas', title: '${n.displayTitle} (handwritten)', folderId: n.folderId, tags: [...n.tags]);
  CanvasEditor.pendingText[c.id] = (n.title.isNotEmpty ? '${n.title}\n\n' : '') + text;
}
