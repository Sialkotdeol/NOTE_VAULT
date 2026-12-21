// Small Markdown parser + Flutter renderer (GFM subset: headings, lists,
// task lists, tables, code, quotes, rules, links, images, #tags, ==mark==).
import 'package:flutter/gestures.dart';
import 'fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

// ---------------------------------------------------------------- parsing
sealed class MdBlock {}

class MdHeading extends MdBlock {
  final int level;
  final String text;
  MdHeading(this.level, this.text);
}

class MdPara extends MdBlock {
  final List<String> lines;
  MdPara(this.lines);
}

class MdCode extends MdBlock {
  final String lang, code;
  MdCode(this.lang, this.code);
}

class MdQuote extends MdBlock {
  final List<MdBlock> children;
  MdQuote(this.children);
}

class MdRule extends MdBlock {}

class MdTable extends MdBlock {
  final List<String> head;
  final List<TextAlign> align;
  final List<List<String>> rows;
  MdTable(this.head, this.align, this.rows);
}

class MdItem {
  final int depth, line, number;
  final bool ordered;
  final bool? task; // null = not a task, else checked state
  final String text;
  MdItem(this.depth, this.line, this.ordered, this.number, this.task, this.text);
}

class MdList extends MdBlock {
  final List<MdItem> items;
  MdList(this.items);
}

final _listRe = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$');
final _hrRe = RegExp(r'^\s{0,3}([-*_])(\s*\1){2,}\s*$');
final _headRe = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$');
final _fenceRe = RegExp(r'^\s*(```|~~~)\s*([\w+#.\-]*)');
final _tableSepRe = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');
final _taskRe = RegExp(r'^\[([ xX])\]\s?(.*)$', dotAll: true);

List<MdBlock> parseMarkdown(String src, [int lineOffset = 0]) {
  final L = src.replaceAll('\r\n', '\n').split('\n');
  final out = <MdBlock>[];
  var i = 0;
  bool blank(String l) => l.trim().isEmpty;
  bool startsBlock(String l) => RegExp(r'^\s{0,3}(#{1,6}\s|```|~~~|>)').hasMatch(l) || _listRe.hasMatch(l) || _hrRe.hasMatch(l);
  List<String> cells(String l) {
    var t = l.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|')) t = t.substring(0, t.length - 1);
    return t.split('|').map((c) => c.trim()).toList();
  }

  while (i < L.length) {
    final line = L[i];
    if (blank(line)) {
      i++;
      continue;
    }
    RegExpMatch? m;
    if ((m = _fenceRe.firstMatch(line)) != null) {
      final fence = m!.group(1)!, lang = m.group(2) ?? '';
      final buf = <String>[];
      i++;
      while (i < L.length && !L[i].trim().startsWith(fence)) {
        buf.add(L[i++]);
      }
      i++;
      out.add(MdCode(lang, buf.join('\n')));
      continue;
    }
    if ((m = _headRe.firstMatch(line)) != null) {
      out.add(MdHeading(m!.group(1)!.length, m.group(2)!));
      i++;
      continue;
    }
    if (_hrRe.hasMatch(line)) {
      out.add(MdRule());
      i++;
      continue;
    }
    if (RegExp(r'^\s{0,3}>').hasMatch(line)) {
      final buf = <String>[];
      while (i < L.length && RegExp(r'^\s{0,3}>').hasMatch(L[i])) {
        buf.add(L[i++].replaceFirst(RegExp(r'^\s{0,3}>\s?'), ''));
      }
      out.add(MdQuote(parseMarkdown(buf.join('\n'))));
      continue;
    }
    if (line.contains('|') && i + 1 < L.length && _tableSepRe.hasMatch(L[i + 1])) {
      final head = cells(line);
      final al = cells(L[i + 1]).map((c) => c.startsWith(':') && c.endsWith(':') ? TextAlign.center : c.endsWith(':') ? TextAlign.right : TextAlign.left).toList();
      i += 2;
      final rows = <List<String>>[];
      while (i < L.length && L[i].contains('|') && !blank(L[i])) {
        final r = cells(L[i++]);
        rows.add(List.generate(head.length, (k) => k < r.length ? r[k] : ''));
      }
      out.add(MdTable(head, List.generate(head.length, (k) => k < al.length ? al[k] : TextAlign.left), rows));
      continue;
    }
    if (_listRe.hasMatch(line)) {
      final raw = <(int, int, bool, int, String)>[]; // indent, line, ordered, number, text
      while (i < L.length) {
        final lm = _listRe.firstMatch(L[i]);
        if (lm != null) {
          final marker = lm.group(2)!;
          final ordered = RegExp(r'\d').hasMatch(marker);
          raw.add((lm.group(1)!.replaceAll('\t', '  ').length, i + lineOffset, ordered, ordered ? int.parse(marker.replaceAll(RegExp(r'[.)]'), '')) : 0, lm.group(3)!));
          i++;
        } else if (!blank(L[i]) && RegExp(r'^\s+\S').hasMatch(L[i]) && raw.isNotEmpty) {
          final last = raw.removeLast();
          raw.add((last.$1, last.$2, last.$3, last.$4, '${last.$5}\n${L[i].trim()}'));
          i++;
        } else if (blank(L[i]) && i + 1 < L.length && _listRe.hasMatch(L[i + 1])) {
          i++;
        } else {
          break;
        }
      }
      final stack = <int>[];
      final items = <MdItem>[];
      for (final r in raw) {
        while (stack.isNotEmpty && r.$1 < stack.last) {
          stack.removeLast();
        }
        if (stack.isEmpty || r.$1 > stack.last) stack.add(r.$1);
        final tm = _taskRe.firstMatch(r.$5);
        items.add(MdItem(stack.length - 1, r.$2, r.$3, r.$4, tm == null ? null : tm.group(1) != ' ', tm == null ? r.$5 : tm.group(2)!));
      }
      out.add(MdList(items));
      continue;
    }
    final buf = <String>[];
    while (i < L.length && !blank(L[i]) && !(buf.isNotEmpty && startsBlock(L[i]))) {
      buf.add(L[i++]);
    }
    out.add(MdPara(buf));
  }
  return out;
}

// ---------------------------------------------------------------- rendering
typedef ImageBuilder = Widget Function(String src, String alt);

class MdStyle {
  final TextStyle base;
  final Color accent, muted, codeBg, border, mark;
  MdStyle({required this.base, required this.accent, required this.muted, required this.codeBg, required this.border, required this.mark});
  factory MdStyle.of(BuildContext context, double fontSize, {String? font, double height = 1.65}) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final dark = t.brightness == Brightness.dark;
    return MdStyle(
      base: fontStyleOf(font, size: fontSize, height: height, color: cs.onSurface),
      accent: cs.primary,
      muted: cs.onSurface.withValues(alpha: .62),
      codeBg: dark ? const Color(0xFF25262B) : const Color(0xFFF2F1EE),
      border: t.dividerColor,
      mark: const Color(0xFFFFE58A),
    );
  }
}

class MarkdownView extends StatelessWidget {
  final String source;
  final double fontSize;
  final void Function(int line)? onToggleTask;
  final void Function(String tag)? onTag;
  final void Function(String url)? onLink;
  final ImageBuilder? imageBuilder;
  final EdgeInsets padding;
  final ScrollController? controller;
  final bool scroll;
  final String? font;
  final double lineHeight;
  const MarkdownView({super.key, required this.source, this.fontSize = 16, this.font, this.lineHeight = 1.65, this.onToggleTask, this.onTag, this.onLink, this.imageBuilder, this.padding = const EdgeInsets.fromLTRB(26, 18, 26, 200), this.controller, this.scroll = true});

  @override
  Widget build(BuildContext context) {
    final st = MdStyle.of(context, fontSize, font: font, height: lineHeight);
    final blocks = parseMarkdown(source);
    final children = blocks.isEmpty
        ? [Text('Nothing to preview yet.', style: st.base.copyWith(color: st.muted))]
        : blocks.map((b) => _block(context, b, st)).toList();
    final col = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
    if (!scroll) return Padding(padding: padding, child: col);
    return SingleChildScrollView(controller: controller, padding: padding, child: SelectionArea(child: col));
  }

  Widget _block(BuildContext ctx, MdBlock b, MdStyle st) {
    switch (b) {
      case MdHeading(:final level, :final text):
        final sizes = [1.7, 1.35, 1.15, 1.05, 1.0, .95];
        final h = Text.rich(_inline(text, st, st.base.copyWith(fontSize: st.base.fontSize! * sizes[level - 1], fontWeight: FontWeight.w700, height: 1.3)));
        return Padding(
          padding: EdgeInsets.only(top: level <= 2 ? 22 : 16, bottom: 8),
          child: level == 2
              ? Container(padding: const EdgeInsets.only(bottom: 4), decoration: BoxDecoration(border: Border(bottom: BorderSide(color: st.border))), child: h)
              : h,
        );
      case MdPara(:final lines):
        return Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text.rich(_inline(lines.join('\n'), st, st.base)));
      case MdCode(:final lang, :final code):
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Stack(children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(color: st.codeBg, borderRadius: BorderRadius.circular(8)),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Text(code, style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: const ['Menlo', 'Consolas', 'Courier New'], fontSize: st.base.fontSize! * .85, height: 1.5, color: st.base.color)),
              ),
            ),
            Positioned(
              right: 4,
              top: 4,
              child: Row(children: [
                if (lang.isNotEmpty) Text(lang.toUpperCase(), style: TextStyle(fontSize: 10, color: st.muted)),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 15,
                  tooltip: 'Copy',
                  icon: Icon(Icons.copy_rounded, color: st.muted),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)));
                  },
                ),
              ]),
            ),
          ]),
        );
      case MdQuote(:final children):
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.only(left: 14),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: st.accent, width: 3))),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: st.muted),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children.map((c) => _block(ctx, c, MdStyle(base: st.base.copyWith(color: st.muted), accent: st.accent, muted: st.muted, codeBg: st.codeBg, border: st.border, mark: st.mark))).toList()),
          ),
        );
      case MdRule():
        return Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: Divider(height: 1, color: st.border));
      case MdTable(:final head, :final align, :final rows):
        Widget cell(String s, TextAlign a, bool h) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text.rich(_inline(s, st, st.base.copyWith(fontWeight: h ? FontWeight.w700 : null, height: 1.4)), textAlign: a),
            );
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              border: TableBorder.all(color: st.border),
              children: [
                TableRow(decoration: BoxDecoration(color: st.codeBg), children: [for (var k = 0; k < head.length; k++) cell(head[k], align[k], true)]),
                for (final r in rows) TableRow(children: [for (var k = 0; k < head.length; k++) cell(r[k], align[k], false)]),
              ],
            ),
          ),
        );
      case MdList(:final items):
        final counters = <int, int>{};
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items.map((it) {
              counters.removeWhere((d, _) => d > it.depth);
              final n = it.ordered ? (counters[it.depth] = (counters[it.depth] ?? (it.number - 1)) + 1) : 0;
              Widget lead;
              if (it.task != null) {
                lead = SizedBox(
                  width: 28,
                  height: st.base.fontSize! * (st.base.height ?? 1.65),
                  child: Checkbox(
                    value: it.task,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: onToggleTask == null ? null : (_) => onToggleTask!(it.line),
                  ),
                );
              } else {
                lead = SizedBox(
                  width: 24,
                  child: Text(it.ordered ? '$n.' : (it.depth % 2 == 0 ? '•' : '◦'), style: st.base.copyWith(color: st.muted), textAlign: TextAlign.center),
                );
              }
              final ts = it.task == true ? st.base.copyWith(decoration: TextDecoration.lineThrough, color: st.muted) : st.base;
              return Padding(
                padding: EdgeInsets.only(left: 6.0 + it.depth * 22, top: 1, bottom: 1),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [lead, const SizedBox(width: 6), Expanded(child: Text.rich(_inline(it.text, st, ts)))]),
              );
            }).toList(),
          ),
        );
    }
  }

  static final _inlineRe = RegExp(
    r'(`[^`]+`)|(!\[([^\]]*)\]\(([^)\s]+)\))|(\[([^\]]+)\]\(([^)\s]+)\))|(https?://[^\s<)]+)|(\*\*[^*]+\*\*|__[^_]+__)|(~~[^~]+~~)|(==[^=]+==)|((?<![\w*])\*[^*\s][^*]*?\*(?!\*)|(?<!\w)_[^_\s][^_]*?_(?!\w))|((?<=^|\s)#[\p{L}\p{N}_\-/]{1,40})',
    unicode: true,
  );

  InlineSpan _inline(String s, MdStyle st, TextStyle style) {
    final spans = <InlineSpan>[];
    var pos = 0;
    for (final m in _inlineRe.allMatches(s)) {
      if (m.start > pos) spans.add(TextSpan(text: s.substring(pos, m.start)));
      final t = m.group(0)!;
      if (m.group(1) != null) {
        spans.add(TextSpan(text: t.substring(1, t.length - 1), style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: const ['Menlo', 'Consolas'], fontSize: style.fontSize! * .88, backgroundColor: st.codeBg)));
      } else if (m.group(2) != null) {
        final src = m.group(4)!, alt = m.group(3)!;
        spans.add(WidgetSpan(child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: imageBuilder?.call(src, alt) ?? Text('[image: $alt]', style: TextStyle(color: st.muted)))));
      } else if (m.group(5) != null) {
        final url = _safeUrl(m.group(7)!);
        spans.add(TextSpan(
          children: [_inline(m.group(6)!, st, style)],
          style: TextStyle(color: st.accent, decoration: TextDecoration.underline, decorationColor: st.accent),
          recognizer: onLink == null ? null : (TapGestureRecognizer()..onTap = () => onLink!(url)),
        ));
      } else if (m.group(8) != null) {
        spans.add(TextSpan(text: t, style: TextStyle(color: st.accent, decoration: TextDecoration.underline, decorationColor: st.accent), recognizer: onLink == null ? null : (TapGestureRecognizer()..onTap = () => onLink!(t))));
      } else if (m.group(9) != null) {
        spans.add(TextSpan(children: [_inline(t.substring(2, t.length - 2), st, style)], style: const TextStyle(fontWeight: FontWeight.w700)));
      } else if (m.group(10) != null) {
        spans.add(TextSpan(children: [_inline(t.substring(2, t.length - 2), st, style)], style: const TextStyle(decoration: TextDecoration.lineThrough)));
      } else if (m.group(11) != null) {
        spans.add(TextSpan(children: [_inline(t.substring(2, t.length - 2), st, style)], style: TextStyle(backgroundColor: st.mark, color: Colors.black87)));
      } else if (m.group(12) != null) {
        spans.add(TextSpan(children: [_inline(t.substring(1, t.length - 1), st, style)], style: const TextStyle(fontStyle: FontStyle.italic)));
      } else if (m.group(13) != null) {
        final tag = t.substring(1).toLowerCase();
        spans.add(TextSpan(text: t, style: TextStyle(color: st.accent, backgroundColor: st.accent.withValues(alpha: .12)), recognizer: onTag == null ? null : (TapGestureRecognizer()..onTap = () => onTag!(tag))));
      }
      pos = m.end;
    }
    if (pos < s.length) spans.add(TextSpan(text: s.substring(pos)));
    return TextSpan(style: style, children: spans);
  }

  static String _safeUrl(String u) {
    u = u.trim();
    if (RegExp(r'^(https?:|mailto:|att:|data:image/|#|/|\.)', caseSensitive: false).hasMatch(u) || !RegExp(r'^[a-z]+:', caseSensitive: false).hasMatch(u)) return u;
    return '#';
  }
}

/// Toggle "- [ ]" ↔ "- [x]" on a given source line.
String toggleTaskLine(String src, int line) {
  final L = src.split('\n');
  if (line < 0 || line >= L.length) return src;
  L[line] = L[line].replaceFirstMapped(RegExp(r'^(\s*([-*+]|\d+[.)])\s+)\[([ xX])\]'), (m) => '${m.group(1)}${m.group(3) == ' ' ? '[x]' : '[ ]'}');
  return L.join('\n');
}


/// Note text for putting on a canvas page: Markdown marks removed, lists and
/// checkboxes kept as bullets.
String markdownForCanvas(String md) => md
    .replaceAll(RegExp(r'```[\s\S]*?```'), '')
    .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
    .replaceAllMapped(RegExp(r'^(\s*)[-*+]\s+\[[xX]\]\s*', multiLine: true), (m) => '${m[1]}☑ ')
    .replaceAllMapped(RegExp(r'^(\s*)[-*+]\s+\[ \]\s*', multiLine: true), (m) => '${m[1]}☐ ')
    .replaceAllMapped(RegExp(r'^(\s*)[-*+]\s+', multiLine: true), (m) => '${m[1]}• ')
    .replaceAll(RegExp(r'^>\s?', multiLine: true), '')
    .replaceAll(RegExp(r'\*\*|__|~~|==|`'), '')
    .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'^\|?\s*:?-{2,}.*$', multiLine: true), '')
    .replaceAll(RegExp(r'^\s*-{3,}\s*$', multiLine: true), '')
    .replaceAll('|', '  ')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();
