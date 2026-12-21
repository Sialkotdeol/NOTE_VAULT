import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../handwriting.dart';
import '../models.dart';
import '../services.dart';
import '../state.dart';
import 'common.dart';
import 'dialogs.dart';

const glyphSets = {
  'a–z': 'abcdefghijklmnopqrstuvwxyz',
  'A–Z': 'ABCDEFGHIJKLMNOPQRSTUVWXYZ',
  '0–9': '0123456789',
  'Punctuation': '.,;:!?\'"-()&@#/+=%*',
};
const sampleText = 'The quick brown fox jumps over the lazy dog.\nNoteVault — written by me, 2026!';

Future<void> showProfile(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ProfileScreen()));

class ProfileScreen extends StatefulWidget {
  final int initialTab;
  const ProfileScreen({super.key, this.initialTab = 0});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late AppState st;
  String set = 'a–z', ch = 'a';
  List<List<double>> strokes = [];
  List<double>? drawing;
  int previewSeed = 1234;
  PhotoStyle? photo;
  Uint8List? photoBytes;
  String photoState = '';

  HwProfile get P => st.hw.profile;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    st = AppScope.of(context);
  }

  List<double> _pt(PointerEvent e, double size) {
    final pr = e.kind == PointerDeviceKind.stylus ? (e.pressure <= 0 ? .5 : e.pressure.clamp(.05, 1.0)) : .5;
    return [e.localPosition.dx / size * 100, e.localPosition.dy / size * 100, pr];
  }

  void go(String c) => setState(() {
        ch = c;
        strokes = [];
        drawing = null;
      });

  void step(int d) {
    final all = glyphSets.values.join();
    final i = all.indexOf(ch);
    final n = all[(i + d + all.length) % all.length];
    set = glyphSets.keys.firstWhere((k) => glyphSets[k]!.contains(n));
    go(n);
  }

  Future<void> saveVariant() async {
    if (strokes.isEmpty) return toast(context, 'Draw the character first');
    final vs = P.glyphs.putIfAbsent(ch, () => []);
    if (vs.length >= 3) vs.removeAt(0);
    vs.add(GlyphVariant(strokes.map((s) => s.map((v) => (v * 100).round() / 100).toList()).toList()));
    P.glyphSlant = st.hw.measureGlyphSlant();
    await st.saveProfile();
    final first = vs.length == 1;
    setState(() => strokes = []);
    if (first) Future.delayed(const Duration(milliseconds: 150), () => mounted ? step(1) : null);
  }

  Future<void> deleteVariant(int i) async {
    final vs = P.glyphs[ch]!;
    vs.removeAt(i);
    if (vs.isEmpty) P.glyphs.remove(ch);
    P.glyphSlant = st.hw.measureGlyphSlant();
    await st.saveProfile();
    setState(() {});
  }

  Widget _drawTab() {
    final cs = Theme.of(context).colorScheme;
    final vs = P.glyphs[ch] ?? [];
    return LayoutBuilder(builder: (context, box) {
      final padSize = min(300.0, box.maxWidth - 32);
      final pad = Column(children: [
        SizedBox(
          width: padSize,
          height: padSize,
          child: Listener(
            onPointerDown: (e) => setState(() => drawing = _pt(e, padSize)),
            onPointerMove: (e) {
              if (drawing != null) setState(() => drawing!.addAll(_pt(e, padSize)));
            },
            onPointerUp: (_) => setState(() {
              if (drawing != null) {
                if (drawing!.length == 3) drawing!.addAll([drawing![0] + .2, drawing![1] + .2, drawing![2]]);
                strokes.add(drawing!);
                drawing = null;
              }
            }),
            child: Container(
              decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(10)),
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(painter: GlyphPainter([...strokes, ?drawing], ghost: ch)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 6, alignment: WrapAlignment.center, children: [
          OutlinedButton(onPressed: () => step(-1), child: const Text('‹ Prev')),
          OutlinedButton(onPressed: () => setState(() => strokes = []), child: const Text('Clear')),
          FilledButton(onPressed: saveVariant, child: const Text('Save variant')),
          OutlinedButton(onPressed: () => step(1), child: const Text('Next ›')),
        ]),
      ]);
      final side = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Text('Character: ', style: TextStyle(fontSize: 15)), Text(ch, style: const TextStyle(fontSize: 26, fontFamily: 'monospace'))]),
        const SizedBox(height: 8),
        vs.isEmpty
            ? const Hint('No saved variants for this character yet.')
            : Wrap(spacing: 8, children: [
                for (var i = 0; i < vs.length; i++)
                  Stack(clipBehavior: Clip.none, children: [
                    Container(width: 64, height: 64, decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8)), clipBehavior: Clip.antiAlias, child: CustomPaint(painter: GlyphPainter(vs[i].s))),
                    Positioned(right: -8, top: -8, child: InkWell(onTap: () => deleteVariant(i), child: CircleAvatar(radius: 10, backgroundColor: cs.error, child: const Icon(Icons.close, size: 12, color: Colors.white)))),
                  ]),
              ]),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final c in glyphSets[set]!.split(''))
            InkWell(
              onTap: () => go(c),
              child: Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(border: Border.all(color: c == ch ? cs.primary : cs.outlineVariant, width: c == ch ? 2 : 1), borderRadius: BorderRadius.circular(8)),
                clipBehavior: Clip.antiAlias,
                child: Stack(children: [
                  Positioned.fill(child: CustomPaint(painter: GlyphPainter(P.glyphs[c]?.firstOrNull?.s ?? const []))),
                  Positioned(left: 5, top: 2, child: Text(c, style: const TextStyle(fontSize: 11, color: Colors.grey, fontFamily: 'monospace'))),
                  if ((P.glyphs[c] ?? []).isNotEmpty) Positioned(right: 4, bottom: 2, child: Text('✓${P.glyphs[c]!.length}', style: const TextStyle(fontSize: 10, color: Color(0xFF2F9E66), fontWeight: FontWeight.w700))),
                ]),
              ),
            ),
        ]),
      ]);
      return ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          margin: const EdgeInsets.only(bottom: 14),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [Icon(Icons.school_outlined, size: 20), SizedBox(width: 8), Text('Handwriting exercise for the AI', style: TextStyle(fontWeight: FontWeight.w700))]),
              const SizedBox(height: 6),
              const Text('3 pages of printed lines (about 15–20 minutes). Copy each line underneath it with your stylus, in your normal everyday handwriting — not your neatest. It covers every letter, the most common letter joins, capitals, numbers and punctuation, so an AI can learn how you write.', style: TextStyle(fontSize: 13)),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () async {
                  final nav = Navigator.of(context);
                  await st.openExercise();
                  nav.pop();
                },
                icon: const Icon(Icons.edit_note),
                label: const Text('Start / continue the exercise'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => exportExercise(context),
                icon: const Icon(Icons.send_outlined),
                label: const Text('Send the exercise to my computer'),
              ),
              const Text('Opens the Share screen: pick Drive (or Gmail / Nearby Share). Only the exercise is sent, none of your other notes.', style: TextStyle(fontSize: 12)),
            ]),
          ),
        ),
        const Hint('Write each character on the pad, sitting it on the solid baseline. Save up to 3 variants per character — NoteVault picks between them at random so repeated letters don’t look stamped. Mouse, touch and stylus all work. For joined writing, draw each lowercase letter as you would inside a word: start on the left with the lead-in stroke and finish on the right with the outgoing tail.'),
        const SizedBox(height: 12),
        Wrap(spacing: 6, children: [for (final k in glyphSets.keys) ChoiceChip(label: Text(k), selected: set == k, onSelected: (_) {
              set = k;
              go(glyphSets[k]![0]);
            })]),
        const SizedBox(height: 14),
        box.maxWidth > 700
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [pad, const SizedBox(width: 20), Expanded(child: side)])
            : Column(children: [pad, const SizedBox(height: 16), side]),
      ]);
    });
  }

  Widget _slider(String label, double v, double a, double b, void Function(double) f) => Row(children: [
        SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 13))),
        Expanded(child: Slider(value: v.clamp(a, b), min: a, max: b, onChanged: (x) => setState(() => f(x)), onChangeEnd: (_) => st.saveProfile())),
        SizedBox(width: 44, child: Text(v.toStringAsFixed(2), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, fontFamily: 'monospace'))),
      ]);

  Widget _traitsTab() {
    final T = P.traits;
    void upd(void Function() f) {
      f();
      st.hw.bump();
    }

    return ListView(padding: const EdgeInsets.all(16), children: [
      Container(
        height: 150,
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Theme.of(context).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(10)),
        clipBehavior: Clip.antiAlias,
        child: CustomPaint(painter: _PreviewPainter(st.hw, previewSeed, st.hw.version)),
      ),
      const SizedBox(height: 4),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: T.joined,
        onChanged: (v) {
          setState(() => upd(() => T.joined = v));
          st.saveProfile();
        },
        title: const Text('Joined (cursive) writing'),
        subtitle: const Text('Links lowercase letters inside a word, but only letters you drew to be joined: start with a lead-in from the bottom left and finish with a tail to the right. Print letters stay unjoined.'),
      ),
      _slider('Stroke weight', T.width, .6, 8, (v) => upd(() => T.width = v)),
      _slider('Slant (°)', T.slant, -30, 30, (v) => upd(() => T.slant = v)),
      _slider('Letter spacing', T.spacing, -.3, .8, (v) => upd(() => T.spacing = v)),
      _slider('Word spacing', T.wordSpacing, .3, 1.8, (v) => upd(() => T.wordSpacing = v)),
      _slider('Wobble', T.wobble, 0, 1.2, (v) => upd(() => T.wobble = v)),
      _slider('Size variation', T.sizeVar, 0, .3, (v) => upd(() => T.sizeVar = v)),
      _slider('Line height', T.lineHeight, 1.6, 4, (v) => upd(() => T.lineHeight = v)),
      const SizedBox(height: 6),
      const Text('Ink colour'),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final h in ['#1d1d1f', '#1b2a6b', '#2563eb', '#0f5132', '#7a1f1f', '#5b3a8c', '#4a4a4a'])
          InkWell(
            onTap: () {
              setState(() => upd(() => T.color = h));
              st.saveProfile();
            },
            customBorder: const CircleBorder(),
            child: Container(width: 30, height: 30, decoration: BoxDecoration(color: hexColor(h), shape: BoxShape.circle, border: Border.all(color: T.color == h ? Theme.of(context).colorScheme.primary : Colors.transparent, width: 3))),
          ),
        ActionChip(
          label: const Text('Custom…'),
          onPressed: () async {
            final v = await textDialog(context, 'Ink colour', 'Hex colour', value: T.color);
            if (v != null && RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(v.trim())) {
              setState(() => upd(() => T.color = v.trim().startsWith('#') ? v.trim() : '#${v.trim()}'));
              st.saveProfile();
            }
          },
        ),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton(
          onPressed: () async {
            if (P.glyphCount == 0) return toast(context, 'Draw some letters first');
            P.glyphSlant = st.hw.measureGlyphSlant();
            setState(() => upd(() => T.slant = (P.glyphSlant * 2).round() / 2));
            await st.saveProfile();
            if (mounted) toast(context, 'Detected slant ${T.slant}°');
          },
          child: const Text('Auto-detect from my letters'),
        ),
        OutlinedButton.icon(onPressed: () => setState(() => previewSeed = Random().nextInt(1 << 30)), icon: const Icon(Icons.casino_outlined, size: 18), label: const Text('Re-roll preview')),
      ]),
      const SizedBox(height: 10),
      const Hint('Slant tilts the handwriting font, and adds to your drawn letters relative to their natural slant. Wobble adds baseline drift and per-letter rotation; size variation keeps repeats from looking identical.'),
    ]);
  }

  Future<void> _pickPhoto() async {
    final f = await pickFiles(image: true);
    if (f.isEmpty) return;
    setState(() {
      photoBytes = f.first.bytes;
      photoState = 'Analysing…';
      photo = null;
    });
    try {
      final r = await analyseHandwritingPhoto(f.first.bytes);
      setState(() {
        photo = r;
        photoState = '';
      });
    } catch (e) {
      setState(() => photoState = 'Could not analyse: ${e.toString().replaceFirst('Exception: ', '')}');
    }
  }

  Widget _photoTab() {
    final r = photo;
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Hint('Choose or take a photo of a few lines of your handwriting (dark ink on light paper, shot straight on). It is analysed on this device — nothing is uploaded — to estimate ink colour, stroke weight, slant, letter spacing, word spacing and baseline wobble.'),
      const SizedBox(height: 12),
      Row(children: [FilledButton.icon(onPressed: _pickPhoto, icon: const Icon(Icons.image_outlined), label: const Text('Choose photo…')), const SizedBox(width: 12), Expanded(child: Hint(photoState))]),
      if (photoBytes != null) Padding(padding: const EdgeInsets.only(top: 12), child: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(photoBytes!, height: 220, fit: BoxFit.contain))),
      if (r != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Section('Detected style', [
            Wrap(spacing: 22, runSpacing: 6, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [const Text('Ink: '), Container(width: 14, height: 14, decoration: BoxDecoration(color: hexColor(r.color), borderRadius: BorderRadius.circular(4))), Text(' ${r.color}')]),
              Text('Slant: ${r.slant.toStringAsFixed(1)}°'),
              Text('Stroke weight: ${r.width.toStringAsFixed(2)}'),
              Text('Letter spacing: ${r.spacing.toStringAsFixed(2)}'),
              Text('Word spacing: ${r.wordSpacing.toStringAsFixed(2)}'),
              Text('Wobble: ${r.wobble.toStringAsFixed(2)}'),
              Text('Lines found: ${r.lines}'),
            ]),
            FilledButton(
              onPressed: () async {
                P.traits
                  ..color = r.color
                  ..slant = r.slant
                  ..width = r.width
                  ..spacing = r.spacing
                  ..wordSpacing = r.wordSpacing
                  ..wobble = r.wobble;
                await st.saveProfile();
                if (mounted) toast(context, 'Style applied');
              },
              child: const Text('Apply to my profile'),
            ),
          ]),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('My Handwriting'),
          actions: [
            Center(child: Padding(padding: const EdgeInsets.only(right: 8), child: Hint('${P.glyphCount} characters drawn'))),
            TextButton(
              onPressed: () async {
                if (!await confirmDialog(context, 'Reset handwriting profile?', 'All drawn letters and traits will be removed.', 'Reset')) return;
                st.hw.profile = HwProfile();
                await st.saveProfile();
                setState(() {});
              },
              child: Text('Reset', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          ],
          bottom: const TabBar(tabs: [Tab(text: 'Draw letters'), Tab(text: 'Style traits'), Tab(text: 'From a photo')]),
        ),
        body: TabBarView(physics: const NeverScrollableScrollPhysics(), children: [_drawTab(), _traitsTab(), _photoTab()]),
      ),
    );
  }
}

/// Draws glyph guide lines + strokes in a square (100-unit cell).
class GlyphPainter extends CustomPainter {
  final List<List<double>> strokes;
  final String? ghost;
  GlyphPainter(this.strokes, {this.ghost});
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 100;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    void line(double y, Color c) => canvas.drawLine(Offset(0, y * k), Offset(size.width, y * k), Paint()
      ..color = c
      ..strokeWidth = max(1, k / 4));
    line(G.asc, const Color(0xFFE3E6EE));
    line(G.xh, const Color(0xFFC9D3EA));
    line(G.base, const Color(0xFF7E95C9));
    line(G.desc, const Color(0xFFE3E6EE));
    if (ghost != null) {
      final tp = TextPainter(text: TextSpan(text: ghost, style: TextStyle(fontFamily: handFont, fontSize: (G.base - G.asc) * k * 1.3, color: const Color(0x1F000000))), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(50 * k - tp.width / 2, G.base * k - tp.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
    }
    canvas.save();
    canvas.scale(k);
    for (final s in strokes) {
      drawStroke(canvas, s, 3, const Color(0xFF1D1D1F));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(GlyphPainter o) => true;
}

class _PreviewPainter extends CustomPainter {
  final HwEngine hw;
  final int seed, version;
  _PreviewPainter(this.hw, this.seed, this.version);
  @override
  void paint(Canvas canvas, Size size) {
    hw.paint(canvas, HwBlock(id: 'preview', text: sampleText, x: 14, y: 6, size: 15, w: size.width - 28, lh: 15 * hw.profile.traits.lineHeight, seed: seed));
  }

  @override
  bool shouldRepaint(_PreviewPainter o) => o.seed != seed || o.version != version;
}
