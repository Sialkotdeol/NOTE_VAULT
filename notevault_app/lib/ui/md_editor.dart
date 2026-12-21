import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../fonts.dart';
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

/// Text controller that highlights every match of the find bar's query.
class FindController extends TextEditingController {
  FindController({super.text});
  String query = '';
  bool caseSensitive = false;
  Color mark = const Color(0x66FFD54F);

  List<int> matches() {
    if (query.isEmpty) return const [];
    final t = caseSensitive ? text : text.toLowerCase(), q = caseSensitive ? query : query.toLowerCase();
    final out = <int>[];
    for (var i = t.indexOf(q); i >= 0; i = t.indexOf(q, i + q.length)) {
      out.add(i);
    }
    return out;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final hits = matches();
    if (hits.isEmpty || (withComposing && value.isComposingRangeValid)) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    final spans = <TextSpan>[];
    var at = 0;
    for (final i in hits) {
      if (i > at) spans.add(TextSpan(text: text.substring(at, i)));
      spans.add(TextSpan(text: text.substring(i, i + query.length), style: TextStyle(backgroundColor: mark)));
      at = i + query.length;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}

class MdEditor extends StatefulWidget {
  final Note note;
  const MdEditor({super.key, required this.note});
  @override
  State<MdEditor> createState() => _MdEditorState();
}

class _MdEditorState extends State<MdEditor> {
  late final FindController _ctl = FindController(text: widget.note.content);
  final _focus = FocusNode();
  final _undo = UndoHistoryController();
  bool _findOpen = false;
  final _findCtl = TextEditingController(), _replCtl = TextEditingController();
  final _findFocus = FocusNode();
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
    _undo.dispose();
    _findCtl.dispose();
    _replCtl.dispose();
    _findFocus.dispose();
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

  /// Selected lines (whole lines around the selection): start, end, lines.
  (int, int, List<String>) _lines() {
    final v = _ctl.value;
    final s = v.selection.isValid ? v.selection.start : v.text.length, e = v.selection.isValid ? v.selection.end : v.text.length;
    final ls = s == 0 ? 0 : v.text.lastIndexOf('\n', s - 1) + 1;
    var le = v.text.indexOf('\n', e);
    if (le < 0) le = v.text.length;
    return (ls, le, v.text.substring(ls, le).split('\n'));
  }

  void _replaceLines(int ls, int le, List<String> out) {
    final t = out.join('\n');
    _setText(_ctl.text.replaceRange(ls, le, t), TextSelection(baseOffset: ls, extentOffset: ls + t.length));
    _focus.requestFocus();
  }

  void _heading(int level) {
    final (ls, le, lines) = _lines();
    _replaceLines(ls, le, [
      for (final l in lines)
        if (level == 0) l.replaceFirst(RegExp(r'^\s{0,3}#{1,6}\s+'), '') else '${'#' * level} ${l.replaceFirst(RegExp(r'^\s{0,3}#{1,6}\s+'), '')}',
    ]);
  }

  void _numbered() {
    final (ls, le, lines) = _lines();
    final re = RegExp(r'^(\s*)\d+[.)]\s+');
    final all = lines.every((l) => re.hasMatch(l));
    var n = 0;
    _replaceLines(ls, le, [for (final l in lines) all ? l.replaceFirst(re, '') : '${++n}. ${l.replaceFirst(RegExp(r'^\s*[-*+]\s+(\[[ xX]\]\s+)?'), '')}']);
  }

  void _indent(bool outdent) {
    final (ls, le, lines) = _lines();
    _replaceLines(ls, le, [for (final l in lines) outdent ? l.replaceFirst(RegExp(r'^( {1,2}|\t)'), '') : '  $l']);
  }

  void _date() {
    String two(int v) => v.toString().padLeft(2, '0');
    final d = DateTime.now();
    _insert('${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}');
  }

  // ------------------------------------------------------------ find & replace
  void _toggleFind([bool? open]) {
    setState(() {
      _findOpen = open ?? !_findOpen;
      _ctl.query = _findOpen ? _findCtl.text : '';
      if (_findOpen) {
        final sel = _ctl.selection;
        if (sel.isValid && !sel.isCollapsed && !_ctl.text.substring(sel.start, sel.end).contains('\n')) {
          _findCtl.text = _ctl.text.substring(sel.start, sel.end);
          _ctl.query = _findCtl.text;
        }
      }
    });
    if (_findOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _findFocus.requestFocus());
    } else {
      _focus.requestFocus();
    }
  }

  /// Selects the next (or previous) match and scrolls to it.
  void _go(int dir, {bool keepFindFocus = false}) {
    final hits = _ctl.matches();
    if (hits.isEmpty) return;
    final sel = _ctl.selection;
    final from = sel.isValid ? (dir > 0 ? sel.end : sel.start) : 0;
    final i = dir > 0 ? hits.firstWhere((h) => h >= from, orElse: () => hits.first) : hits.lastWhere((h) => h < from, orElse: () => hits.last);
    _ctl.selection = TextSelection(baseOffset: i, extentOffset: i + _ctl.query.length);
    _focus.requestFocus();
    if (keepFindFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _findFocus.requestFocus());
    setState(() {});
  }

  void _replaceOne() {
    final sel = _ctl.selection, q = _ctl.query;
    if (q.isEmpty) return;
    final picked = sel.isValid && !sel.isCollapsed ? _ctl.text.substring(sel.start, sel.end) : '';
    if (picked.isNotEmpty && (_ctl.caseSensitive ? picked == q : picked.toLowerCase() == q.toLowerCase())) {
      final t = _ctl.text.replaceRange(sel.start, sel.end, _replCtl.text);
      _setText(t, TextSelection.collapsed(offset: sel.start + _replCtl.text.length));
    }
    _go(1);
  }

  void _replaceAll() {
    final q = _ctl.query;
    if (q.isEmpty) return;
    final n = _ctl.matches().length;
    final t = _ctl.text.replaceAll(RegExp(RegExp.escape(q), caseSensitive: _ctl.caseSensitive), _replCtl.text);
    _setText(t, const TextSelection.collapsed(offset: 0));
    if (mounted) toast(context, 'Replaced $n');
  }

  Widget _findBar(ColorScheme cs) {
    final hits = _ctl.matches();
    final sel = _ctl.selection;
    final cur = sel.isValid ? hits.indexOf(sel.start) : -1;
    InputDecoration deco(String h) => InputDecoration(hintText: h, isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8));
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(
          width: 200,
          child: TextField(
            controller: _findCtl,
            focusNode: _findFocus,
            decoration: deco('Find'),
            onChanged: (v) => setState(() => _ctl.query = v),
            onSubmitted: (_) => _go(HardwareKeyboard.instance.isShiftPressed ? -1 : 1, keepFindFocus: true),
          ),
        ),
        Text(_ctl.query.isEmpty ? '' : (hits.isEmpty ? 'No matches' : (cur >= 0 ? '${cur + 1} of ${hits.length}' : '${hits.length} found')), style: TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: .6))),
        TB(Icons.keyboard_arrow_up, 'Previous (Shift+Enter)', () => _go(-1)),
        TB(Icons.keyboard_arrow_down, 'Next (Enter)', () => _go(1)),
        TB(Icons.text_format, 'Match case', () => setState(() => _ctl.caseSensitive = !_ctl.caseSensitive), on: _ctl.caseSensitive),
        if (!widget.note.trashed) ...[
          SizedBox(width: 170, child: TextField(controller: _replCtl, decoration: deco('Replace with'))),
          TextButton(onPressed: _replaceOne, child: const Text('Replace')),
          TextButton(onPressed: _replaceAll, child: const Text('All')),
        ],
        TB(Icons.close, 'Close (Esc)', () => _toggleFind(false)),
      ]),
    );
  }

  // ------------------------------------------------------------ fonts
  Future<void> _fontSheet(AppState st) async {
    final n = widget.note;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final s = st.settings;
        Widget chips(String? value, void Function(String? f) pick, {bool withDefault = false}) => Wrap(spacing: 6, runSpacing: 6, children: [
              if (withDefault) ChoiceChip(label: Text('Default (${noteFonts[s.noteFont]})'), selected: value == null, onSelected: (_) => pick(null)),
              for (final f in noteFonts.keys) ChoiceChip(label: fontLabel(f, size: 15), selected: value == f, onSelected: (_) => pick(f)),
            ]);
        return AlertDialog(
          title: const Text('Text & font'),
          content: SizedBox(
            width: 480,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Font for this note', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              chips(n.font, (f) {
                set(() => n.font = f);
                st.touch(n, bumpTime: false);
              }, withDefault: true),
              const SizedBox(height: 14),
              const Text('Default font for all notes', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              chips(s.noteFont, (f) {
                set(() => s.noteFont = f!);
                st.saveSettings();
              }),
              const SizedBox(height: 14),
              Row(children: [
                const SizedBox(width: 92, child: Text('Text size')),
                Expanded(
                  child: Slider(value: s.fontSize.clamp(12, 30), min: 12, max: 30, divisions: 18, label: '${s.fontSize.round()}', onChanged: (v) {
                    set(() => s.fontSize = v.roundToDouble());
                    st.saveSettings();
                  }),
                ),
                SizedBox(width: 28, child: Text('${s.fontSize.round()}')),
              ]),
              Row(children: [
                const SizedBox(width: 92, child: Text('Line spacing')),
                Expanded(
                  child: SegmentedButton<double>(
                    showSelectedIcon: false,
                    segments: const [ButtonSegment(value: 1.35, label: Text('Compact')), ButtonSegment(value: 1.65, label: Text('Normal')), ButtonSegment(value: 2.0, label: Text('Relaxed'))],
                    selected: {s.lineHeight},
                    onSelectionChanged: (v) {
                      set(() => s.lineHeight = v.first);
                      st.saveSettings();
                    },
                  ),
                ),
              ]),
            ]),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
        );
      }),
    );
    if (mounted) setState(() {});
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
      case 'strike':
        _wrap('~~', '~~', 'text');
      case 'mark':
        _wrap('==', '==', 'highlight');
      case 'icode':
        _wrap('`', '`', 'code');
      case 'h':
        _prefix('## ');
      case 'h0':
        _heading(0);
      case 'h1':
        _heading(1);
      case 'h2':
        _heading(2);
      case 'h3':
        _heading(3);
      case 'ol':
        _numbered();
      case 'indent':
        _indent(false);
      case 'outdent':
        _indent(true);
      case 'hr':
        _insert('\n\n---\n\n');
      case 'date':
        _date();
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

  Widget _sep(ColorScheme cs) => Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 5), color: cs.outlineVariant);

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
        final font = n.font ?? st.settings.noteFont;
        final editor = Focus(
          onKeyEvent: _onKey,
          child: CallbackShortcuts(
            bindings: {
              for (final meta in [false, true]) ...{
                SingleActivator(LogicalKeyboardKey.keyB, control: !meta, meta: meta): () => _md('bold'),
                SingleActivator(LogicalKeyboardKey.keyI, control: !meta, meta: meta): () => _md('italic'),
                SingleActivator(LogicalKeyboardKey.keyL, control: !meta, meta: meta): () => _md('task'),
                SingleActivator(LogicalKeyboardKey.keyF, control: !meta, meta: meta): () => _toggleFind(true),
                SingleActivator(LogicalKeyboardKey.keyH, control: !meta, meta: meta, shift: true): () => _md('mark'),
                SingleActivator(LogicalKeyboardKey.keyX, control: !meta, meta: meta, shift: true): () => _md('strike'),
                SingleActivator(LogicalKeyboardKey.digit1, control: !meta, meta: meta): () => _md('h1'),
                SingleActivator(LogicalKeyboardKey.digit2, control: !meta, meta: meta): () => _md('h2'),
                SingleActivator(LogicalKeyboardKey.digit3, control: !meta, meta: meta): () => _md('h3'),
                SingleActivator(LogicalKeyboardKey.digit0, control: !meta, meta: meta): () => _md('h0'),
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (_findOpen) _toggleFind(false);
                },
                SingleActivator(LogicalKeyboardKey.keyE, control: !meta, meta: meta): () {
                  final order = canSplit ? ['edit', 'split', 'preview'] : ['edit', 'preview'];
                  _mode(st, order[(order.indexOf(mode) + 1) % order.length]);
                },
              },
            },
            child: TextField(
              controller: _ctl,
              focusNode: _focus,
              undoController: _undo,
              scrollController: _edScroll,
              readOnly: n.trashed,
              maxLines: null,
              expands: true,
              keyboardType: TextInputType.multiline,
              textAlignVertical: TextAlignVertical.top,
              inputFormatters: [ListContinuation()],
              style: fontStyleOf(font, size: font == 'mono' ? fs - 1 : fs, height: st.settings.lineHeight),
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
          font: font,
          lineHeight: st.settings.lineHeight,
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
                            ValueListenableBuilder<UndoHistoryValue>(
                              valueListenable: _undo,
                              builder: (_, u, _) => Row(children: [
                                TB(Icons.undo, 'Undo ($modKey+Z)', u.canUndo && !n.trashed ? _undo.undo : null),
                                TB(Icons.redo, 'Redo ($modKey+Shift+Z)', u.canRedo && !n.trashed ? _undo.redo : null),
                              ]),
                            ),
                            _sep(cs),
                            Tooltip(
                              message: 'Text & font',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: () => _fontSheet(st),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  child: Row(children: [
                                    Text('Aa', style: fontStyleOf(font, size: 15).copyWith(fontWeight: FontWeight.w600, color: cs.onSurface.withValues(alpha: .8))),
                                    if (!compact) ...[const SizedBox(width: 5), Text(noteFonts[font] ?? '', style: TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: .6)))],
                                  ]),
                                ),
                              ),
                            ),
                            PopupMenuButton<String>(
                              tooltip: 'Heading',
                              onSelected: _md,
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'h0', child: Text('Normal text')),
                                PopupMenuItem(value: 'h1', child: Text('Heading 1', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
                                PopupMenuItem(value: 'h2', child: Text('Heading 2', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                                PopupMenuItem(value: 'h3', child: Text('Heading 3', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700))),
                              ],
                              child: Padding(padding: const EdgeInsets.all(7), child: Icon(Icons.title, size: 19, color: cs.onSurface.withValues(alpha: .7))),
                            ),
                            TB(Icons.format_bold, 'Bold ($modKey+B)', () => _md('bold')),
                            TB(Icons.format_italic, 'Italic ($modKey+I)', () => _md('italic')),
                            TB(Icons.format_strikethrough, 'Strikethrough ($modKey+Shift+X)', () => _md('strike')),
                            TB(Icons.border_color_outlined, 'Highlight ($modKey+Shift+H)', () => _md('mark')),
                            TB(Icons.data_object, 'Inline code', () => _md('icode')),
                            _sep(cs),
                            TB(Icons.format_list_bulleted, 'Bullet list', () => _md('ul')),
                            TB(Icons.format_list_numbered, 'Numbered list', () => _md('ol')),
                            TB(Icons.checklist, 'Checklist ($modKey+L)', () => _md('task')),
                            TB(Icons.format_indent_decrease, 'Outdent (Shift+Tab)', () => _md('outdent')),
                            TB(Icons.format_indent_increase, 'Indent (Tab)', () => _md('indent')),
                            _sep(cs),
                            TB(Icons.format_quote_outlined, 'Quote', () => _md('quote')),
                            TB(Icons.code, 'Code block', () => _md('code')),
                            TB(Icons.horizontal_rule, 'Divider line', () => _md('hr')),
                            TB(Icons.link, 'Link', () => _md('link')),
                            TB(Icons.table_chart_outlined, 'Table', () => _md('table')),
                            TB(Icons.image_outlined, 'Insert image', () => _md('image')),
                            TB(Icons.today_outlined, 'Insert date & time', () => _md('date')),
                            _sep(cs),
                            TB(Icons.search, 'Find & replace ($modKey+F)', () => _toggleFind(), on: _findOpen),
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
            if (_findOpen) _findBar(cs),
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
