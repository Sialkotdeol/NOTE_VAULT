// Typed text on canvas pages, switching note types, fonts and the editor
// tools. Also writes screenshots to build/screens/ for a visual check.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notevault/main.dart';
import 'package:notevault/models.dart';
import 'package:notevault/state.dart';
import 'package:notevault/ui/canvas_editor.dart';

import 'widget_test.dart' show MemStore;

Future<void> _font(String family, List<String> paths) async {
  final l = FontLoader(family);
  for (final p in paths) {
    final f = File(p);
    if (f.existsSync()) l.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
  }
  await l.load();
}

Future<void> shot(WidgetTester t, String name) async {
  await t.pump(const Duration(milliseconds: 300));
  final rv = t.binding.renderViews.first;
  final layer = rv.debugLayer! as OffsetLayer;
  await t.runAsync(() async {
    final img = await layer.toImage(Offset.zero & rv.size);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/screens')..createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Finder tip(String startsWith) => find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith(startsWith));
final pageFinder = find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString() == '_PagePainter');

void main() {
  setUpAll(() async {
    final m = '${Platform.environment['HOME']}/development/flutter/bin/cache/artifacts/material_fonts';
    await _font('Roboto', ['$m/Roboto-Regular.ttf', '$m/Roboto-Medium.ttf', '$m/Roboto-Bold.ttf', '$m/Roboto-Italic.ttf']);
    await _font('MaterialIcons', ['$m/MaterialIcons-Regular.otf']);
    await _font('Caveat', ['assets/fonts/Caveat.ttf']);
    await _font('MyHandwritingScript', ['assets/fonts/MyHandwritingScript-Regular.ttf', 'assets/fonts/MyHandwritingScript-Bold.ttf']);
    const dv = '/usr/share/fonts/truetype/dejavu';
    await _font('serif', ['$dv/DejaVuSerif.ttf', '$dv/DejaVuSerif-Bold.ttf', '$dv/DejaVuSerif-Italic.ttf']);
    await _font('monospace', ['$dv/DejaVuSansMono.ttf']);
  });

  Future<AppState> boot(WidgetTester t, {Size size = const Size(1440, 900)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final st = AppState(MemStore());
    await st.init();
    await t.pumpWidget(NoteVaultApp(state: st));
    await t.pump(const Duration(milliseconds: 500));
    return st;
  }

  testWidgets('canvas: Text tool types on the page with fonts and styles', (t) async {
    final st = await boot(t);
    await st.createNote(type: 'canvas', title: 'Lecture notes');
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(tip('Type text'));
    await t.pump();

    // Tap the page: a text box opens for typing.
    await t.tapAt(t.getTopLeft(pageFinder) + const Offset(160, 120));
    await t.pump(const Duration(milliseconds: 100));
    final box = find.widgetWithText(TextField, 'Type here…');
    expect(box, findsOneWidget);
    await t.enterText(box, 'Photosynthesis');
    // Font: Serif, size 32, bold
    await t.tap(find.byWidgetPredicate((w) => w is DropdownButton<String> && w.value == 'sans'));
    await t.pumpAndSettle();
    await t.tap(find.text('Serif').last);
    await t.pumpAndSettle();
    await t.tap(find.byWidgetPredicate((w) => w is DropdownButton<double>));
    await t.pumpAndSettle();
    await t.tap(find.text('32').last);
    await t.pumpAndSettle();
    await t.tap(tip('Bold'));
    await t.pump();
    await t.tap(find.text('Done'));
    await t.pump();

    final pg = st.current!.pages!.first;
    final b = pg.blocks.single;
    expect(b.text, 'Photosynthesis');
    expect((b.font, b.size, b.bold), ('serif', 32.0, true));
    expect(b.isTextBox, isTrue);

    // A second box in my handwriting font, typed with new defaults.
    await t.tapAt(t.getTopLeft(pageFinder) + const Offset(160, 220));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byWidgetPredicate((w) => w is DropdownButton<String> && w.value == 'serif'));
    await t.pumpAndSettle();
    await t.tap(find.text('My handwriting').last);
    await t.pumpAndSettle();
    await t.tap(find.byWidgetPredicate((w) => w is DropdownButton<double>));
    await t.pumpAndSettle();
    await t.tap(find.text('20').last);
    await t.pumpAndSettle();
    await t.tap(tip('Bold'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'Type here…'), 'Plants turn light, water and CO₂ into sugar and oxygen.\nIt happens in the chloroplasts.');
    await t.tap(find.text('Done'));
    await t.pump();
    expect(pg.blocks, hasLength(2));
    expect(pg.blocks.last.font, 'hand');
    expect(pg.blocks.last.bold, isFalse);

    // Tapping an existing box with the Text tool edits it again.
    final r = pg.blocks.first;
    final scale = t.getSize(pageFinder).width / 1240;
    await t.tapAt(t.getTopLeft(pageFinder) + Offset((r.x + 30) * scale, (r.y + 10) * scale));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byWidgetPredicate((w) => w is TextField && w.controller?.text == 'Photosynthesis'), findsOneWidget);
    await t.tap(find.text('Done'));
    await t.pump();
    // An empty box is dropped.
    await t.tapAt(t.getTopLeft(pageFinder) + const Offset(160, 600));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Done'));
    await t.pump();
    expect(pg.blocks, hasLength(2));

    // Saved with the note.
    final again = Note.fromJson(st.current!.toJson());
    expect(again.pages!.first.blocks.first.font, 'serif');
    await shot(t, 'canvas_text_tool');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('switch a typed note to a canvas of text boxes and back', (t) async {
    final st = await boot(t);
    final n = await st.createNote(title: 'Groceries', content: '# Shop\n- [ ] milk\n- [x] eggs\n**fresh** bread\n${List.generate(90, (i) => 'line $i of a long list').join('\n')}');
    await t.pump(const Duration(milliseconds: 300));
    CanvasEditor.pendingTyped[n.id] = ('Groceries\n\nShop\n☐ milk\n☑ eggs\nfresh bread\n${List.generate(90, (i) => 'line $i of a long list').join('\n')}', 'serif');
    await st.typedToCanvas(n);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(n.isCanvas, isTrue);
    expect(n.pages!.length, greaterThan(1), reason: 'long text continues on new pages');
    final all = [for (final p in n.pages!) ...p.blocks];
    expect(all.every((b) => b.isTextBox && b.font == 'serif'), isTrue);
    final joined = all.map((b) => b.text).join('\n');
    expect(joined, contains('☐ milk'));
    expect(joined, contains('line 89 of a long list'));
    expect(joined.split('\n').where((l) => l.startsWith('line ')).length, 90, reason: 'no line lost or repeated across pages');
    await shot(t, 'typed_to_canvas');

    await t.runAsync(() => st.canvasToTyped(n));
    await t.pump(const Duration(milliseconds: 300));
    expect(n.isCanvas, isFalse);
    expect(n.content, contains('☐ milk'));
    expect(n.content, contains('line 89 of a long list'));
    await t.pump(const Duration(seconds: 3));
  });

  test('canvas → typed keeps drawings as pictures', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final st = AppState(MemStore());
    await st.init();
    final n = await st.createNote(type: 'canvas', title: 'Sketch');
    n.pages!.first
      ..strokes.add(Stroke(t: 'pen', c: '#1d1d1f', w: 3, p: [100, 400, .5, 300, 420, .5, 500, 380, .5]))
      ..blocks.add(HwBlock(id: 'a', text: 'Above the drawing', x: 100, y: 200, size: 20, w: 500, lh: 30, seed: 1, font: 'sans'))
      ..blocks.add(HwBlock(id: 'b', text: 'Below it', x: 100, y: 600, size: 20, w: 500, lh: 30, seed: 1));
    await st.canvasToTyped(n);
    expect(n.isCanvas, isFalse);
    final c = n.content;
    expect(c.indexOf('Above the drawing'), lessThan(c.indexOf('![Drawing](att:')));
    expect(c.indexOf('![Drawing](att:'), lessThan(c.indexOf('Below it')));
    final id = RegExp(r'att:([^)]+)').firstMatch(c)!.group(1)!;
    expect((await st.attachment(id))!.length, greaterThan(100));
  });

  testWidgets('typed note: find & replace, headings, fonts', (t) async {
    final st = await boot(t);
    st.settings.editorMode = 'split';
    await st.createNote(title: 'Biology', content: 'Cells\nThe cell is the unit of life. Every cell has a membrane.\n- cells divide\n- cells grow\n\n==Key idea==: ~~old~~ new');
    await t.pump(const Duration(milliseconds: 300));
    final n = st.current!;

    await t.tap(tip('Find & replace'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'Find'), 'cell');
    await t.pump();
    expect(find.textContaining('5 found'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Replace with'), 'cell');
    await t.tap(tip('Match case'));
    await t.pump();
    expect(find.textContaining('4 found'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Find'), 'Cells');
    await t.enterText(find.widgetWithText(TextField, 'Replace with'), 'Cell biology');
    await t.tap(find.text('All'));
    await t.pump();
    expect(n.content, startsWith('Cell biology\n'));

    // Heading 1 on the first line.
    final ed = find.byWidgetPredicate((w) => w is TextField && w.undoController != null);
    final ctl = t.widget<TextField>(ed).controller!;
    ctl.selection = const TextSelection.collapsed(offset: 2);
    await t.tap(tip('Heading'));
    await t.pumpAndSettle();
    await t.tap(find.text('Heading 1'));
    await t.pumpAndSettle();
    expect(n.content, startsWith('# Cell biology\n'));

    // Numbered list from the bullets.
    final at = n.content.indexOf('- cells divide');
    ctl.selection = TextSelection(baseOffset: at, extentOffset: n.content.indexOf('- cells grow') + 3);
    await t.tap(tip('Numbered list'));
    await t.pump();
    expect(n.content, contains('1. cells divide\n2. cells grow'));

    // Undo brings the bullets back.
    await t.tap(tip('Undo'));
    await t.pump();
    expect(n.content, contains('- cells divide\n- cells grow'));

    // Font for this note.
    await t.tap(tip('Text & font'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ChoiceChip, 'Serif').first);
    await t.pumpAndSettle();
    expect(n.font, 'serif');
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    // The find bar is still open: search again to show the highlights.
    await t.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Find'), 'cell');
    await t.pump();
    await shot(t, 'typed_editor_tools');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('switch menu items are offered for both note types', (t) async {
    final st = await boot(t);
    await st.createNote(title: 'Typed');
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(tip('More'));
    await t.pumpAndSettle();
    expect(find.text('Switch to canvas (pen) note'), findsOneWidget);
    await t.tap(find.text('Switch to canvas (pen) note'));
    await t.pumpAndSettle();
    expect(find.text('As typed text'), findsOneWidget);
    await t.tap(find.text('Switch'));
    await t.pumpAndSettle();
    expect(st.current!.isCanvas, isTrue);
    expect(st.notes.values.where((x) => x.title.contains('(typed version)')), hasLength(1));
    await t.tap(tip('More'));
    await t.pumpAndSettle();
    expect(find.text('Switch to typed note'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
  });
}
