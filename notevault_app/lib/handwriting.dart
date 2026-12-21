// Handwriting engine: lays out text using the user's drawn glyphs (or a
// handwriting font with their traits) with deterministic natural variation.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'fonts.dart';
import 'models.dart';

/// Glyph cell geometry (100×100 units).
class G {
  static const asc = 18.0, xh = 44.0, base = 70.0, desc = 90.0, xu = 26.0;
}

/// The handwriting font: the user's joined script (files in
/// NoteX/MyHandwritingScript/). It joins its letters itself (OpenType
/// contextual alternates) and varies repeated letters, so words are laid out
/// whole, never letter by letter.
const handFont = 'MyHandwritingScript';
const handFontFallback = ['Caveat'];

/// The font's own slant in degrees: the profile's slant is applied relative to it.
const handFontSlantDeg = 9.6;

/// Font size per unit of text size (keeps the x-height the engine was tuned for).
const handFontScale = 1.9;

FontWeight handFontWeight(double pw) => pw > 3.4
    ? FontWeight.w700
    : pw < 1.6
    ? FontWeight.w300
    : FontWeight.w400;

Color hexColor(String h, [Color fallback = Colors.black]) {
  var s = h.replaceFirst('#', '');
  if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
  final v = int.tryParse(s, radix: 16);
  return v == null || s.length != 6 ? fallback : Color(0xFF000000 | v);
}

String colorHex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// Deterministic PRNG (mulberry32) — same sequence as the web version.
class Mulberry {
  int _a;
  Mulberry(int seed) : _a = seed & 0xFFFFFFFF;
  double next() {
    _a = (_a + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _imul(_a ^ (_a >>> 15), 1 | _a);
    t = ((t + _imul(t ^ (t >>> 7), 61 | t)) & 0xFFFFFFFF) ^ t;
    return ((t ^ (t >>> 14)) & 0xFFFFFFFF) / 4294967296.0;
  }

  static int _imul(int a, int b) =>
      ((a & 0xFFFFFFFF) * (b & 0xFFFFFFFF)) & 0xFFFFFFFF;
}

sealed class HwItem {
  final double x, y, rot, sh;
  HwItem(this.x, this.y, this.rot, this.sh);
}

class GlyphItem extends HwItem {
  final GlyphVariant v;
  final double u, a, ph;

  /// Joined (cursive) to the previous glyph item.
  final bool join;
  GlyphItem(
    this.v,
    super.x,
    super.y,
    this.u,
    this.a,
    super.rot,
    super.sh,
    this.ph, {
    this.join = false,
  });
}

class FontItem extends HwItem {
  final String ch;
  final double fs;
  FontItem(this.ch, super.x, super.y, this.fs, super.rot, super.sh);
}

class HwLayout {
  final List<HwItem> items;
  final List<String> lines;
  final double h, w;
  HwLayout(this.items, this.lines, this.h, this.w);
}

class HwEngine {
  HwProfile profile;
  int version = 1;
  HwEngine(this.profile);
  final _cache = <String, HwLayout>{};
  final _adv = <String, double>{};

  void bump() {
    version++;
    _cache.clear();
  }

  double fontAdvance(String ch, double fs) {
    final k = '$ch@${fs.toStringAsFixed(1)}';
    if (_adv.length > 5000) _adv.clear();
    return _adv[k] ??= (TextPainter(
      text: TextSpan(
        text: ch,
        style: TextStyle(
          fontFamily: handFont,
          fontFamilyFallback: handFontFallback,
          fontSize: fs,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout()).width;
  }

  double measureGlyphSlant() {
    double sum = 0, wsum = 0;
    for (final vs in profile.glyphs.values) {
      for (final v in vs) {
        for (final s in v.s) {
          for (var i = 3; i + 1 < s.length; i += 3) {
            var dx = s[i] - s[i - 3], dy = s[i + 1] - s[i - 2];
            final len = sqrt(dx * dx + dy * dy);
            if (len < 1.5 || dy.abs() < 2 * dx.abs()) continue;
            if (dy > 0) {
              dx = -dx;
              dy = -dy;
            }
            sum += atan2(dx, -dy) * len;
            wsum += len;
          }
        }
      }
    }
    return wsum == 0 ? 0 : sum / wsum * 180 / pi;
  }

  HwLayout layout(HwBlock b) {
    final key =
        '${b.text}\u0001${b.size}\u0001${b.w}\u0001${b.lh}\u0001${b.seed}\u0001$version';
    final c = _cache[key];
    if (c != null) return c;
    final T = profile.traits, gl = profile.glyphs, size = b.size, lh = b.lh;
    final r = Mulberry(b.seed);
    final fs = size * handFontScale;
    final joined = T.joined;
    bool joinable(String ch) => joined && _lower.hasMatch(ch);
    // Joined letters bring their own lead-in and tail: only a short link.
    final joinGap = T.spacing * 0.3;
    double gap(String ch) => joinable(ch) ? joinGap : T.spacing;
    final space = T.wordSpacing * size;
    double adv0(String ch) {
      final v = gl[ch];
      if (v != null && v.isNotEmpty) {
        final (a, c2) = v[0].bounds;
        return (c2 - a) * size / G.xu + gap(ch) * size;
      }
      return fontAdvance(ch, fs) + T.spacing * size * 0.5;
    }

    // A word with none of the user's drawn letters is set whole in the font,
    // so the font can join it.
    bool fontWord(String w) =>
        !w.characters.any((c) => gl[c]?.isNotEmpty ?? false);
    double wordW(String w) => fontWord(w)
        ? fontAdvance(w, fs)
        : w.characters.fold(0.0, (s, c) => s + adv0(c));
    final lines = <String>[];
    for (final para in b.text.replaceAll('\r', '').split('\n')) {
      if (para.trim().isEmpty) {
        lines.add('');
        continue;
      }
      var line = '';
      double lw = 0;
      for (final word in para.split(RegExp(r' +'))) {
        final ww = wordW(word);
        if (line.isNotEmpty && lw + space + ww > b.w) {
          lines.add(line);
          line = word;
          lw = ww;
        } else {
          line = line.isEmpty ? word : '$line $word';
          lw += (lw > 0 ? space : 0) + ww;
        }
      }
      lines.add(line);
    }
    final items = <HwItem>[];
    final extraSlant = (T.slant - profile.glyphSlant) * pi / 180;
    final fontSlant = (T.slant - handFontSlantDeg) * pi / 180;
    final wob = T.wobble;
    double maxX = 0;
    for (var li = 0; li < lines.length; li++) {
      final base = li * lh + lh * 0.72;
      final phase = r.next() * 6.28,
          tilt = (r.next() - .5) * wob * 0.03,
          freq = 0.25 + r.next() * 0.25;
      var x = (r.next() - .3) * size * 0.25 * wob;
      GlyphVariant? prevV; // previous letter, if it may lead into a join
      final words = lines[li].split(' ');
      for (var wi = 0; wi < words.length; wi++) {
        if (wi > 0) {
          x += space * (0.85 + r.next() * 0.3);
          prevV = null;
        }
        final word = words[wi];
        if (word.isEmpty) continue;
        if (fontWord(word)) {
          // the whole word in the font: it joins and varies its own letters,
          // so only a gentle per-word drift here
          final j2 = r.next(), j3 = r.next(), j4 = r.next(), j6 = r.next();
          final sc = 1 + (j2 - .5) * T.sizeVar;
          final y =
              base +
              sin(x / size * freq + phase) * wob * size * 0.16 +
              (j3 - .5) * wob * size * 0.06 +
              x * tilt;
          items.add(
            FontItem(
              word,
              x,
              y,
              fs * sc,
              (j4 - .5) * wob * 0.03,
              fontSlant + (j6 - .5) * 0.04,
            ),
          );
          x += fontAdvance(word, fs * sc);
          continue;
        }
        for (final ch in word.characters) {
          final j1 = r.next(),
              j2 = r.next(),
              j3 = r.next(),
              j4 = r.next(),
              j5 = r.next(),
              j6 = r.next();
          final sc = 1 + (j2 - .5) * 2 * T.sizeVar;
          final vs = gl[ch];
          final drawn = vs != null && vs.isNotEmpty;
          final v = drawn
              ? vs[(j5 * vs.length).floor().clamp(0, vs.length - 1)]
              : null;
          // Join only when the previous letter ends where a link can leave
          // and this one starts where a link can enter.
          final jn =
              v != null &&
              prevV != null &&
              joinable(ch) &&
              prevV.joinPoints.$2 != null &&
              v.joinPoints.$1 != null;
          if (jn) x += (joinGap - T.spacing) * size;
          // Joined letters ride one smooth baseline: less per-letter bounce.
          final jit = jn ? 0.35 : 1.0;
          final y =
              base +
              sin(x / size * freq + phase) * wob * size * 0.16 +
              (j3 - .5) * wob * size * 0.1 * jit +
              x * tilt;
          final rot = (j4 - .5) * wob * 0.07 * jit;
          if (v != null) {
            final (a, c2) = v.bounds;
            final u = size / G.xu * sc;
            items.add(
              GlyphItem(
                v,
                x,
                y,
                u,
                a,
                rot,
                extraSlant + (j6 - .5) * 0.05,
                j1 * 6.28,
                join: jn,
              ),
            );
            x += (c2 - a) * u + T.spacing * size * (0.75 + j1 * 0.5);
          } else {
            final aw = fontAdvance(ch, fs * sc);
            items.add(
              FontItem(ch, x, y, fs * sc, rot, fontSlant + (j6 - .5) * 0.06),
            );
            x += aw + T.spacing * size * 0.5 * (0.75 + j1 * 0.5);
          }
          prevV = v != null && joinable(ch) ? v : null;
        }
      }
      maxX = max(maxX, x);
    }
    final out = HwLayout(items, lines, max(1, lines.length) * lh, maxX);
    if (_cache.length > 400) _cache.clear();
    return _cache[key] = out;
  }

  HwLayout paint(Canvas canvas, HwBlock b) {
    final L = layout(b), T = profile.traits;
    final col = hexColor(b.color ?? T.color);
    final pw = T.width * (b.size / 22);
    canvas.save();
    canvas.translate(b.x, b.y);
    List<double>? exit; // previous glyph's exit point, page units
    for (final it in L.items) {
      switch (it) {
        case GlyphItem():
          final c = cos(it.rot), s = sin(it.rot), tn = tan(it.sh);
          List<double> tf(List<double> st, int i) {
            var X = (st[i] - it.a) * it.u, Y = (st[i + 1] - G.base) * it.u;
            X += sin(st[i + 1] * 0.09 + it.ph) * 0.35 * it.u * T.wobble;
            X -= Y * tn;
            return [it.x + X * c - Y * s, it.y + X * s + Y * c, st[i + 2]];
          }
          final (entryG, exitG) = it.v.joinPoints;
          if (it.join && exit != null && entryG != null) {
            final en = tf(entryG, 0);
            // Never draw a long or backwards link; leave the pair unjoined.
            if (en[0] >= exit[0] - b.size * 0.1 &&
                en[0] - exit[0] < b.size * 1.2) {
              drawStroke(canvas, joinCurve(exit, en, b.size), pw, col);
            }
          }
          for (final st in it.v.s) {
            final pts = <double>[];
            for (var i = 0; i + 2 < st.length; i += 3) {
              pts.addAll(tf(st, i));
            }
            drawStroke(canvas, pts, pw, col);
          }
          exit = exitG == null ? null : tf(exitG, 0);
        case FontItem():
          exit = null;
          canvas.save();
          canvas.translate(it.x, it.y);
          canvas.transform(
            Float64List.fromList([
              1,
              0,
              0,
              0,
              -tan(it.sh),
              1,
              0,
              0,
              0,
              0,
              1,
              0,
              0,
              0,
              0,
              1,
            ]),
          );
          canvas.rotate(it.rot);
          final tp = TextPainter(
            text: TextSpan(
              text: it.ch,
              style: TextStyle(
                fontFamily: handFont,
                fontFamilyFallback: handFontFallback,
                fontSize: it.fs,
                color: col,
                fontWeight: handFontWeight(pw),
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(
            canvas,
            Offset(
              0,
              -tp.computeDistanceToActualBaseline(TextBaseline.alphabetic),
            ),
          );
          canvas.restore();
      }
    }
    canvas.restore();
    return L;
  }
}

final _lower = RegExp(r'[a-z]');

/// A cursive connecting stroke from [a] (exit of one letter) to [b] (entry
/// of the next), as flat [x,y,p,...]. It leaves [a] heading right and swings
/// into [b] from below (or above, when the entry sits lower), like a pen
/// that never lifts.
List<double> joinCurve(List<double> a, List<double> b, double size) {
  final dx = b[0] - a[0], dy = b[1] - a[1];
  final w = max(dx.abs(), size * 0.35);
  final c1x = a[0] + w * 0.45, c1y = a[1] + dy * 0.1;
  final c2x = b[0] - w * 0.3, c2y = b[1] - dy * 0.45;
  final n = max(4, (sqrt(dx * dx + dy * dy) / 2).ceil()).clamp(4, 40);
  final out = <double>[];
  final p0 = (a[2] + b[2]) / 2 * 0.85;
  for (var k = 0; k <= n; k++) {
    final t = k / n, u = 1 - t;
    final x =
        u * u * u * a[0] +
        3 * u * u * t * c1x +
        3 * u * t * t * c2x +
        t * t * t * b[0];
    final y =
        u * u * u * a[1] +
        3 * u * u * t * c1y +
        3 * u * t * t * c2y +
        t * t * t * b[1];
    // Lighter in the middle, matching the letters' pressure at both ends.
    final p = k == 0
        ? a[2]
        : k == n
        ? b[2]
        : p0 * (1 - 0.25 * sin(pi * t));
    out
      ..add(x)
      ..add(y)
      ..add(p);
  }
  return out;
}

/// Variable-width smoothed stroke; pts = flat [x,y,p,...].
void drawStroke(
  Canvas canvas,
  List<double> pts,
  double w,
  Color color, {
  double alpha = 1,
  bool hl = false,
}) {
  final n = pts.length ~/ 3;
  if (n == 0) return;
  final paint = Paint()
    ..color = color.withValues(alpha: alpha)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;
  if (hl) {
    paint
      ..strokeWidth = w
      ..blendMode = BlendMode.multiply;
    final path = Path()..moveTo(pts[0], pts[1]);
    for (var i = 1; i < n; i++) {
      path.lineTo(pts[i * 3], pts[i * 3 + 1]);
    }
    if (n == 1) path.lineTo(pts[0] + .1, pts[1]);
    canvas.drawPath(path, paint);
    return;
  }
  double pw(double p) => w * (0.35 + 1.3 * p);
  if (n == 1) {
    canvas.drawCircle(
      Offset(pts[0], pts[1]),
      pw(pts[2]) / 2,
      Paint()..color = paint.color,
    );
    return;
  }
  if (n == 2) {
    paint.strokeWidth = pw(pts[2]);
    canvas.drawLine(Offset(pts[0], pts[1]), Offset(pts[3], pts[4]), paint);
    return;
  }
  var px = pts[0], py = pts[1];
  for (var i = 1; i < n - 1; i++) {
    final x = pts[i * 3],
        y = pts[i * 3 + 1],
        nx = pts[i * 3 + 3],
        ny = pts[i * 3 + 4];
    final mx = (x + nx) / 2, my = (y + ny) / 2;
    paint.strokeWidth = pw((pts[i * 3 + 2] + pts[i * 3 - 1]) / 2);
    canvas.drawPath(
      Path()
        ..moveTo(px, py)
        ..quadraticBezierTo(x, y, mx, my),
      paint,
    );
    px = mx;
    py = my;
  }
  paint.strokeWidth = pw(pts[pts.length - 1]);
  canvas.drawLine(
    Offset(px, py),
    Offset(pts[pts.length - 3], pts[pts.length - 2]),
    paint,
  );
}

// ---------------------------------------------------------------- pages
const double pageW = 1240, pageH = 1754;
const ruleTop = 150.0, ruleGap = 48.0, ruleMargin = 150.0;

void drawPageBackground(Canvas c, String bg) {
  c.drawRect(
    const Rect.fromLTWH(0, 0, pageW, pageH),
    Paint()..color = Colors.white,
  );
  final p = Paint()..style = PaintingStyle.stroke;
  if (bg == 'ruled') {
    p
      ..color = const Color(0xFFB9CBE8)
      ..strokeWidth = 1.4;
    for (var y = ruleTop; y < pageH - 40; y += ruleGap) {
      c.drawLine(Offset(0, y), Offset(pageW, y), p);
    }
    c.drawLine(
      const Offset(ruleMargin, 0),
      const Offset(ruleMargin, pageH),
      Paint()
        ..color = const Color(0xFFF0A8A8)
        ..strokeWidth = 1.6,
    );
  } else if (bg == 'dots') {
    final d = Paint()..color = const Color(0xFFB5B8C2);
    for (var y = 40.0; y < pageH; y += 40) {
      for (var x = 40.0; x < pageW; x += 40) {
        c.drawCircle(Offset(x, y), 2, d);
      }
    }
  } else if (bg == 'graph') {
    var k = 0;
    for (var x = 0.0; x <= pageW; x += 31, k++) {
      p
        ..color = k % 5 == 0 ? const Color(0xFFB9C6DC) : const Color(0xFFDDE4EF)
        ..strokeWidth = k % 5 == 0 ? 1.4 : 1;
      c.drawLine(Offset(x, 0), Offset(x, pageH), p);
    }
    k = 0;
    for (var y = 0.0; y <= pageH; y += 31, k++) {
      p
        ..color = k % 5 == 0 ? const Color(0xFFB9C6DC) : const Color(0xFFDDE4EF)
        ..strokeWidth = k % 5 == 0 ? 1.4 : 1;
      c.drawLine(Offset(0, y), Offset(pageW, y), p);
    }
  }
}

// ---------------------------------------------------------------- typed text boxes
TextAlign textAlignOf(String a) => switch (a) { 'center' => TextAlign.center, 'right' => TextAlign.right, _ => TextAlign.left };

/// Style of a typed text box; [scale] maps page units to screen pixels.
TextStyle textBoxStyle(HwBlock b, {double scale = 1}) {
  final fs = b.size * fontScaleOf(b.font);
  return fontStyleOf(b.font).copyWith(
    fontSize: fs * scale,
    height: b.lh / fs,
    color: hexColor(b.color ?? '#1d1d1f'),
    fontWeight: b.bold ? FontWeight.w700 : FontWeight.w400,
    fontStyle: b.italic ? FontStyle.italic : FontStyle.normal,
    decoration: b.underline ? TextDecoration.underline : TextDecoration.none,
  );
}

final _tbCache = <String, TextPainter>{};
TextPainter textBoxPainter(HwBlock b) {
  final key = '${b.text}\u0001${b.font}\u0001${b.size}\u0001${b.w}\u0001${b.lh}\u0001${b.bold}${b.italic}${b.underline}${b.align}\u0001${b.color}';
  final hit = _tbCache[key];
  if (hit != null) return hit;
  if (_tbCache.length > 300) {
    for (final t in _tbCache.values) {
      t.dispose();
    }
    _tbCache.clear();
  }
  final w = max(20.0, b.w);
  return _tbCache[key] = TextPainter(
    text: TextSpan(text: b.text.isEmpty ? ' ' : b.text, style: textBoxStyle(b)),
    textDirection: TextDirection.ltr,
    textAlign: textAlignOf(b.align),
  )..layout(minWidth: w, maxWidth: w);
}

void paintTextBox(Canvas c, HwBlock b) => textBoxPainter(b).paint(c, Offset(b.x, b.y));

/// Distance from a text box's top to its first baseline (for lining up with rules).
double textBoxBaseline(HwBlock b) => textBoxPainter(b).computeDistanceToActualBaseline(TextBaseline.alphabetic);

/// The area a block covers on the page, whatever kind it is.
Size blockSize(HwEngine hw, HwBlock b) {
  if (b.typed) return Size(b.w, b.lh);
  if (b.isTextBox) {
    final tp = textBoxPainter(b);
    return Size(max(20, b.w), max(tp.height, b.lh));
  }
  final L = hw.layout(b);
  return Size(max(b.w, 20), L.h);
}

void paintPage(Canvas c, CanvasPage pg, HwEngine hw, {bool background = true, String? skipId}) {
  if (background) drawPageBackground(c, pg.bg);
  c.saveLayer(const Rect.fromLTWH(0, 0, pageW, pageH), Paint());
  for (final s in pg.strokes) {
    if (s.t == 'hl') {
      drawStroke(c, s.p, s.w, hexColor(s.c), alpha: .45, hl: true);
    }
  }
  c.restore();
  for (final s in pg.strokes) {
    if (s.t != 'hl') drawStroke(c, s.p, s.w, hexColor(s.c));
  }
  for (final b in pg.blocks) {
    if (b.id == skipId) continue; // being edited on screen
    if (b.typed) {
      paintTyped(c, b);
    } else if (b.isTextBox) {
      paintTextBox(c, b);
    } else {
      hw.paint(c, b);
    }
  }
}

/// Printed (non-handwritten) text, first line's baseline at the same place a
/// handwritten block's would be.
void paintTyped(Canvas c, HwBlock b) {
  final tp = TextPainter(
    text: TextSpan(
      text: b.text,
      style: TextStyle(
        fontFamily: 'Roboto',
        fontSize: b.size,
        height: b.lh / b.size,
        color: hexColor(b.color ?? '#9aa0ad'),
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1, // one ruled line; never spill onto the writing line below
    ellipsis: '…',
  )..layout(maxWidth: b.w);
  final asc = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  tp.paint(c, Offset(b.x, b.y + b.lh * 0.72 - asc));
}

/// Render a page to an image at [scale]× (1 = 1240×1754 px).
Future<ui.Image> renderPageImage(
  CanvasPage pg,
  HwEngine hw,
  double scale,
) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.scale(scale);
  paintPage(c, pg, hw);
  return rec.endRecording().toImage(
    (pageW * scale).round(),
    (pageH * scale).round(),
  );
}
