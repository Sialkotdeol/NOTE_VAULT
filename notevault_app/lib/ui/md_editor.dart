import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../markdown.dart';
import '../models.dart';
import '../state.dart';
import 'common.dart';

/// Continues lists/checklists on Enter; Enter on an empty item ends the list.
class ListContinuation extends TextInputFormatter {
  static final _re = RegExp(r'^(\s*)([-*+]|(\d+)([.)]))\s+(\[[ xX]\]\s+)?');
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue nw) {
    final pos = nw.selection.baseOffset;
    if (nw.text.length != old.text.length + 1 || !nw.selection.isCollapsed || pos < 1 || nw.text[pos - 1] != '\n' || old.selection.start != pos - 1) return nw;
    final ls = pos - 2 < 0 ? 0 : nw.text.lastIndexOf('\n', pos - 2) + 1;
    final line = nw.text.substring(ls, pos - 1);
    final m = _re.firstMatch(line);
    if (m == null) return nw;
    if (line.trim() == m.group(0)!.trim()) {
      final t = nw.text.replaceRange(ls, pos, '');
      return TextEditingValue(
        text: t,
        selection: TextSelection.collapsed(offset: ls),
      );
    }
    final bullet = m.group(3) != null ? '${int.parse(m.group(3)!) + 1}${m.group(4)}' : m.group(2)!;
    final ins = '${m.group(1)}$bullet ${m.group(5) != null ? '[ ] ' : ''}';
    return TextEditingValue(
      text: nw.text.replaceRange(pos, pos, ins),
      selection: TextSelection.collapsed(offset: pos + ins.length),
    );
  }
}

class MdEditor extends StatefulWidget {
  final Note note;
  const MdEditor({super.key, required this.note});
  @override
  State<MdEditor> createState() => _MdEditorState();
}

class _MdEditorState extends State<MdEditor> {
  late final TextEditingController _ctl = TextEditingController(text: widget.note.content);
  final _focus = FocusNode();
  final _edScroll = ScrollController(), _pvScroll = ScrollController();
  Timer? _pv;
  String _preview = '';

  @override
  void initState() {
    super.initState();
    _preview = widget.note.content;
    _edScroll.addListener(_syncScroll);
  }

  @override
  void dispose() {
    _pv?.cancel();
    _ctl.dispose();
    _focus.dispose();
    _edScroll.dispose();
    _pvScroll.dispose();
    super.dispose();
  }

  void _syncScroll() {
    if (!_pvScroll.hasClients || !_edScroll.hasClients) return;
    final max = _edScroll.position.maxScrollExtent;
    if (max <= 0) return;
    _pvScroll.jumpTo((_edScroll.offset / max * _pvScroll.position.maxScrollExtent).clamp(0, _pvScroll.position.maxScrollExtent));
  }

  void _changed() {
    final n = widget.note;
    if (n.trashed) return;
    n.content = _ctl.text;
    AppScope.read(context).touch(n);
    _pv?.cancel();
    _pv = Timer(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => _preview = _ctl.text);
    });
  }

  void _setText(String t, TextSelection sel) {
    _ctl.value = TextEditingValue(text: t, selection: sel);
    _changed();
  }

  void _wrap(String before, String after, String placeholder) {
    final v = _ctl.value;
    final s = v.selection.isValid ? v.selection.start : v.text.length, e = v.selection.isValid ? v.selection.end : v.text.length;
    final sel = s == e ? placeholder : v.text.substring(s, e);
    final t = v.text.replaceRange(s, e, '$before$sel$after');
    _setText(t, s == e ? TextSelection(baseOffset: s + before.length, extentOffset: s + before.length + sel.length) : TextSelection.collapsed(offset: s + before.length + sel.length + after.length));
    _focus.requestFocus();
  }

  void _prefix(String p) {
    final v = _ctl.value;
    final s = v.selection.isValid ? v.selection.start : v.text.length, e = v.selection.isValid ? v.selection.end : v.text.length;
    final ls = s == 0 ? 0 : v.text.lastIndexOf('\n', s - 1) + 1;
    var le = v.text.indexOf('\n', e);
    if (le < 0) le = v.text.length;
    final lines = v.text.substring(ls, le).split('\n');
    final all = lines.every((l) => l.startsWith(p));
    final out = lines.map((l) => all ? l.substring(p.length) : '$p$l').join('\n');
    _setText(v.text.replaceRange(ls, le, out), TextSelection(baseOffset: ls, extentOffset: ls + out.length));
    _focus.requestFocus();
  }

  void _insert(String t) {
    final v = _ctl.value;
    final s = v.selection.isValid ? v.selection.start : v.text.length, e = v.selection.isValid ? v.selection.end : v.text.length;
    _setText(v.text.replaceRange(s, e, t), TextSelection.collapsed(offset: s + t.length));
    _focus.requestFocus();
  }

  Future<void> _image() async {
    final st = AppScope.read(context);
    final files = await pickFiles(image: true, multiple: true);
    var t = '';
    for (final f in files) {
      final ext = f.name.split('.').last.toLowerCase();
      final id = await st.storeAttachment(f.bytes, f.name, 'image/${ext == 'jpg' ? 'jpeg' : ext}');
      t += '\n![${f.name.replaceAll(RegExp(r'[\[\]]'), '')}](att:$id)\n';
    }
    if (t.isNotEmpty) _insert(t);
  }

  void _md(String a) {
    if (widget.note.trashed) return;
    final st = AppScope.read(context);
    if (st.settings.editorMode == 'preview') _mode(st, MediaQuery.sizeOf(context).width > 900 ? 'split' : 'edit');
    switch (a) {
      case 'bold':
        _wrap('**', '**', 'bold');
      case 'italic':
        _wrap('*', '*', 'italic');
      case 'h':
        _prefix('## ');
      case 'ul':
        _prefix('- ');
      case 'task':
        _prefix('- [ ] ');
      case 'quote':
        _prefix('> ');
      case 'code':
        _wrap('\n```\n', '\n```\n', 'code');
      case 'link':
        _wrap('[', '](https://)', 'link text');
      case 'table':
        _insert('\n| Column | Column | Column |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |\n');
      case 'image':
        _image();
    }
  }

  void _mode(AppState st, String m) {
    st.settings.editorMode = m;
    st.saveSettings();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.tab) {
      final v = _ctl.value;
      final shift = HardwareKeyboard.instance.isShiftPressed;
      final s = v.selection.start, en = v.selection.end;
      if (s < 0) return KeyEventResult.handled;
      if (s != en || shift) {
        final ls = s == 0 ? 0 : v.text.lastIndexOf('\n', s - 1) + 1;
        final block = v.text.substring(ls, en);
        final out = shift ? block.replaceAll(RegExp(r'^( {1,2}|\t)', multiLine: true), '') : block.replaceAll(RegExp(r'^', multiLine: true), '  ');
        _setText(v.text.replaceRange(ls, en, out), TextSelection(baseOffset: ls, extentOffset: ls + out.length));
      } else {
        _insert('  ');
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _image0(String src, String alt) {
    final st = AppScope.read(context);
    if (src.startsWith('att:')) {
      return FutureBuilder<Uint8List?>(
        future: st.attachment(src.substring(4)),
        builder: (_, s) => s.data == null || s.data!.isEmpty
            ? Hint(s.connectionState == ConnectionState.done ? '[missing image: $alt]' : '…')
            : ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.memory(s.data!, fit: BoxFit.contain),
              ),
      );
    }
    if (src.startsWith('http')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.network(src, errorBuilder: (_, _, _) => Hint('[image: $alt]')),
      );
    }
    return Hint('[image: $alt]');
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final n = widget.note;
    return LayoutBuilder(
      builder: (context, box) {
        final canSplit = box.maxWidth >= 760;
        var mode = st.settings.editorMode;
        if (mode == 'split' && !canSplit) mode = 'edit';
        final fs = st.settings.fontSize;
        final editor = Focus(
          onKeyEvent: _onKey,
          child: CallbackShortcuts(
            bindings: {
              for (final meta in [false, true]) ...{
                SingleActivator(LogicalKeyboardKey.keyB, control: !meta, meta: meta): () => _md('bold'),
                SingleActivator(LogicalKeyboardKey.keyI, control: !meta, meta: meta): () => _md('italic'),
                SingleActivator(LogicalKeyboardKey.keyL, control: !meta, meta: meta): () => _md('task'),
                SingleActivator(LogicalKeyboardKey.keyE, control: !meta, meta: meta): () {
                  final order = canSplit ? ['edit', 'split', 'preview'] : ['edit', 'preview'];
                  _mode(st, order[(order.indexOf(mode) + 1) % order.length]);
                },
              },
            },
            child: TextField(
              controller: _ctl,
              focusNode: _focus,
              scrollController: _edScroll,
              readOnly: n.trashed,
              maxLines: null,
              expands: true,
              keyboardType: TextInputType.multiline,
              textAlignVertical: TextAlignVertical.top,
              inputFormatters: [ListContinuation()],
              style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: const ['Menlo', 'Consolas', 'Courier New'], fontSize: fs - 1, height: 1.65),
              decoration: const InputDecoration(
                hintText: 'Start writing… Markdown supported.',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.fromLTRB(22, 18, 22, 48),
              ),
              onChanged: (_) => _changed(),
            ),
          ),
        );
        final preview = MarkdownView(
          source: mode == 'preview' ? _ctl.text : _preview,
          fontSize: fs,
          controller: _pvScroll,
          onToggleTask: n.trashed
              ? null
              : (line) {
                  _ctl.text = toggleTaskLine(_ctl.text, line);
                  _changed();
                  setState(() => _preview = _ctl.text);
                },
          onTag: (t) => st.setFilter(Filter('tag', t)),
          onLink: (u) => openLink(context, u),
          imageBuilder: _image0,
        );
        final words = RegExp(r"[\p{L}\p{N}']+", unicode: true).allMatches(_ctl.text).length;
        final tasks = RegExp(r'^\s*[-*+] \[[ xX]\]', multiLine: true).allMatches(_ctl.text).length;
        final done = RegExp(r'^\s*[-*+] \[[xX]\]', multiLine: true).allMatches(_ctl.text).length;
        final muted = TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: .45));
        final compact = box.maxWidth < 600;
        Widget seg(String m, IconData ic, String l) => Tooltip(
          message: l,
          child: InkWell(
            onTap: () => _mode(st, m),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 10, vertical: compact ? 7 : 5),
              color: mode == m ? cs.primary.withValues(alpha: .13) : null,
              child: Row(
                children: [
                  Icon(ic, size: 15, color: mode == m ? cs.primary : cs.onSurface.withValues(alpha: .6)),
                  if (!compact) ...[
                    const SizedBox(width: 5),
                    Text(
                      l,
                      style: TextStyle(fontSize: 12.5, fontWeight: mode == m ? FontWeight.w600 : null, color: mode == m ? cs.primary : cs.onSurface.withValues(alpha: .6)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!st.zen)
              Container(
                decoration: BoxDecoration(
                  border: Border.symmetric(horizontal: BorderSide(color: cs.outlineVariant)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            TB(Icons.format_bold, 'Bold ($modKey+B)', () => _md('bold')),
                            TB(Icons.format_italic, 'Italic ($modKey+I)', () => _md('italic')),
                            TB(Icons.title, 'Heading', () => _md('h')),
                            TB(Icons.format_list_bulleted, 'Bullet list', () => _md('ul')),
                            TB(Icons.checklist, 'Checklist ($modKey+L)', () => _md('task')),
                            TB(Icons.format_quote_outlined, 'Quote', () => _md('quote')),
                            TB(Icons.code, 'Code block', () => _md('code')),
                            TB(Icons.link, 'Link', () => _md('link')),
                            TB(Icons.table_chart_outlined, 'Table', () => _md('table')),
                            TB(Icons.image_outlined, 'Insert image', () => _md('image')),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: cs.outlineVariant),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Row(
                        children: [seg('edit', Icons.edit_outlined, 'Edit'), if (canSplit) seg('split', Icons.vertical_split_outlined, 'Split'), seg('preview', Icons.visibility_outlined, 'Preview')],
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (!compact) TB(Icons.fullscreen, 'Focus mode ($modKey+Shift+F)', st.toggleZen),
                  ],
                ),
              ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: st.zen ? 800 : double.infinity),
                  child: switch (mode) {
                    'preview' => preview,
                    'split' => Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: editor),
                        VerticalDivider(width: 1, color: cs.outlineVariant),
                        Expanded(child: preview),
                      ],
                    ),
                    _ => editor,
                  },
                ),
              ),
            ),
            if (!st.zen)
              Container(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: cs.outlineVariant)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      Flexible(
                        child: Text('$words words · ${_ctl.text.length} chars${tasks > 0 ? ' · ☑ $done/$tasks' : ''}', style: muted, overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 14),
                      Flexible(
                        child: Text('Edited ${fmtDate(n.updatedAt, long: true)}', style: muted, overflow: TextOverflow.ellipsis),
                      ),
                      const Spacer(),
                      Text(st.saveState, style: muted),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
