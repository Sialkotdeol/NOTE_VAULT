import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../fonts.dart';
import '../gdrive.dart';
import '../exercise.dart';
import '../markdown.dart';
import '../models.dart';
import '../services.dart';
import '../state.dart';
import 'common.dart';
import 'profile.dart';
import 'shell.dart';

Future<T?> _sheet<T>(BuildContext context, String title, Widget Function(BuildContext, StateSetter) body, {double maxWidth = 760, List<Widget> Function(BuildContext)? actions}) {
  return showDialog<T>(
    context: context,
    builder: (c) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: MediaQuery.sizeOf(c).height * .88),
        child: StatefulBuilder(
          builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 8, 10),
              child: Row(children: [Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))), IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close))]),
            ),
            const Divider(),
            Flexible(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: body(c, set))),
            if (actions != null) ...[
              const Divider(),
              Padding(padding: const EdgeInsets.all(12), child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: actions(c))),
            ],
          ]),
        ),
      ),
    ),
  );
}

// ================================================================ palette
class _Cmd {
  final String label;
  final IconData icon;
  final String? keys;
  final void Function(BuildContext) run;
  _Cmd(this.label, this.icon, this.run, [this.keys]);
}

List<_Cmd> _commands(AppState st) => [
      _Cmd('New note', Icons.add, (c) => st.createNote(), '$modKey N'),
      _Cmd('New handwriting canvas', Icons.draw_outlined, (c) => st.createNote(type: 'canvas'), '$modKey ⇧ H'),
      _Cmd('Prompt → Custom Note', Icons.auto_awesome_outlined, showPromptNote, '$modKey ⇧ G'),
      _Cmd('Toggle focus / zen mode', Icons.fullscreen, (c) => st.toggleZen(), '$modKey ⇧ F'),
      _Cmd('Toggle dark / light theme', Icons.dark_mode_outlined, (c) {
        st.settings.theme = Theme.of(c).brightness == Brightness.dark ? 'light' : 'dark';
        st.saveSettings();
      }),
      _Cmd('Backup & Sync', Icons.cloud_sync_outlined, showBackup),
      _Cmd('Push to cloud', Icons.cloud_upload_outlined, (c) => runSync(c, 'push')),
      _Cmd('Pull from cloud', Icons.cloud_download_outlined, (c) => runSync(c, 'pull')),
      _Cmd('Export full backup (.json)', Icons.download_outlined, exportJson),
      _Cmd('Export encrypted backup (.nvault)', Icons.lock_outline, exportEncrypted),
      _Cmd('Import backup', Icons.upload_outlined, importBackup),
      _Cmd('My Handwriting profile', Icons.gesture, showProfile),
      _Cmd('New folder', Icons.create_new_folder_outlined, (c) => newFolderDialog(c)),
      _Cmd('Settings', Icons.settings_outlined, showSettings),
      _Cmd('Keyboard shortcuts', Icons.keyboard_outlined, showShortcutsHelp, '$modKey /'),
      _Cmd('Show trash', Icons.delete_outline, (c) => st.setFilter(const Filter('trash'))),
    ];

Future<void> showPalette(BuildContext context) async {
  final st = AppScope.read(context);
  final cmds = _commands(st);
  final ctl = TextEditingController();
  var sel = 0;
  final chosen = await showDialog<Object>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final q = ctl.text.trim().toLowerCase();
      final toks = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
      final notes = <(Note, double, String)>[];
      if (!q.startsWith('>')) {
        for (final n in st.notes.values) {
          if (n.trashed) continue;
          final title = n.displayTitle, body = n.isCanvas ? n.snippet : n.content, tags = n.allTags.join(' ');
          final hay = '$title $tags $body'.toLowerCase();
          if (toks.isNotEmpty && !toks.every((t) => hay.contains(t.replaceFirst('#', '')))) continue;
          var score = toks.fold<double>(0, (s, t) => s + (title.toLowerCase().contains(t) ? 10 : 0) + (tags.contains(t.replaceFirst('#', '')) ? 5 : 0)) + n.updatedAt / 1e13;
          var snip = '';
          if (toks.isNotEmpty) {
            final i = body.toLowerCase().indexOf(toks.first);
            if (i >= 0) snip = (i > 40 ? '…' : '') + body.substring(max0(i - 40), (i + 100).clamp(0, body.length)).replaceAll(RegExp(r'\s+'), ' ');
          }
          notes.add((n, score, snip.isEmpty ? n.snippet : snip));
        }
        notes.sort((a, b) => b.$2.compareTo(a.$2));
      }
      final cm = cmds.where((x) => toks.isEmpty || toks.every((t) => x.label.toLowerCase().contains(t.replaceFirst('>', '')))).toList();
      final items = <Object>[...notes.take(q.isEmpty ? 8 : 40).map((e) => e), ...cm.take(q.isEmpty ? 6 : 8)];
      if (q.isNotEmpty && !q.startsWith('>')) items.add('__new');
      if (sel >= items.length) sel = items.isEmpty ? 0 : items.length - 1;
      final cs = Theme.of(c).colorScheme;
      Widget hl(String s, TextStyle style) {
        if (toks.isEmpty) return Text(s, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
        final spans = <TextSpan>[];
        final low = s.toLowerCase();
        var pos = 0;
        while (pos < s.length) {
          var best = -1, len = 0;
          for (final t in toks) {
            final i = low.indexOf(t, pos);
            if (i >= 0 && (best < 0 || i < best)) {
              best = i;
              len = t.length;
            }
          }
          if (best < 0) {
            spans.add(TextSpan(text: s.substring(pos)));
            break;
          }
          spans.add(TextSpan(text: s.substring(pos, best)));
          spans.add(TextSpan(text: s.substring(best, best + len), style: const TextStyle(backgroundColor: Color(0x73FFD60A))));
          pos = best + len;
        }
        return Text.rich(TextSpan(style: style, children: spans), maxLines: 1, overflow: TextOverflow.ellipsis);
      }

      String? lastKind;
      final rows = <Widget>[];
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        final kind = it is _Cmd ? 'Commands' : (it == '__new' ? 'Create' : (q.isEmpty ? 'Recent' : 'Notes'));
        if (kind != lastKind) {
          rows.add(Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 4), child: Text(kind.toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: .8, color: cs.onSurface.withValues(alpha: .45)))));
          lastKind = kind;
        }
        final selected = i == sel;
        Widget content;
        if (it is (Note, double, String)) {
          content = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(it.$1.isCanvas ? Icons.draw_outlined : Icons.description_outlined, size: 18, color: cs.onSurface.withValues(alpha: .55)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [hl(it.$1.displayTitle, const TextStyle(fontWeight: FontWeight.w600)), hl(it.$3, TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: .6)))])),
          ]);
        } else if (it is _Cmd) {
          content = Row(children: [Icon(it.icon, size: 18, color: cs.onSurface.withValues(alpha: .55)), const SizedBox(width: 10), Expanded(child: hl(it.label, const TextStyle())), if (it.keys != null) Text(it.keys!, style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: .45)))]);
        } else {
          content = Row(children: [const Icon(Icons.add, size: 18), const SizedBox(width: 10), Expanded(child: Text('New note “${ctl.text.trim()}”'))]);
        }
        rows.add(Material(
          color: selected ? cs.primary.withValues(alpha: .12) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(borderRadius: BorderRadius.circular(8), onTap: () => Navigator.pop(c, it), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), child: content)),
        ));
      }
      return Dialog(
        alignment: const Alignment(0, -.6),
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 620, maxHeight: MediaQuery.sizeOf(c).height * .7),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Focus(
              onKeyEvent: (_, e) {
                if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
                if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
                  set(() => sel = (sel + 1).clamp(0, items.isEmpty ? 0 : items.length - 1));
                  return KeyEventResult.handled;
                }
                if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
                  set(() => sel = (sel - 1).clamp(0, items.isEmpty ? 0 : items.length - 1));
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TextField(
                controller: ctl,
                autofocus: true,
                style: const TextStyle(fontSize: 17),
                decoration: const InputDecoration(hintText: 'Search notes or type a command…', prefixIcon: Icon(Icons.search), border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false, contentPadding: EdgeInsets.all(16)),
                onChanged: (_) => set(() => sel = 0),
                onSubmitted: (_) {
                  if (items.isNotEmpty) Navigator.pop(c, items[sel]);
                },
              ),
            ),
            const Divider(),
            Flexible(child: rows.isEmpty ? const Padding(padding: EdgeInsets.all(30), child: Hint('No results')) : ListView(shrinkWrap: true, padding: const EdgeInsets.all(6), children: rows)),
          ]),
        ),
      );
    }),
  );
  if (!context.mounted || chosen == null) return;
  if (chosen is (Note, double, String)) {
    st.open(chosen.$1.id);
  } else if (chosen is _Cmd) {
    chosen.run(context);
  } else if (chosen == '__new') {
    st.createNote(title: ctl.text.trim());
  }
}

int max0(int v) => v < 0 ? 0 : v;

void showShortcutsHelp(BuildContext context) {
  final k = modKey;
  final rows = [
    ['$k N  ·  Alt N', 'New note'], ['$k ⇧ H', 'New handwriting canvas'], ['$k ⇧ G', 'Prompt → Custom Note'], ['$k K', 'Search & commands'],
    ['$k ⇧ F', 'Focus / zen mode'], ['$k E', 'Cycle edit / split / preview'], ['$k S', 'Save now'], ['$k B / I', 'Bold / italic'], ['$k L', 'Checklist item'],
    ['Tab / ⇧ Tab', 'Indent / outdent'], ['Alt ↑ / ↓', 'Previous / next note'], ['$k Z / $k ⇧ Z', 'Canvas undo / redo'], ['P · H · E · V', 'Canvas pen · highlighter · eraser · select'],
    ['Delete', 'Delete canvas selection'], ['Esc', 'Close dialog / exit focus'],
  ];
  _sheet(context, 'Keyboard shortcuts', maxWidth: 520, (c, _) => Table(columnWidths: const {0: IntrinsicColumnWidth()}, children: [
        for (final r in rows)
          TableRow(children: [
            Padding(padding: const EdgeInsets.fromLTRB(0, 5, 18, 5), child: Text(r[0], style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5))),
            Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(r[1])),
          ]),
      ]));
}

// ================================================================ prompt → note
Future<void> showPromptNote(BuildContext context) async {
  final st = AppScope.read(context);
  final ai = AiClient(st.settings.ai);
  final ctl = TextEditingController();
  var useAI = ai.ready;
  GeneratedNote? result;
  var busy = false;
  const examples = ['build log for my homelab server with errors, fixes and timings', 'study notes on organic chemistry chapter 4', 'rough poetry ideas about the ocean at night', 'weekly habit tracker for sleep, water and reading', 'meeting notes for the design review', 'recipe for my grandma’s dal'];
  final created = await _sheet<GeneratedNote>(context, 'Prompt → Custom Note', (c, set) {
    Future<void> gen() async {
      if (ctl.text.trim().isEmpty) return;
      set(() => busy = true);
      try {
        result = await generateNote(ctl.text, useAI ? ai : null);
      } catch (e) {
        if (c.mounted) toast(c, 'AI failed: ${e.toString().replaceFirst('Exception: ', '')} — used offline generator', error: true, ms: 4000);
        result = generateOfflineNote(ctl.text);
      }
      set(() => busy = false);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(controller: ctl, autofocus: true, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Describe the note you need', hintText: 'e.g. build log for my 3D printer firmware with errors, fixes and print timings'), onSubmitted: (_) => gen()),
      const SizedBox(height: 10),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final e in examples)
          ActionChip(
            label: Text(e, style: const TextStyle(fontSize: 12)),
            visualDensity: VisualDensity.compact,
            onPressed: () {
              ctl.text = e;
              gen();
            },
          ),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Checkbox(value: useAI, onChanged: ai.ready ? (v) => set(() => useAI = v!) : null),
        Expanded(child: Text(ai.ready ? 'Use AI (${st.settings.ai.provider})' : 'Use AI — add a key in Settings to enable', style: const TextStyle(fontSize: 13))),
        FilledButton.tonalIcon(onPressed: busy ? null : gen, icon: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome, size: 18), label: Text(result == null ? 'Generate' : 'Regenerate')),
      ]),
      if (result != null) ...[
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(border: Border.all(color: Theme.of(c).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(result!.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            Hint(result!.source == 'ai' ? 'Generated with AI' : 'Generated offline'),
            MarkdownView(source: result!.content, fontSize: 14, scroll: false, padding: const EdgeInsets.only(top: 8)),
          ]),
        ),
      ],
    ]);
  }, actions: (c) => [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, result), child: const Text('Create note'))]);
  if (created != null) await st.createNote(title: created.title, content: created.content, tags: created.tags);
}

// ================================================================ settings
Future<void> showSettings(BuildContext context) {
  final st = AppScope.read(context);
  final s = st.settings, a = s.ai;
  final key = TextEditingController(text: a.key), model = TextEditingController(text: a.model), vision = TextEditingController(text: a.visionModel), base = TextEditingController(text: a.baseUrl);
  var test = '';
  return _sheet(context, 'Settings', (c, set) {
    final d = aiDefaults[a.provider] ?? aiDefaults['openai']!;
    void save() => st.saveSettings();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Section('Appearance & editor', [
        Row(children: [
          const SizedBox(width: 130, child: Text('Theme')),
          DropdownButton<String>(value: s.theme, items: const [DropdownMenuItem(value: 'system', child: Text('Match system')), DropdownMenuItem(value: 'light', child: Text('Light')), DropdownMenuItem(value: 'dark', child: Text('Dark'))], onChanged: (v) => set(() {
                s.theme = v!;
                save();
              })),
        ]),
        Row(children: [
          const SizedBox(width: 130, child: Text('App font')),
          DropdownButton<String>(value: s.appFont, items: [for (final f in noteFonts.keys) DropdownMenuItem(value: f, child: fontLabel(f))], onChanged: (v) => set(() {
                s.appFont = v!;
                save();
              })),
        ]),
        Row(children: [
          const SizedBox(width: 130, child: Text('Note font')),
          DropdownButton<String>(value: s.noteFont, items: [for (final f in noteFonts.keys) DropdownMenuItem(value: f, child: fontLabel(f))], onChanged: (v) => set(() {
                s.noteFont = v!;
                save();
              })),
        ]),
        const Hint('Each note can also have its own font: Aa in the note toolbar. On canvas pages, use the T (Text) tool.'),
        Row(children: [
          const SizedBox(width: 130, child: Text('Note text size')),
          DropdownButton<double>(value: s.fontSize, items: [for (final v in ({13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 20.0, 22.0, 24.0, 28.0, s.fontSize}.toList()..sort())) DropdownMenuItem(value: v, child: Text('${v.round()}'))], onChanged: (v) => set(() {
                s.fontSize = v!;
                save();
              })),
        ]),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: s.fingerDraw, onChanged: (v) => set(() {
              s.fingerDraw = v;
              save();
            }), title: const Text('Draw with finger on touch screens'), subtitle: const Text('Once a stylus is used, fingers switch to scrolling automatically.')),
        Row(children: [
          const SizedBox(width: 130, child: Text('Stylus button')),
          Expanded(
            child: DropdownButton<String>(
              isExpanded: true,
              value: s.penButton,
              items: const [
                DropdownMenuItem(value: 'eraser', child: Text('Hold to erase')),
                DropdownMenuItem(value: 'hl', child: Text('Hold to highlight')),
                DropdownMenuItem(value: 'select', child: Text('Hold to select / move')),
                DropdownMenuItem(value: 'off', child: Text('Do nothing')),
              ],
              onChanged: (v) => set(() {
                s.penButton = v!;
                save();
              }),
            ),
          ),
        ]),
        const Hint('Holding the side button switches tools while you write. Clicking it while the pen hovers toggles that tool on and off. A second button, if there is one, gives the eraser (or the highlighter when the first button erases). The eraser end of the pen always erases.'),
      ]),
      Section('AI assist', icon: Icons.auto_awesome_outlined, trailing: const Hint('optional · off by default'), [
        SwitchListTile(contentPadding: EdgeInsets.zero, value: a.enabled, onChanged: (v) => set(() {
              a.enabled = v;
              save();
            }), title: const Text('Enable AI features'), subtitle: const Text('Custom note generation, handwriting OCR, tidy text')),
        Row(children: [
          const SizedBox(width: 130, child: Text('Provider')),
          Expanded(
            child: DropdownButton<String>(isExpanded: true, value: a.provider, items: const [DropdownMenuItem(value: 'gemini', child: Text('Google Gemini (free tier)')), DropdownMenuItem(value: 'groq', child: Text('Groq (free tier)')), DropdownMenuItem(value: 'openai', child: Text('OpenAI-compatible endpoint'))], onChanged: (v) => set(() {
                  a.provider = v!;
                  a.model = a.visionModel = '';
                  model.clear();
                  vision.clear();
                  save();
                })),
          ),
        ]),
        TextField(controller: key, obscureText: true, decoration: const InputDecoration(labelText: 'API key (stored only on this device)'), onChanged: (v) {
          a.key = v.trim();
          save();
        }),
        TextField(controller: model, decoration: InputDecoration(labelText: 'Text model', hintText: d.$1), onChanged: (v) {
          a.model = v.trim();
          save();
        }),
        TextField(controller: vision, decoration: InputDecoration(labelText: 'Vision model (for OCR)', hintText: d.$2), onChanged: (v) {
          a.visionModel = v.trim();
          save();
        }),
        if (a.provider == 'openai')
          TextField(controller: base, decoration: const InputDecoration(labelText: 'Base URL', hintText: 'https://api.openai.com/v1 (or OpenRouter, a local Ollama/LM Studio server…)'), onChanged: (v) {
            a.baseUrl = v.trim();
            save();
          }),
        Row(children: [
          OutlinedButton(
            onPressed: () async {
              set(() => test = 'Testing…');
              try {
                final r = await AiClient(a).call(prompt: 'Reply with exactly: OK', force: true);
                set(() => test = 'Connected ✓ ${r.length > 40 ? r.substring(0, 40) : r}');
              } catch (e) {
                set(() => test = 'Failed: ${e.toString().replaceFirst('Exception: ', '')}');
              }
            },
            child: const Text('Test connection'),
          ),
          const SizedBox(width: 10),
          Expanded(child: Hint(test)),
        ]),
        const Hint('Free keys: Gemini at aistudio.google.com/apikey · Groq at console.groq.com/keys. Your key stays on this device, is never put in backups or sync, and is only sent to the provider you choose. Without a key (or offline) everything still works — note generation uses the built-in offline generator. Leave model fields blank for the defaults.'),
      ]),
      Section('Data', [
        Hint('NoteVault $appVersion · data stored at ${st.store.location}. No tracking, no ads.'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(onPressed: () {
            Navigator.pop(c);
            showBackup(context);
          }, icon: const Icon(Icons.cloud_sync_outlined, size: 18), label: const Text('Backup & Sync…')),
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: Theme.of(c).colorScheme.error),
            onPressed: () async {
              if (!await confirmDialog(c, 'Erase everything?', 'All notes, canvases, images, folders, your handwriting profile and settings on this device will be deleted. Export a backup first if you need one.', 'Erase all')) return;
              await st.wipe();
              if (c.mounted) Navigator.pop(c);
            },
            child: const Text('Erase all data on this device'),
          ),
        ]),
      ]),
    ]);
  });
}

// ================================================================ backup & sync
Future<void> exportJson(BuildContext context) async {
  final st = AppScope.read(context);
  try {
    final d = await st.exportData();
    if (context.mounted) await saveBytes(context, 'notevault-backup-${todayISO()}.json', utf8.encode(jsonEncode(d)), 'application/json');
  } catch (e) {
    if (context.mounted) await showError(context, 'Export failed', e);
  }
}

/// A message box (not a toast, which can hide behind an open panel).
Future<void> showError(BuildContext context, String title, Object e) => showDialog(
      context: context,
      builder: (c) => AlertDialog(title: Text(title), content: Text('$e'), actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))]),
    );

/// Only the handwriting exercise note, in the backup format, for the
/// handwriting AI on a computer. No other notes leave the device.
Future<void> exportExercise(BuildContext context) async {
  final st = AppScope.read(context);
  await st.flush();
  final ex = st.notes.values.where((n) => n.isCanvas && !n.trashed && n.title == exerciseTitle).toList();
  if (ex.isEmpty) {
    if (context.mounted) toast(context, 'Do the handwriting exercise first', error: true);
    return;
  }
  try {
    final d = {'app': 'NoteVault', 'version': 1, 'exportedAt': DateTime.now().toUtc().toIso8601String(), 'notes': [ex.first.toJson()]};
    if (context.mounted) await saveBytes(context, 'handwriting-exercise-${todayISO()}.json', utf8.encode(jsonEncode(d)), 'application/json');
  } catch (e) {
    if (context.mounted) await showError(context, 'Export failed', e);
  }
}

Future<void> exportEncrypted(BuildContext context) async {
  final st = AppScope.read(context);
  final pass = await passwordDialog(context, 'Encrypt backup', confirm: true);
  if (pass == null || !context.mounted) return;
  toast(context, 'Encrypting…');
  final txt = await Vault.encrypt(jsonEncode(await st.exportData()), pass);
  if (context.mounted) await saveBytes(context, 'notevault-backup-${todayISO()}.nvault', utf8.encode(txt), 'application/octet-stream');
}

Future<void> importBackup(BuildContext context) async {
  final st = AppScope.read(context);
  final files = await pickFiles(extensions: ['json', 'nvault']);
  if (files.isEmpty || !context.mounted) return;
  try {
    final d = await AppState.parseBackup(utf8.decode(files.first.bytes), (t) => passwordDialog(context, t));
    if (d == null || !context.mounted) return;
    final mode = await choiceDialog(context, 'Import backup',
        '${files.first.name} contains ${(d['notes'] as List).length} notes and ${((d['folders'] as List?) ?? []).length} folders.\n\nMerge keeps your notes and adds/updates from the backup (newest edit wins).\nOverwrite replaces everything on this device.',
        [('Cancel', ''), ('Overwrite', 'overwrite'), ('Merge', 'merge')]);
    if (mode == null || mode.isEmpty) return;
    await st.applyData(d, mode);
    if (context.mounted) toast(context, 'Imported ($mode)');
  } catch (e) {
    if (context.mounted) toast(context, e.toString().replaceFirst('Exception: ', ''), error: true, ms: 4000);
  }
}

Future<void> importTextNotes(BuildContext context) async {
  final st = AppScope.read(context);
  final files = await pickFiles(extensions: ['md', 'markdown', 'txt'], multiple: true);
  for (final f in files) {
    var body = utf8.decode(f.bytes, allowMalformed: true);
    final fm = RegExp(r'^---\n[\s\S]*?\n---\n+').firstMatch(body);
    if (fm != null) body = body.substring(fm.end);
    var title = f.name.replaceFirst(RegExp(r'\.(md|markdown|txt)$', caseSensitive: false), '');
    final hm = RegExp(r'^#\s+(.+)\n+').firstMatch(body);
    if (hm != null) {
      title = hm.group(1)!;
      body = body.substring(hm.end);
    }
    await st.createNote(title: title, content: body);
  }
  if (files.isNotEmpty && context.mounted) toast(context, 'Imported ${files.length} file(s)');
}

Future<void> runSync(BuildContext context, String kind) async {
  final st = AppScope.read(context);
  try {
    final msg = await st.sync(kind, (t, b, ch) => choiceDialog(context, t, b, ch), (t) => passwordDialog(context, t));
    if (context.mounted) toast(context, msg);
  } catch (e) {
    var m = e.toString().replaceFirst('Exception: ', '');
    if (m.contains('SocketException') || m.contains('ClientException') || m.contains('Failed host lookup')) m = 'Network error — are you online? ($m)';
    if (context.mounted) toast(context, m, error: true, ms: 5000);
  }
}

Future<void> showBackup(BuildContext context) {
  final st = AppScope.read(context);
  final c0 = st.settings.sync;
  final n = st.current;
  final tok = TextEditingController(text: c0.gistToken), gid = TextEditingController(text: c0.gistId), url = TextEditingController(text: c0.davUrl), user = TextEditingController(text: c0.davUser), pass = TextEditingController(text: c0.davPass), ph = TextEditingController(text: c0.passphrase);
  return _sheet(context, 'Backup & Sync', (c, set) {
    final sc = st.settings.sync;
    void save() => st.saveSettings();
    return ListenableBuilder(
      listenable: st,
      builder: (c, _) {
        gid.text = sc.gistId;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Section('Full backup', icon: Icons.download_outlined, [
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(onPressed: () => exportJson(context), child: const Text('Export .json')),
              OutlinedButton.icon(onPressed: () => exportEncrypted(context), icon: const Icon(Icons.lock_outline, size: 18), label: const Text('Export encrypted .nvault')),
              FilledButton.icon(onPressed: () => importBackup(context), icon: const Icon(Icons.upload_outlined, size: 18), label: const Text('Import backup…')),
            ]),
            const Hint('Backups include every note, folder, image, canvas page and your handwriting profile. API keys and sync tokens are never included. Backup files work with the NoteVault web version too.'),
          ]),
          Section('Single note', icon: Icons.description_outlined, [
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (n != null && !n.isCanvas) ...[
                OutlinedButton(onPressed: () => exportNoteText(context, n, 'md'), child: const Text('Export current note .md')),
                OutlinedButton(onPressed: () => exportNoteText(context, n, 'txt'), child: const Text('Export current note .txt')),
              ],
              if (n == null) const Hint('Open a note to export it. Canvas pages export from the canvas toolbar.'),
              OutlinedButton(onPressed: () => importTextNotes(context), child: const Text('Import .md / .txt files…')),
            ]),
          ]),
          Section('Cloud sync', icon: Icons.cloud_sync_outlined, trailing: const Hint('optional · free'), [
            Row(children: [
              const SizedBox(width: 90, child: Text('Provider')),
              Expanded(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: sc.provider,
                  items: const [DropdownMenuItem(value: 'none', child: Text('Off')), DropdownMenuItem(value: 'gdrive', child: Text('Google Drive (automatic)')), DropdownMenuItem(value: 'gist', child: Text('GitHub Gist (free GitHub account)')), DropdownMenuItem(value: 'webdav', child: Text('WebDAV (Nextcloud, Koofr, self-hosted…)'))],
                  onChanged: (v) => set(() {
                    sc.provider = v!;
                    if (v == 'gdrive') sc.encrypt = true;
                    save();
                    st.startAutoSync();
                  }),
                ),
              ),
            ]),
            if (sc.provider == 'gist') ...[
              TextField(controller: tok, obscureText: true, decoration: const InputDecoration(labelText: 'Personal access token (gist scope)'), onChanged: (v) {
                sc.gistToken = v.trim();
                save();
              }),
              TextField(controller: gid, decoration: const InputDecoration(labelText: 'Gist ID (auto-filled)'), onChanged: (v) {
                sc.gistId = v.trim();
                save();
              }),
              const Hint('Create a token at github.com → Settings → Developer settings → Tokens with only the gist permission. Use the same token on every device; NoteVault finds its secret gist automatically. Secret gists are unlisted, not private — turn on encryption below.'),
            ],
            if (sc.provider == 'webdav') ...[
              TextField(controller: url, decoration: const InputDecoration(labelText: 'File URL', hintText: 'https://cloud.example.com/remote.php/dav/files/me/notevault.json'), onChanged: (v) {
                sc.davUrl = v.trim();
                save();
              }),
              TextField(controller: user, decoration: const InputDecoration(labelText: 'Username'), onChanged: (v) {
                sc.davUser = v.trim();
                save();
              }),
              TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password / app password'), onChanged: (v) {
                sc.davPass = v;
                save();
              }),
            ],
            if (sc.provider == 'gdrive') ...[
              if (!GDrive.configured)
                const Hint('Google sign-in is not set up in this build yet: the Google client IDs go in lib/google_config.dart (see GOOGLE_DRIVE_SETUP.md).'),
              TextField(controller: ph, obscureText: true, decoration: const InputDecoration(labelText: 'Sync passphrase (same on every device)'), onChanged: (v) {
                sc.passphrase = v;
                save();
                st.scheduleAutoSync();
              }),
              const Hint('Notes are encrypted with this passphrase before they leave the device, so Google only stores scrambled data. Use the same passphrase on every device. If you forget it, the Drive copy cannot be opened (the notes on your devices are unaffected).'),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (!sc.gdriveConnected)
                  FilledButton.icon(
                    onPressed: GDrive.configured && !st.syncBusy
                        ? () async {
                            try {
                              await st.connectDrive();
                              if (context.mounted) toast(context, 'Connected to Google Drive ✓');
                            } catch (e) {
                              if (context.mounted) toast(context, e.toString().replaceFirst('Exception: ', ''), error: true, ms: 5000);
                            }
                          }
                        : null,
                    icon: const Icon(Icons.login, size: 18),
                    label: const Text('Connect Google Drive'),
                  )
                else ...[
                  FilledButton.icon(
                    onPressed: st.syncBusy
                        ? null
                        : () async {
                            final m = await st.autoSync();
                            if (context.mounted) toast(context, m, error: st.syncError.isNotEmpty);
                          },
                    icon: const Icon(Icons.sync, size: 18),
                    label: const Text('Sync now'),
                  ),
                  OutlinedButton(onPressed: st.syncBusy ? null : () => st.disconnectDrive(), child: const Text('Disconnect')),
                ],
                Hint(st.syncBusy ? st.syncMessage : (sc.lastSyncAt > 0 ? 'Last synced ${fmtDate(sc.lastSyncAt, long: true)}' : 'Never synced')),
              ]),
              if (st.syncError.isNotEmpty) Text(st.syncError, style: TextStyle(color: Theme.of(c).colorScheme.error)),
              const Hint('Syncs by itself: when the app opens, a few seconds after you edit, every minute while it is open, and when you switch away. Notes live in a hidden NoteVault folder in your Google Drive that other apps cannot see. If one note is edited on two devices, the newest edit wins.'),
            ],
            if (sc.provider == 'gist' || sc.provider == 'webdav') ...[
              SwitchListTile(contentPadding: EdgeInsets.zero, value: sc.encrypt, onChanged: (v) => set(() {
                    sc.encrypt = v;
                    save();
                  }), title: const Text('End-to-end encrypt the synced file (AES-GCM)')),
              if (sc.encrypt)
                TextField(controller: ph, obscureText: true, decoration: const InputDecoration(labelText: 'Sync passphrase (same on every device)', hintText: 'leave blank to be asked each time'), onChanged: (v) {
                  sc.passphrase = v;
                  save();
                }),
              Row(children: [
                OutlinedButton.icon(onPressed: st.syncBusy ? null : () => runSync(context, 'pull'), icon: const Icon(Icons.cloud_download_outlined, size: 18), label: const Text('Pull')),
                const SizedBox(width: 8),
                FilledButton.icon(onPressed: st.syncBusy ? null : () => runSync(context, 'push'), icon: const Icon(Icons.cloud_upload_outlined, size: 18), label: const Text('Push')),
                const SizedBox(width: 12),
                Expanded(child: Hint(st.syncBusy ? st.syncMessage : (sc.lastSyncAt > 0 ? 'Last synced ${fmtDate(sc.lastSyncAt, long: true)}' : 'Never synced'))),
              ]),
              const Hint('Push uploads this device’s notes; Pull downloads the cloud copy. If both sides changed since the last sync you get a conflict warning and can merge (newest edit per note wins) or pick one side.'),
            ],
          ]),
          Section('Storage on this device', [Hint('Notes are saved at ${st.store.location}. Keep regular backups.')]),
        ]);
      },
    );
  });
}
