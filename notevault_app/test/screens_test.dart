// Renders real screenshots (with real fonts) into build/screens/ for visual review.
// Run: flutter test test/screens_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notevault/main.dart';
import 'package:notevault/models.dart';
import 'package:notevault/state.dart';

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

void main() {
  setUpAll(() async {
    final m = '${Platform.environment['HOME']}/development/flutter/bin/cache/artifacts/material_fonts';
    await _font('Roboto', ['$m/Roboto-Regular.ttf', '$m/Roboto-Medium.ttf', '$m/Roboto-Bold.ttf', '$m/Roboto-Italic.ttf']);
    await _font('MaterialIcons', ['$m/MaterialIcons-Regular.otf']);
    await _font('Caveat', ['assets/fonts/Caveat.ttf']);
    await _font('MyHandwritingScript', ['assets/fonts/MyHandwritingScript-Regular.ttf']);
    await _font('NotoColorEmoji', ['/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf']);
    await _font('monospace', ['/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf']);
  });

  Future<AppState> boot(WidgetTester t, Size size, {bool dark = false}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final st = AppState(MemStore());
    await st.init();
    if (dark) st.settings.theme = 'dark';
    await t.pumpWidget(NoteVaultApp(state: st));
    await t.pump(const Duration(milliseconds: 500));
    return st;
  }

  testWidgets('desktop light: welcome note', (t) async {
    await boot(t, const Size(1440, 900));
    await shot(t, 'desktop_light');
  });

  testWidgets('desktop dark: split view', (t) async {
    final st = await boot(t, const Size(1440, 900), dark: true);
    st.notifyListeners();
    await t.pump();
    await shot(t, 'desktop_dark_split');
  });

  testWidgets('handwriting exercise', (t) async {
    final st = await boot(t, const Size(1280, 800));
    await st.openExercise();
    await t.pump(const Duration(milliseconds: 500));
    await shot(t, 'exercise');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('canvas with handwriting', (t) async {
    final st = await boot(t, const Size(1440, 900));
    await t.tap(find.byTooltip('New handwriting canvas').first);
    await t.pump(const Duration(milliseconds: 300));
    // print-style drawn letters, to show the joined (cursive) flow
    List<double> pts(List<List<double>> xy) => [for (final p in xy) ...[p[0], p[1], .5]];
    st.hw.profile.glyphs.addAll({
      'n': [GlyphVariant([pts([[32, 46], [32, 70]]), pts([[32, 56], [38, 47], [46, 45], [53, 50], [54, 70]])])],
      'm': [GlyphVariant([pts([[28, 46], [28, 70]]), pts([[28, 55], [34, 46], [41, 47], [43, 70]]), pts([[43, 55], [49, 46], [56, 47], [58, 70]])])],
      'u': [GlyphVariant([pts([[32, 46], [32, 64], [37, 70], [45, 69], [52, 62]]), pts([[53, 46], [53, 70]])])],
      'i': [GlyphVariant([pts([[42, 46], [42, 70]]), pts([[42, 34], [42.5, 34.5]])])],
      'e': [GlyphVariant([pts([[32, 58], [52, 57], [50, 49], [42, 45], [34, 49], [31, 58], [35, 67], [44, 70], [53, 66]])])],
      'o': [GlyphVariant([pts([[44, 45], [34, 49], [31, 58], [35, 67], [44, 70], [52, 66], [55, 57], [51, 48], [44, 45], [56, 45]])])],
      'l': [GlyphVariant([pts([[40, 20], [40, 64], [44, 70], [50, 70]])])],
      'a': [GlyphVariant([pts([[52, 49], [45, 45], [36, 48], [32, 58], [35, 67], [43, 70], [52, 63]]), pts([[53, 46], [53, 66], [57, 70]])])],
    });
    st.hw.bump();
    await t.tap(find.byTooltip('AI Handwriting panel'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Type or paste text… it will be written onto the page in your handwriting.'), 'Shopping list\nmilk, eggs, bread and fresh basil for the pasta tonight.\nmoon lane, a lemon, nine men.');
    await t.tap(find.text('Add to Canvas'));
    await t.pump(const Duration(milliseconds: 500));
    expect(st.current!.pages!.first.blocks, isNotEmpty);
    await shot(t, 'canvas');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('canvas in the handwriting font', (t) async {
    final st = await boot(t, const Size(1440, 900));
    await t.tap(find.byTooltip('New handwriting canvas').first);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byTooltip('AI Handwriting panel'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Type or paste text… it will be written onto the page in your handwriting.'),
        'Dear Sara,\nThank you so much for the lovely birthday present! I have been reading the book every night.\nSee you soon, café at 9:30 \u2014 it\u2019s on me.');
    await t.tap(find.text('Add to Canvas'));
    await t.pump(const Duration(milliseconds: 500));
    expect(st.current!.pages!.first.blocks, isNotEmpty);
    await shot(t, 'canvas_font');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('phone list and editor', (t) async {
    await boot(t, const Size(390, 844));
    await shot(t, 'phone_list');
    await t.tap(find.text('Welcome to NoteVault 👋'));
    await t.pump(const Duration(milliseconds: 600));
    await shot(t, 'phone_editor');
  });
}
