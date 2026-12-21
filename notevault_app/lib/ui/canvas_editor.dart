import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../exercise.dart';
import '../handwriting.dart';
import '../models.dart';
import '../services.dart';
import '../state.dart';
import 'common.dart';
import 'dialogs.dart';
import 'profile.dart';

const penSwatches = ['#1d1d1f', '#1b2a6b', '#2563eb', '#d64545', '#2f9e66', '#e8a33d', '#8b5cf6'];
const hlSwatches = ['#ffe14d', '#7cf29a', '#7cc7ff', '#ff9bd2'];

sealed class Sel {}

class SelBlock extends Sel {
  final String id;
  SelBlock(this.id);
}

class SelStrokes extends Sel {
  Set<Stroke> strokes;
  SelStrokes(this.strokes);
}

class _Snap {
  final List<Stroke> strokes;
  final List<HwBlock> blocks;
  final String bg;
  _Snap(this.strokes, this.blocks, this.bg);
}

class CanvasEditor extends StatefulWidget {
  final Note note;
  const CanvasEditor({super.key, required this.note});

  /// Set to 'png' / 'pdf' from the note menu to export the open canvas.
  static final exportRequest = ValueNotifier<String?>(null);

  /// Text queued to be written on a newly created canvas (note id → text).
  static final pendingText = <String, String>{};

  @override
  State<CanvasEditor> createState() => _CanvasEditorState();
}

class _CanvasEditorState extends State<CanvasEditor> {
  Note get note => widget.note;
  late AppState st;
  int page = 0;
  String tool = 'pen';
  final colors = {'pen': '#1d1d1f', 'hl': '#ffe14d'};
  final widths = {'pen': 2.5, 'hl': 18.0, 'eraser': 22.0};
  double zoom = 1, scale = 1;
  bool penSeen = false, panelOpen = false;
  String? activeTool; // tool of the stroke in progress (may differ from [tool] while a pen button is held)
  int _hoverButtons = 0;
  String? _toolBeforeClick;
  final hist = <int, (List<_Snap>, List<_Snap>)>{};
  Sel? sel;
  Stroke? cur;
  Map<String, dynamic>? drag;
  int version = 0;
  final overlay = ValueNotifier<int>(0);
  final vScroll = ScrollController(), hScroll = ScrollController();
  final touches = <int, Offset>{};
  int? activePointer;
  bool panning = false;
  final focus = FocusNode();
  final hwText = TextEditingController();
  double hwSize = 18;
  double hwWrap = 0.84;
  bool hwSnap = true;
  String aiNote = '';
  DateTime _lastTap = DateTime(0);
  String? _lastTapBlock;

  CanvasPage get pg => note.pages![page.clamp(0, note.pages!.length - 1)];

  @override
  void initState() {
    super.initState();
    st = AppScope.read(context);
    CanvasEditor.exportRequest.addListener(_onExport);
    final pending = CanvasEditor.pendingText.remove(note.id);
    if (pending != null) WidgetsBinding.instance.addPostFrameCallback((_) => addText(pending));
  }

  @override
  void dispose() {
    CanvasEditor.exportRequest.removeListener(_onExport);
    overlay.dispose();
    vScroll.dispose();
    hScroll.dispose();
    focus.dispose();
    hwText.dispose();
    super.dispose();
  }

  void _onExport() {
    final r = CanvasEditor.exportRequest.value;
    if (r == null) return;
    CanvasEditor.exportRequest.value = null;
    r == 'pdf' ? exportPdf() : exportPng();
  }

  // ------------------------------------------------------------ history
  (List<_Snap>, List<_Snap>) get _h => hist.putIfAbsent(page, () => ([], []));
  _Snap _snapOf() => _Snap(List.of(pg.strokes), pg.blocks.map((b) => b.copy()).toList(), pg.bg);
  void snap() {
    final h = _h;
    h.$1.add(_snapOf());
    if (h.$1.length > 80) h.$1.removeAt(0);
    h.$2.clear();
  }

  void _restore(_Snap s) {
    pg
      ..strokes = s.strokes
      ..blocks = s.blocks
      ..bg = s.bg;
  }

  void undo() {
    final h = _h;
    if (h.$1.isEmpty) return;
    h.$2.add(_snapOf());
    _restore(h.$1.removeLast());
    sel = null;
    changed();
  }

  void redo() {
    final h = _h;
    if (h.$2.isEmpty) return;
    h.$1.add(_snapOf());
    _restore(h.$2.removeLast());
    sel = null;
    changed();
  }

  void changed() {
    version++;
    overlay.value++;
    st.touch(note, notify: false);
    setState(() {});
  }

  void repaintAll() {
    version++;
    overlay.value++;
    setState(() {});
  }

  // ------------------------------------------------------------ geometry
  Rect? selBox() {
    final s = sel;
    if (s is SelBlock) {
      final b = pg.blocks.where((x) => x.id == s.id).firstOrNull;
      if (b == null) return null;
      return Rect.fromLTWH(b.x, b.y, max(b.w, 20), st.hw.layout(b).h);
    }
    if (s is SelStrokes) {
      if (s.strokes.isEmpty) return null;
      double x0 = double.infinity, y0 = double.infinity, x1 = -double.infinity, y1 = -double.infinity;
      for (final k in s.strokes) {
        final b = k.box;
        x0 = min(x0, b[0]);
        y0 = min(y0, b[1]);
        x1 = max(x1, b[2]);
        y1 = max(y1, b[3]);
      }
      return Rect.fromLTRB(x0, y0, x1, y1);
    }
    return null;
  }

  HwBlock? hitBlock(Offset p) {
    for (final b in pg.blocks.reversed) {
      if (b.typed) continue; // printed prompts stay put
      final L = st.hw.layout(b);
      if (p.dx >= b.x - 8 && p.dx <= b.x + max(b.w, L.w) + 8 && p.dy >= b.y - 8 && p.dy <= b.y + L.h + 8) return b;
    }
    return null;
  }

  String? hitHandle(Offset p) {
    if (sel is! SelBlock) return null;
    final bb = selBox();
    if (bb == null) return null;
    final r = 18 / scale;
    if ((p - Offset(bb.right + 6, bb.bottom + 6)).distance < r) return 'scale';
    if ((p - Offset(bb.right + 6, bb.top + bb.height / 2)).distance < r) return 'wrap';
    return null;
  }

  // ------------------------------------------------------------ pointer input
  Offset _pt(PointerEvent e) => e.localPosition / scale;
  double _pressure(PointerEvent e) {
    if (e.kind != PointerDeviceKind.stylus && e.kind != PointerDeviceKind.invertedStylus) return .5;
    final range = e.pressureMax - e.pressureMin;
    final p = range > 0 ? (e.pressure - e.pressureMin) / range : e.pressure;
    return p <= 0 ? .5 : p.clamp(0.05, 1.0);
  }

  bool get _fingerScrolls => penSeen || !st.settings.fingerDraw;

  static bool _isPen(PointerEvent e) => e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;

  /// Tool chosen by the stylus hardware for this event: the eraser end, or a
  /// barrel button held down. Null = use the toolbar tool.
  String? _penTool(PointerEvent e) {
    if (e.kind == PointerDeviceKind.invertedStylus) return 'eraser';
    if (e.kind != PointerDeviceKind.stylus) return null;
    final b = st.settings.penButton;
    if (b == 'off') return null;
    if (e.buttons & kPrimaryStylusButton != 0) return b;
    if (e.buttons & kSecondaryStylusButton != 0) return b == 'eraser' ? 'hl' : 'eraser';
    return null;
  }

  /// Barrel button clicked while hovering (pen not touching): toggle between
  /// the drawing tool and the button's tool, like a quick tool switch.
  void onHover(PointerHoverEvent e) {
    if (e.kind != PointerDeviceKind.stylus) return;
    final was = _hoverButtons;
    _hoverButtons = e.buttons;
    final b = st.settings.penButton;
    if (b == 'off' || was & kPrimaryStylusButton == 0 || e.buttons & kPrimaryStylusButton != 0) return;
    if (tool == b) {
      setTool(_toolBeforeClick ?? 'pen');
    } else {
      _toolBeforeClick = tool;
      setTool(b);
    }
  }

  void onDown(PointerEvent e) {
    if (e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus) {
      if (!penSeen) setState(() => penSeen = true);
    }
    if (e.kind == PointerDeviceKind.touch) {
      touches[e.pointer] = e.position;
      if (touches.length >= 2 || (_fingerScrolls && tool != 'select')) {
        if (cur != null || drag != null) {
          cur = null;
          drag = null;
          overlay.value++;
        }
        panning = true;
        return;
      }
    }
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) return;
    if (note.trashed && tool != 'select') return;
    focus.requestFocus();
    activePointer = e.pointer;
    final p = _pt(e);
    final t = activeTool = _penTool(e) ?? tool;
    if (t == 'pen' || t == 'hl') {
      cur = Stroke(t: t, c: colors[t]!, w: widths[t]!, p: [p.dx, p.dy, _pressure(e)]);
      drag = {'mode': 'draw'};
      overlay.value++;
    } else if (t == 'eraser') {
      snap();
      drag = {'mode': 'erase', 'any': false};
      _eraseAt(p);
    } else {
      if (note.trashed) return;
      final hd = hitHandle(p);
      if (hd != null) {
        final b = pg.blocks.firstWhere((x) => x.id == (sel as SelBlock).id);
        snap();
        drag = {'mode': hd, 'b': b, 'o': b.copy()};
        return;
      }
      final sb = sel is SelStrokes ? selBox() : null;
      if (sb != null && sb.inflate(8).contains(p)) {
        snap();
        _cloneSelStrokes();
        drag = {'mode': 'movestrokes', 'last': p, 'moved': false};
        return;
      }
      final b = hitBlock(p);
      if (b != null) {
        final now = DateTime.now();
        if (_lastTapBlock == b.id && now.difference(_lastTap).inMilliseconds < 350) {
          _lastTapBlock = null;
          editBlock(b);
          return;
        }
        _lastTap = now;
        _lastTapBlock = b.id;
        sel = SelBlock(b.id);
        snap();
        drag = {'mode': 'move', 'b': b, 'start': p, 'ox': b.x, 'oy': b.y, 'moved': false};
        setState(() {});
        overlay.value++;
        return;
      }
      sel = null;
      drag = {'mode': 'rect', 'a': p, 'b': p};
      setState(() {});
      overlay.value++;
    }
  }

  void onMove(PointerMoveEvent e) {
    if (panning && e.kind == PointerDeviceKind.touch) {
      touches[e.pointer] = e.position;
      final n = max(1, touches.length);
      _panBy(e.delta / n.toDouble());
      return;
    }
    if (drag == null || e.pointer != activePointer) return;
    // Pen button pressed / released mid-stroke: finish what was being done
    // and carry on with the other tool without lifting the pen.
    if (_isPen(e)) {
      final want = _penTool(e) ?? tool;
      const inking = {'pen', 'hl', 'eraser'};
      if (want != activeTool && inking.contains(want) && inking.contains(activeTool)) {
        onUp(e);
        onDown(e);
        return;
      }
    }
    final p = _pt(e);
    final mode = drag!['mode'];
    switch (mode) {
      case 'draw':
        final c = cur!;
        final L = c.p.length;
        if ((Offset(c.p[L - 3], c.p[L - 2]) - p).distance < 0.8) return;
        c.p.addAll([p.dx, p.dy, _pressure(e)]);
        overlay.value++;
      case 'erase':
        _eraseAt(p);
      case 'rect':
        drag!['b'] = p;
        overlay.value++;
      case 'move':
        final b = drag!['b'] as HwBlock, s = drag!['start'] as Offset;
        b.x = drag!['ox'] + p.dx - s.dx;
        b.y = drag!['oy'] + p.dy - s.dy;
        drag!['moved'] = true;
        repaintAll();
      case 'movestrokes':
        final last = drag!['last'] as Offset;
        final d = p - last;
        drag!['last'] = p;
        drag!['moved'] = true;
        for (final s in (sel as SelStrokes).strokes) {
          s.translate(d.dx, d.dy);
        }
        repaintAll();
      case 'scale':
        final b = drag!['b'] as HwBlock, o = drag!['o'] as HwBlock;
        final f = ((p.dx - o.x) / max(20, o.w)).clamp(0.25, 6.0);
        b
          ..size = o.size * f
          ..w = o.w * f
          ..lh = o.lh * f;
        repaintAll();
      case 'wrap':
        final b = drag!['b'] as HwBlock, o = drag!['o'] as HwBlock;
        b.w = max(o.size * 3, p.dx - o.x);
        repaintAll();
    }
  }

  void onUp(PointerEvent e) {
    if (e.kind == PointerDeviceKind.touch) {
      touches.remove(e.pointer);
      if (panning) {
        if (touches.isEmpty) panning = false;
        return;
      }
    }
    if (drag == null || e.pointer != activePointer) return;
    final d = drag!;
    drag = null;
    activeTool = null;
    switch (d['mode']) {
      case 'draw':
        final c = cur!;
        cur = null;
        if (c.p.length == 3) c.p.addAll([c.p[0] + .3, c.p[1] + .3, c.p[2]]);
        snap();
        pg.strokes.add(c);
        changed();
      case 'erase':
        if (d['any'] != true) _h.$1.removeLast();
      case 'rect':
        final a = d['a'] as Offset, b = d['b'] as Offset;
        final r = Rect.fromPoints(a, b);
        if (r.width > 4 || r.height > 4) {
          final set = pg.strokes.where((s) {
            final bb = s.box;
            return bb[0] >= r.left && bb[2] <= r.right && bb[1] >= r.top && bb[3] <= r.bottom;
          }).toSet();
          if (set.isNotEmpty) {
            sel = SelStrokes(set);
          } else {
            final bl = pg.blocks.where((x) => r.contains(Offset(x.x, x.y))).toList();
            if (bl.isNotEmpty) sel = SelBlock(bl.last.id);
          }
        }
        setState(() {});
        overlay.value++;
      case 'move':
      case 'movestrokes':
        if (d['moved'] != true) {
          _h.$1.removeLast();
          overlay.value++;
          setState(() {});
        } else {
          changed();
        }
      default:
        changed();
    }
  }

  void _panBy(Offset d) {
    if (vScroll.hasClients) vScroll.jumpTo((vScroll.offset - d.dy).clamp(0, vScroll.position.maxScrollExtent));
    if (hScroll.hasClients) hScroll.jumpTo((hScroll.offset - d.dx).clamp(0, hScroll.position.maxScrollExtent));
  }

  void _cloneSelStrokes() {
    final s = sel as SelStrokes;
    final copies = <Stroke>{};
    pg.strokes = pg.strokes.map((k) {
      if (s.strokes.contains(k)) {
        final c = k.copy();
        copies.add(c);
        return c;
      }
      return k;
    }).toList();
    s.strokes = copies;
  }

  void _eraseAt(Offset p) {
    final r = widths['eraser']! / 2;
    final before = pg.strokes.length;
    pg.strokes = pg.strokes.where((s) => !s.hit(p.dx, p.dy, r)).toList();
    if (pg.strokes.length != before) {
      drag!['any'] = true;
      changed();
    }
  }

  // ------------------------------------------------------------ commands
  void setTool(String t) => setState(() {
        tool = t;
        if (t != 'select') sel = null;
        overlay.value++;
      });

  void goPage(int i) {
    setState(() {
      page = i.clamp(0, note.pages!.length - 1);
      sel = null;
      version++;
    });
    if (vScroll.hasClients) vScroll.jumpTo(0);
  }

  void addPage() {
    note.pages!.insert(page + 1, CanvasPage(bg: pg.bg));
    page++;
    sel = null;
    changed();
  }

  Future<void> deletePage() async {
    if (note.pages!.length == 1) {
      snap();
      pg
        ..strokes = []
        ..blocks = [];
      changed();
      if (mounted) toast(context, 'Page cleared');
      return;
    }
    if (!await confirmDialog(context, 'Delete this page?', 'Its drawing and text will be removed.', 'Delete')) return;
    note.pages!.removeAt(page);
    hist.clear();
    page = max(0, page - 1);
    sel = null;
    changed();
  }

  void selCmd(String c) {
    final s = sel;
    if (s is SelBlock) {
      final b = pg.blocks.where((x) => x.id == s.id).firstOrNull;
      if (b == null) return;
      if (c == 'edit') {
        editBlock(b);
        return;
      }
      snap();
      if (c == 'reroll') b.seed = Random().nextInt(1 << 31);
      if (c == 'dup') {
        final d = b.copy()
          ..id = uid()
          ..x = b.x + 24
          ..y = b.y + 24
          ..seed = Random().nextInt(1 << 31);
        pg.blocks.add(d);
        sel = SelBlock(d.id);
      }
      if (c == 'del') {
        pg.blocks.remove(b);
        sel = null;
      }
    } else if (s is SelStrokes) {
      snap();
      if (c == 'del') {
        pg.strokes = pg.strokes.where((k) => !s.strokes.contains(k)).toList();
        sel = null;
      }
      if (c == 'dup') {
        final copies = s.strokes.map((k) => k.copy()..translate(24, 24)).toList();
        pg.strokes.addAll(copies);
        sel = SelStrokes(copies.toSet());
      }
    }
    changed();
  }

  Future<void> editBlock(HwBlock b) async {
    final text = TextEditingController(text: b.text);
    var size = b.size;
    String? color = b.color;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Edit handwritten text'),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: text, maxLines: 7, minLines: 3, autofocus: true, decoration: const InputDecoration(labelText: 'Text')),
              const SizedBox(height: 12),
              Row(children: [const SizedBox(width: 60, child: Text('Size')), Expanded(child: Slider(value: size.clamp(8, 90), min: 8, max: 90, onChanged: (v) => set(() => size = v))), Text(size.round().toString())]),
              const Text('Ink colour'),
              const SizedBox(height: 6),
              Wrap(spacing: 6, children: [
                ChoiceChip(label: const Text('My profile'), selected: color == null, onSelected: (_) => set(() => color = null)),
                for (final h in penSwatches) _swatch(h, color == h, () => set(() => color = h)),
              ]),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save'))],
        ),
      ),
    );
    if (ok != true) return;
    snap();
    final f = size / b.size;
    b
      ..text = text.text
      ..size = size
      ..lh = b.lh * f
      ..w = b.w * f
      ..color = color;
    if (b.text.trim().isEmpty) {
      pg.blocks.remove(b);
      sel = null;
    }
    changed();
  }

  double contentBottom(CanvasPage p) {
    double y = 0;
    for (final s in p.strokes) {
      y = max(y, s.box[3]);
    }
    for (final b in p.blocks) {
      y = max(y, b.y + (b.typed ? b.lh : st.hw.layout(b).h));
    }
    return y;
  }

  void addText(String text) {
    if (note.trashed) return;
    text = text.replaceAll('\r', '').replaceAll('\t', '  ').trim();
    if (text.isEmpty) {
      toast(context, 'Type some text first');
      return;
    }
    snap();
    var remaining = text;
    var guard = 0;
    String? lastId;
    while (remaining.isNotEmpty && guard++ < 60) {
      final isR = pg.bg == 'ruled' && hwSnap;
      final lh = isR ? ruleGap : hwSize * st.hw.profile.traits.lineHeight;
      final sz = isR ? min(hwSize, ruleGap * 0.42) : hwSize;
      final x = isR ? ruleMargin + 18 : 90.0;
      final w = min(pageW * hwWrap, pageW - x - 60);
      final bottom = contentBottom(pg);
      double y;
      if (isR) {
        var base = ruleTop + ruleGap;
        while (base - lh * 0.72 < bottom + 10) {
          base += ruleGap;
        }
        y = base - lh * 0.72 - 2;
      } else {
        y = max(90, bottom + (bottom > 0 ? lh * 0.4 : 0));
      }
      final b = HwBlock(id: uid(), text: remaining, x: x, y: y, size: sz, w: w, lh: lh, seed: Random().nextInt(1 << 31));
      final L = st.hw.layout(b);
      final avail = ((pageH - 70 - y) / lh).floor();
      if (avail < 1) {
        note.pages!.insert(page + 1, CanvasPage(bg: pg.bg));
        page++;
        continue;
      }
      if (L.lines.length > avail) {
        b.text = L.lines.take(avail).join('\n');
        remaining = L.lines.skip(avail).join('\n').replaceFirst(RegExp(r'^\n+'), '');
      } else {
        remaining = '';
      }
      pg.blocks.add(b);
      lastId = b.id;
      if (remaining.isNotEmpty) {
        note.pages!.insert(page + 1, CanvasPage(bg: pg.bg));
        page++;
      }
    }
    tool = 'select';
    sel = lastId == null ? null : SelBlock(lastId);
    changed();
    toast(context, st.hw.profile.glyphCount > 0 ? 'Added in your handwriting' : 'Added — draw your letters in My Handwriting for a closer match');
  }

  Future<void> exportPng() async {
    await st.flush();
    final png = await pageToPng(pg, st.hw, 2);
    if (mounted) await saveBytes(context, '${safeName(note.displayTitle)}-p${page + 1}.png', png, 'image/png');
  }

  Future<void> exportPdf() async {
    await st.flush();
    if (mounted) toast(context, 'Building PDF…');
    final pdf = await canvasToPdf(note.pages!, st.hw);
    if (mounted) await saveBytes(context, '${safeName(note.displayTitle)}.pdf', pdf, 'application/pdf');
  }

  Future<void> ocr() async {
    final ai = AiClient(st.settings.ai);
    String text;
    if (!ai.ready) {
      final typed = pg.blocks.map((b) => b.text).join('\n\n');
      setState(() => aiNote = 'Handwriting OCR needs an AI key (Settings → AI assist) and a connection.${typed.isNotEmpty ? ' Showing the typed handwriting blocks instead.' : ''}');
      if (typed.isEmpty) return;
      text = typed;
    } else {
      setState(() => aiNote = 'Reading handwriting…');
      try {
        final png = await pageToPng(pg, st.hw, 1);
        text = stripFences(await ai.call(
          prompt: 'Transcribe all handwritten and printed text on this notebook page exactly as written, preserving line breaks and list structure. Fix nothing except obvious OCR noise. Output plain text only, no commentary.',
          image: png,
        ));
        setState(() => aiNote = '');
      } catch (e) {
        setState(() => aiNote = 'OCR failed: $e');
        return;
      }
    }
    if (!mounted) return;
    if (text.trim().isEmpty) return toast(context, 'No text found on this page');
    final ctl = TextEditingController(text: text);
    final a = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Freehand → Clean text'),
        content: SizedBox(width: 560, child: TextField(controller: ctl, maxLines: 14, minLines: 6, decoration: const InputDecoration(labelText: 'Recognised text (edit freely)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, 'copy'), child: const Text('Copy')),
          TextButton(onPressed: () => Navigator.pop(c, 'hand'), child: const Text('Re-write in my handwriting')),
          FilledButton(onPressed: () => Navigator.pop(c, 'note'), child: const Text('Create text note')),
        ],
      ),
    );
    if (!mounted) return;
    if (a == 'copy') {
      await Clipboard.setData(ClipboardData(text: ctl.text));
      if (mounted) toast(context, 'Copied');
    } else if (a == 'hand') {
      setState(() {
        hwText.text = ctl.text;
        panelOpen = true;
      });
    } else if (a == 'note') {
      await st.createNote(title: '${note.displayTitle} (text)', content: '${ctl.text}\n');
    }
  }

  Future<void> tidy() async {
    final t = hwText.text.trim();
    if (t.isEmpty) return toast(context, 'Type some text in the box first');
    final ai = AiClient(st.settings.ai);
    if (ai.ready) {
      setState(() => aiNote = 'Tidying…');
      try {
        final out = stripFences(await ai.call(system: 'You fix spelling, grammar, punctuation and capitalisation of informal notes. Keep the author’s wording, meaning, line breaks and list structure. Output only the corrected text.', prompt: t));
        setState(() {
          hwText.text = out;
          aiNote = 'Tidied with AI.';
        });
        return;
      } catch (e) {
        aiNote = 'AI failed ($e), used offline tidy.';
      }
    } else {
      aiNote = 'Tidied offline (spacing, capitals, punctuation). Add an AI key for full grammar fixes.';
    }
    setState(() => hwText.text = tidyOffline(t));
  }

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final mod = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final k = e.logicalKey;
    if (mod && k == LogicalKeyboardKey.keyZ) {
      shift ? redo() : undo();
      return KeyEventResult.handled;
    }
    if (mod && k == LogicalKeyboardKey.keyY) {
      redo();
      return KeyEventResult.handled;
    }
    if (mod || HardwareKeyboard.instance.isAltPressed) return KeyEventResult.ignored;
    final tools = {LogicalKeyboardKey.keyP: 'pen', LogicalKeyboardKey.keyH: 'hl', LogicalKeyboardKey.keyE: 'eraser', LogicalKeyboardKey.keyV: 'select'};
    if (tools.containsKey(k)) {
      setTool(tools[k]!);
      return KeyEventResult.handled;
    }
    if ((k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) && sel != null) {
      selCmd('del');
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter && sel is SelBlock) {
      selCmd('edit');
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape && sel != null) {
      setState(() => sel = null);
      overlay.value++;
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ------------------------------------------------------------ UI
  Widget _swatch(String hex, bool on, VoidCallback f) => InkWell(
        onTap: f,
        customBorder: const CircleBorder(),
        child: Container(
          width: 22,
          height: 22,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(color: hexColor(hex), shape: BoxShape.circle, border: Border.all(color: on ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant, width: on ? 2.5 : 1)),
        ),
      );

  Future<void> _customColor() async {
    final v = await textDialog(context, 'Custom colour', 'Hex colour, e.g. #ff8800', value: colors[tool] ?? '#000000');
    if (v == null) return;
    final h = v.trim().startsWith('#') ? v.trim() : '#${v.trim()}';
    if (RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(h)) setState(() => colors[tool == 'hl' ? 'hl' : 'pen'] = h.toLowerCase());
  }

  Widget _toolbar(ColorScheme cs) {
    final drawish = tool == 'pen' || tool == 'hl';
    final sw = tool == 'hl' ? hlSwatches : penSwatches;
    return Container(
      decoration: BoxDecoration(border: Border.symmetric(horizontal: BorderSide(color: cs.outlineVariant))),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          TB(Icons.edit, 'Pen (P)', () => setTool('pen'), on: tool == 'pen'),
          TB(Icons.border_color_outlined, 'Highlighter (H)', () => setTool('hl'), on: tool == 'hl'),
          TB(Icons.auto_fix_normal_outlined, 'Eraser (E)', () => setTool('eraser'), on: tool == 'eraser'),
          TB(Icons.near_me_outlined, 'Select / move (V)', () => setTool('select'), on: tool == 'select'),
          const SizedBox(width: 6),
          if (drawish) ...[
            for (final h in sw) _swatch(h, colors[tool] == h, () => setState(() => colors[tool] = h)),
            TB(Icons.palette_outlined, 'Custom colour', _customColor, size: 17),
          ],
          if (tool != 'select')
            SizedBox(
              width: 110,
              child: Slider(value: widths[tool]!.clamp(1, tool == 'pen' ? 24 : 60), min: 1, max: tool == 'pen' ? 24 : 60, onChanged: (v) => setState(() => widths[tool] = v)),
            ),
          const SizedBox(width: 6),
          DropdownButton<String>(
            value: pg.bg,
            isDense: true,
            underline: const SizedBox(),
            items: const [DropdownMenuItem(value: 'plain', child: Text('Plain')), DropdownMenuItem(value: 'ruled', child: Text('Ruled')), DropdownMenuItem(value: 'dots', child: Text('Dot grid')), DropdownMenuItem(value: 'graph', child: Text('Graph'))],
            onChanged: (v) {
              snap();
              pg.bg = v!;
              changed();
            },
          ),
          TB(Icons.undo, 'Undo ($modKey+Z)', undo),
          TB(Icons.redo, 'Redo ($modKey+Shift+Z)', redo),
          TB(Icons.zoom_out, 'Zoom out', () => setState(() => zoom = (zoom / 1.25).clamp(.5, 4))),
          TB(Icons.zoom_in, 'Zoom in', () => setState(() => zoom = (zoom * 1.25).clamp(.5, 4))),
          TB(Icons.image_outlined, 'Export page as PNG', exportPng),
          TB(Icons.picture_as_pdf_outlined, 'Export all pages as PDF', exportPdf),
          TB(Icons.view_sidebar_outlined, 'AI Handwriting panel', () => setState(() => panelOpen = !panelOpen), on: panelOpen),
          TB(Icons.fullscreen, 'Focus mode', st.toggleZen),
        ]),
      ),
    );
  }

  Widget _selBar() {
    final bb = selBox();
    if (bb == null || drag != null) return const SizedBox.shrink();
    final isBlock = sel is SelBlock;
    var top = (bb.top - 6) * scale - 48;
    if (top < 4) top = (bb.bottom + 14) * scale;
    return Positioned(
      left: (bb.left * scale).clamp(4, max(4, pageW * scale - 170)),
      top: top,
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (isBlock) TB(Icons.edit_outlined, 'Edit text', () => selCmd('edit')),
            if (isBlock) TB(Icons.casino_outlined, 'New natural variation', () => selCmd('reroll')),
            TB(Icons.copy_outlined, 'Duplicate', () => selCmd('dup')),
            TB(Icons.delete_outline, 'Delete', () => selCmd('del')),
          ]),
        ),
      ),
    );
  }

  Widget _panel(ColorScheme cs) {
    final P = st.hw.profile;
    return Container(
      width: 310,
      decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant))),
      child: Material(color: cs.surface, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
          child: Row(children: [const Icon(Icons.gesture, size: 18), const SizedBox(width: 8), const Expanded(child: Text('AI Handwriting', style: TextStyle(fontWeight: FontWeight.w700))), TB(Icons.close, 'Close panel', () => setState(() => panelOpen = false))]),
        ),
        const Divider(),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(14), children: [
            TextField(
              controller: hwText,
              minLines: 6,
              maxLines: 10,
              decoration: const InputDecoration(hintText: 'Type or paste text… it will be written onto the page in your handwriting.'),
            ),
            const SizedBox(height: 8),
            Row(children: [const SizedBox(width: 72, child: Text('Size', style: TextStyle(fontSize: 13))), Expanded(child: Slider(value: hwSize, min: 12, max: 60, onChanged: (v) => setState(() => hwSize = v)))]),
            Row(children: [
              const SizedBox(width: 72, child: Text('Line width', style: TextStyle(fontSize: 13))),
              DropdownButton<double>(
                value: hwWrap,
                isDense: true,
                items: const [DropdownMenuItem(value: .84, child: Text('Full page')), DropdownMenuItem(value: .6, child: Text('Wide')), DropdownMenuItem(value: .42, child: Text('Half')), DropdownMenuItem(value: .3, child: Text('Narrow'))],
                onChanged: (v) => setState(() => hwWrap = v!),
              ),
            ]),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: P.traits.joined,
              onChanged: (v) {
                setState(() => P.traits.joined = v);
                st.saveProfile().then((_) => repaintAll());
              },
              title: const Text('Joined (cursive) letters', style: TextStyle(fontSize: 13)),
            ),
            SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, value: hwSnap, onChanged: (v) => setState(() => hwSnap = v), title: const Text('Snap to ruled lines', style: TextStyle(fontSize: 13))),
            Row(children: [
              Expanded(child: FilledButton.icon(onPressed: () => addText(hwText.text), icon: const Icon(Icons.add), label: const Text('Add to Canvas'))),
              const SizedBox(width: 6),
              IconButton.outlined(tooltip: 'My handwriting profile', onPressed: () => showProfile(context).then((_) => repaintAll()), icon: const Icon(Icons.gesture)),
            ]),
            const SizedBox(height: 8),
            Hint(P.glyphCount > 0
                ? 'Using ${P.glyphCount} of your drawn characters; others use a handwriting font with your traits.'
                : 'No letters drawn yet — a handwriting font with your traits is used. Open My Handwriting to draw your letters for a closer match.'),
            const SizedBox(height: 14),
            Section('Freehand ↔ Clean text', icon: Icons.auto_awesome_outlined, [
              Wrap(spacing: 6, runSpacing: 6, children: [OutlinedButton(onPressed: ocr, child: const Text('Read page → text')), OutlinedButton(onPressed: tidy, child: const Text('Tidy text'))]),
              if (aiNote.isNotEmpty) Hint(aiNote),
            ]),
            const Hint('Select tool (V): drag a block to move it, the corner dot to resize, the side dot to rewrap, double-tap to edit. Drag on empty space to select strokes. Two fingers scroll; once a stylus is used, fingers only scroll.'),
          ]),
        ),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    st = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final screenW = MediaQuery.sizeOf(context).width;
    final overlayPanel = screenW < 1100;
    if (page >= note.pages!.length) page = note.pages!.length - 1;
    final area = LayoutBuilder(builder: (context, box) {
      final pad = box.maxWidth < 600 ? 8.0 : 16.0;
      final cssW = (min(box.maxWidth - pad * 2, 980.0) * zoom).floorToDouble();
      scale = cssW / pageW;
      final cssH = cssW * pageH / pageW;
      final pageWidget = SizedBox(
        width: cssW,
        height: cssH,
        child: Listener(
          onPointerDown: onDown,
          onPointerHover: onHover,
          onPointerMove: onMove,
          onPointerUp: onUp,
          onPointerCancel: onUp,
          onPointerSignal: (e) {
            if (e is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed) {
              setState(() => zoom = (zoom * (e.scrollDelta.dy < 0 ? 1.1 : 1 / 1.1)).clamp(.5, 4));
            }
          },
          child: MouseRegion(
            cursor: tool == 'select' ? SystemMouseCursors.basic : SystemMouseCursors.precise,
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(3), boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 14, offset: Offset(0, 2))]),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: RepaintBoundary(child: CustomPaint(painter: _PagePainter(pg, st.hw, version, scale, st.hw.version))),
                  ),
                ),
              ),
              Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _OverlayPainter(this)))),
              if (tool == 'select') _selBar(),
            ]),
          ),
        ),
      );
      return ColoredBox(
        color: cs.surfaceContainerLow,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(dragDevices: {PointerDeviceKind.trackpad}),
          child: Scrollbar(
            controller: vScroll,
            child: SingleChildScrollView(
              controller: vScroll,
              child: SingleChildScrollView(
                controller: hScroll,
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: box.maxWidth),
                  child: Padding(padding: EdgeInsets.all(pad), child: Center(child: pageWidget)),
                ),
              ),
            ),
          ),
        ),
      );
    });
    final pager = Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SafeArea(
        top: false,
        child: Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
          IconButton(onPressed: page > 0 ? () => goPage(page - 1) : null, icon: const Icon(Icons.chevron_left)),
          Text('${page + 1} / ${note.pages!.length}'),
          IconButton(onPressed: page < note.pages!.length - 1 ? () => goPage(page + 1) : null, icon: const Icon(Icons.chevron_right)),
          TextButton.icon(onPressed: note.trashed ? null : addPage, icon: const Icon(Icons.add, size: 18), label: const Text('Page')),
          TextButton(onPressed: note.trashed ? null : deletePage, child: const Text('Delete page')),
        ]),
      ),
    );
    final exerciseBar = note.title == exerciseTitle && !st.zen
        ? Material(
            color: cs.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(children: [
                Icon(Icons.school_outlined, size: 18, color: cs.onPrimaryContainer),
                const SizedBox(width: 8),
                Expanded(child: Text('Copy each grey line on the empty line below it. Finished all 3 pages? Send it to your computer.', style: TextStyle(fontSize: 13, color: cs.onPrimaryContainer))),
                const SizedBox(width: 8),
                FilledButton.icon(onPressed: () => exportExercise(context), icon: const Icon(Icons.send_outlined, size: 18), label: const Text('Send to my computer')),
              ]),
            ),
          )
        : null;
    final main = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (!st.zen) _toolbar(cs), ?exerciseBar, Expanded(child: area), if (!st.zen) pager]);
    return Focus(
      focusNode: focus,
      onKeyEvent: _onKey,
      child: overlayPanel
          ? Stack(children: [
              Positioned.fill(child: main),
              if (panelOpen && !st.zen)
                Positioned(top: 0, bottom: 0, right: 0, child: Material(elevation: 12, child: SizedBox(width: min(330, screenW * .92), child: _panel(cs)))),
            ])
          : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: main), if (panelOpen && !st.zen) _panel(cs)]),
    );
  }
}

class _PagePainter extends CustomPainter {
  final CanvasPage page;
  final HwEngine hw;
  final int version, hwVersion;
  final double scale;
  _PagePainter(this.page, this.hw, this.version, this.scale, this.hwVersion);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(scale);
    paintPage(canvas, page, hw);
  }

  @override
  bool shouldRepaint(_PagePainter o) => o.version != version || o.scale != scale || o.page != page || o.hwVersion != hwVersion;
}

class _OverlayPainter extends CustomPainter {
  final _CanvasEditorState s;
  _OverlayPainter(this.s) : super(repaint: s.overlay);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(s.scale);
    final c = s.cur;
    if (c != null) {
      if (c.t == 'hl') {
        drawStroke(canvas, c.p, c.w, hexColor(c.c), alpha: .45, hl: true);
      } else {
        drawStroke(canvas, c.p, c.w, hexColor(c.c));
      }
    }
    final line = Paint()
      ..color = const Color(0xFF4F6BED)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 / s.scale;
    final d = s.drag;
    if (d != null && d['mode'] == 'rect') _dashRect(canvas, Rect.fromPoints(d['a'], d['b']), line);
    if (s.tool == 'select' && s.sel != null) {
      final bb = s.selBox();
      if (bb != null) {
        _dashRect(canvas, bb.inflate(6), line);
        if (s.sel is SelBlock) {
          final r = 9 / s.scale;
          for (final o in [Offset(bb.right + 6, bb.bottom + 6), Offset(bb.right + 6, bb.top + bb.height / 2)]) {
            canvas.drawCircle(o, r, Paint()..color = Colors.white);
            canvas.drawCircle(o, r, line);
          }
        }
      }
    }
  }

  void _dashRect(Canvas c, Rect r, Paint p) {
    final dash = 6 / s.scale, gap = 4 / s.scale;
    void seg(Offset a, Offset b) {
      final len = (b - a).distance;
      final dir = (b - a) / len;
      for (double t = 0; t < len; t += dash + gap) {
        c.drawLine(a + dir * t, a + dir * min(len, t + dash), p);
      }
    }

    seg(r.topLeft, r.topRight);
    seg(r.topRight, r.bottomRight);
    seg(r.bottomRight, r.bottomLeft);
    seg(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(_OverlayPainter o) => true;
}
