import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notevault/main.dart';
import 'package:notevault/models.dart';
import 'package:notevault/state.dart';
import 'package:notevault/storage/store.dart';

/// In-memory store: widget tests run on a fake clock where real disk IO never completes.
class MemStore implements Store {
  final notes = <String, Map<String, dynamic>>{};
  final meta = <String, dynamic>{};
  final files = <String, (FileMeta, Uint8List)>{};
  @override
  String get location => 'memory';
  @override
  Future<void> init() async {}
  @override
  Future<List<Map<String, dynamic>>> loadNotes() async => notes.values.toList();
  @override
  Future<void> saveNote(Map<String, dynamic> json) async => notes[json['id']] = json;
  @override
  Future<void> deleteNote(String id) async => notes.remove(id);
  @override
  Future<void> clearNotes() async => notes.clear();
  @override
  Future<dynamic> getMeta(String key) async => meta[key];
  @override
  Future<void> putMeta(String key, Object? value) async => meta[key] = value;
  @override
  Future<List<FileMeta>> listFiles() async => files.values.map((e) => e.$1).toList();
  @override
  Future<Uint8List?> getFile(String id) async => files[id]?.$2;
  @override
  Future<void> putFile(FileMeta m, Uint8List b) async => files[m.id] = (m, b);
  @override
  Future<void> clearFiles() async => files.clear();
  @override
  Future<void> wipe() async {
    notes.clear();
    meta.clear();
    files.clear();
  }
}

Future<AppState> boot(WidgetTester t, {Size size = const Size(1440, 900)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final st = AppState(MemStore());
  await st.init();
  await t.pumpWidget(NoteVaultApp(state: st));
  await t.pumpAndSettle();
  return st;
}

void main() {
  testWidgets('desktop: 3 panes, create note, type, tick checkbox, persist', (t) async {
    final st = await boot(t);
    expect(find.text('All notes'), findsWidgets);
    expect(find.text('Welcome to NoteVault 👋'), findsWidgets);
    await t.tap(find.widgetWithText(FilledButton, 'Note'));
    await t.pumpAndSettle();
    final n = st.current!;
    expect(n.content, isEmpty);
    // type into the markdown editor (the multiline field)
    final editor = find.byWidgetPredicate((w) => w is TextField && w.maxLines == null);
    await t.enterText(editor, '# Groceries\n- [ ] milk');
    await t.pump(const Duration(milliseconds: 200));
    expect(n.content, '# Groceries\n- [ ] milk');
    // split view shows a checkbox; tick it
    await t.tap(find.byType(Checkbox).first);
    await t.pump(const Duration(milliseconds: 200));
    expect(n.content, '# Groceries\n- [x] milk');
    await st.flush();
    expect(st.saveState, 'Saved');
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('list continuation on Enter', (t) async {
    final st = await boot(t);
    await st.createNote();
    await t.pumpAndSettle();
    final editor = find.byWidgetPredicate((w) => w is TextField && w.maxLines == null);
    await t.enterText(editor, '- [ ] one');
    await t.pump();
    // simulate typing a newline at the end
    await t.enterText(editor, '- [ ] one\n');
    await t.pump(const Duration(milliseconds: 200));
    expect(st.current!.content, '- [ ] one\n- [ ] ');
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('canvas: stylus draws, finger then scrolls, add handwritten text', (t) async {
    final st = await boot(t);
    await t.tap(find.byTooltip('New handwriting canvas').first);
    await t.pumpAndSettle();
    final n = st.current!;
    expect(n.isCanvas, true);
    final page = find.byWidgetPredicate((w) => w is Listener && w.onPointerDown != null && w.onPointerSignal != null && w.onPointerCancel != null);
    expect(page, findsOneWidget);
    final r = t.getRect(page);
    final g = await t.startGesture(r.topLeft + const Offset(100, 120), kind: PointerDeviceKind.stylus);
    for (var i = 1; i <= 10; i++) {
      await g.moveBy(const Offset(12, 4));
    }
    await g.up();
    await t.pump();
    expect(n.pages!.first.strokes, hasLength(1));
    expect(n.pages!.first.strokes.first.p.length, greaterThan(15));
    // after a stylus was seen, a finger drag must not draw
    await t.dragFrom(r.topLeft + const Offset(300, 300), const Offset(0, -80), kind: PointerDeviceKind.touch);
    await t.pump();
    expect(n.pages!.first.strokes, hasLength(1));
    // stylus side button held → erases instead of drawing
    final r2 = t.getRect(page); // the finger drag scrolled the page
    final e = await t.startGesture(r2.topLeft + const Offset(100, 120), kind: PointerDeviceKind.stylus, buttons: kPrimaryButton | kPrimaryStylusButton);
    for (var i = 1; i <= 10; i++) {
      await e.moveBy(const Offset(12, 4));
    }
    await e.up();
    await t.pump();
    expect(n.pages!.first.strokes, isEmpty);
    // the open canvas fills the screen: no sidebar / note list
    expect(find.text('All notes'), findsNothing);
    // AI Handwriting panel (closed by default) → Add to Canvas
    await t.tap(find.byTooltip('AI Handwriting panel'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Type or paste text… it will be written onto the page in your handwriting.'), 'Hello from my hand');
    await t.tap(find.text('Add to Canvas'));
    await t.pump(const Duration(milliseconds: 300));
    expect(n.pages!.first.blocks.single.text, 'Hello from my hand');
    // back arrow returns to the home screen with its panels
    await t.tap(find.byTooltip('Back'));
    await t.pumpAndSettle();
    expect(st.currentId, isNull);
    expect(find.text('All notes'), findsWidgets);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('handwriting exercise: printed prompts, created once, prompts not selectable', (t) async {
    final st = await boot(t, size: const Size(1280, 800));
    final n = await st.openExercise();
    await t.pumpAndSettle();
    expect(n.pages, hasLength(3));
    final prompts = n.pages!.expand((p) => p.blocks).where((b) => b.typed && b.id.startsWith('ex-') && !b.id.startsWith('ex-h')).toList();
    expect(prompts, hasLength(38));
    expect(prompts.first.text, startsWith('The quick brown fox'));
    // survives a save/load round trip as printed text
    expect(HwBlock.fromJson(prompts.first.toJson()).typed, isTrue);
    await st.open(null);
    await t.pumpAndSettle();
    final again = await st.openExercise();
    expect(again.id, n.id);
    expect(st.notes.values.where((x) => x.title == 'Handwriting exercise'), hasLength(1));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('phone layout: list first, editor on open, back returns', (t) async {
    final st = await boot(t, size: const Size(390, 844));
    expect(find.byType(FloatingActionButton), findsOneWidget);
    await t.tap(find.text('Welcome to NoteVault 👋'));
    await t.pumpAndSettle();
    expect(st.currentId, isNotNull);
    expect(find.byTooltip('Back'), findsOneWidget);
    await t.tap(find.byTooltip('Back'));
    await t.pumpAndSettle();
    expect(st.currentId, isNull);
  });

  testWidgets('prompt → note creates a structured note offline', (t) async {
    final st = await boot(t);
    await t.tap(find.byTooltip('Prompt → Custom Note'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Describe the note you need'), 'meeting notes for the design review');
    await t.tap(find.text('Generate'));
    await t.pumpAndSettle();
    await t.tap(find.text('Create note'));
    await t.pumpAndSettle();
    expect(st.current!.title, startsWith('Meeting Notes'));
    expect(st.current!.content, contains('## Action items'));
    await t.pump(const Duration(seconds: 1));
  });
}
