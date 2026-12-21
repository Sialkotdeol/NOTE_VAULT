import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notevault/handwriting.dart';
import 'package:notevault/markdown.dart';
import 'package:notevault/models.dart';
import 'package:notevault/services.dart';
import 'package:notevault/state.dart';
import 'package:notevault/storage/store_io.dart';

Future<AppState> freshState() async {
  IoStore.overrideRoot = await Directory.systemTemp.createTemp('nv_test');
  final st = AppState(IoStore());
  await st.init();
  return st;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('markdown', () {
    test('parses blocks, tasks with source lines, tables, code', () {
      const src = '# T\n- [ ] a\n- [x] b\n  - [ ] nested\n\n| a | b |\n| --- | :-: |\n| 1 | 2 |\n\n```js\nx<1\n```\n> q\n\n1. one\n2. two\n\n---\ntext';
      final b = parseMarkdown(src);
      expect(b.whereType<MdHeading>().single.level, 1);
      final lists = b.whereType<MdList>().toList();
      final tasks = lists.first.items;
      expect(tasks.map((i) => i.task), [false, true, false]);
      expect(tasks.map((i) => i.line), [1, 2, 3]);
      expect(tasks[2].depth, 1);
      final t = b.whereType<MdTable>().single;
      expect(t.head, ['a', 'b']);
      expect(t.align[1], TextAlign.center);
      expect(b.whereType<MdCode>().single.code, 'x<1');
      expect(b.whereType<MdQuote>(), hasLength(1));
      expect(lists[1].items.every((i) => i.ordered), true);
      expect(b.whereType<MdRule>(), hasLength(1));
    });
    test('toggles a checkbox line', () {
      expect(toggleTaskLine('- [ ] one\n- [x] two', 0), '- [x] one\n- [x] two');
      expect(toggleTaskLine('- [ ] one\n- [x] two', 1), '- [ ] one\n- [ ] two');
      expect(toggleTaskLine('  1. [ ] n', 0), '  1. [x] n');
    });
  });

  group('prompt → note (offline)', () {
    test('picks archetype and adds requested sections', () {
      final g = generateOfflineNote('build log for my homelab server with errors, fixes and timings');
      expect(g.title, 'Build Log — Homelab');
      expect(g.content, contains('## Timeline'));
      expect(g.content, contains('## Timings'));
      expect(g.tags, ['buildlog']);
    });
    test('sections clause does not hijack the archetype', () {
      final g = generateOfflineNote('a note about my cat with vet visits, food and weight');
      expect(g.title, 'Note — Cat');
      expect(g.content, contains('## Vet Visits'));
      expect(g.content, contains('## Weight'));
    });
    test('study / poetry / todo', () {
      expect(generateOfflineNote('study notes on organic chemistry chapter 4').title, startsWith('Study Notes'));
      expect(generateOfflineNote('rough poetry ideas about the ocean at night').title, 'Rough Draft — Ocean At Night');
      expect(generateOfflineNote('grocery list').content, contains('- [ ]'));
    });
    test('tidyOffline', () => expect(tidyOffline('hello  world .i am here'), 'Hello world. I am here'));
  });

  group('crypto', () {
    test('round trip and wrong password', () async {
      final env = jsonDecode(await Vault.encrypt('secret data', 'pw123456'));
      expect(env['format'], 'nvault');
      expect(await Vault.decrypt(env, 'pw123456'), 'secret data');
      await expectLater(Vault.decrypt(env, 'nope'), throwsException);
    });
    test('decrypts a backup made outside this app (web-version format)', () async {
      final env = jsonDecode(File('test/fixtures/web_backup.nvault').readAsStringSync());
      final plain = await Vault.decrypt(env, 'correct horse');
      expect(jsonDecode(plain)['notes'], hasLength(2));
    });
    test('sha256', () async => expect(await sha256Hex('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'));
  });

  group('handwriting engine', () {
    test('PRNG matches the web version (mulberry32)', () {
      // First outputs of mulberry32(1) in JavaScript.
      final r = Mulberry(1);
      expect(r.next(), closeTo(0.6270739405881613, 1e-12));
      expect(r.next(), closeTo(0.002735721180215478, 1e-12));
    });
    test('wraps text, is deterministic, and uses drawn glyphs', () {
      final hw = HwEngine(HwProfile());
      final b = HwBlock(id: 'x', text: 'Hello world this is a long line of text that should wrap around\nnew para', x: 0, y: 0, size: 20, w: 400, lh: 50, seed: 5);
      final l1 = hw.layout(b);
      expect(l1.lines.length, greaterThanOrEqualTo(3));
      expect(l1.lines.last, 'new para');
      hw.bump();
      final l2 = hw.layout(b);
      expect(l2.items.first.x, l1.items.first.x);
      hw.profile.glyphs['a'] = [GlyphVariant([[30, 50, .5, 40, 45, .5, 50, 60, .5, 45, 70, .5]])];
      hw.bump();
      final l3 = hw.layout(HwBlock(id: 'y', text: 'aaa b', x: 0, y: 0, size: 20, w: 400, lh: 50, seed: 5));
      expect(l3.items.whereType<GlyphItem>(), hasLength(3));
      expect(l3.items.whereType<FontItem>(), hasLength(1));
    });

    test('joined (cursive) writing links drawn letters inside words only', () {
      final hw = HwEngine(HwProfile());
      expect(hw.profile.traits.joined, isFalse); // off unless asked for
      hw.profile.traits.joined = true;
      // a print "o" started at its top: no valid entry or exit, never joined
      hw.profile.glyphs['o'] = [GlyphVariant([[44, 45, .5, 34, 49, .5, 31, 58, .5, 35, 67, .5, 44, 70, .5, 52, 66, .5, 55, 57, .5, 51, 48, .5, 44, 45, .5]])];
      expect(hw.profile.glyphs['o']!.first.joinPoints, (null, null));
      // an "n"-like hump: enters bottom-left, exits bottom-right; an i-dot is ignored
      hw.profile.glyphs['n'] = [GlyphVariant([[30, 70, .5, 30, 46, .5, 50, 44, .5, 60, 70, .5]])];
      hw.profile.glyphs['i'] = [GlyphVariant([[40, 46, .5, 42, 70, .5], [41, 32, .5, 41.5, 32.5, .5]])];
      final (entry, exit) = hw.profile.glyphs['i']!.first.joinPoints;
      expect(entry![1], greaterThan(40)); // not the dot
      expect(exit![1], greaterThan(40));
      final b = HwBlock(id: 'j', text: 'nin noon', x: 0, y: 0, size: 20, w: 600, lh: 50, seed: 3);
      final joins = hw.layout(b).items.whereType<GlyphItem>().map((g) => g.join).toList();
      expect(joins, [false, true, true, false, false, false, false]);
      hw.profile.traits.joined = false;
      hw.bump();
      final l = hw.layout(b);
      expect(l.items.whereType<GlyphItem>().any((g) => g.join), isFalse);
      // connector curve runs from exit to entry
      final c = joinCurve([0, 10, .5], [12, 2, .5], 20);
      expect([c[0], c[1]], [0, 10]);
      expect([c[c.length - 3], c[c.length - 2]], [12, 2]);
    });
    test('stroke hit testing & translate', () {
      final s = Stroke(t: 'pen', c: '#000000', w: 3, p: [10, 10, .5, 100, 100, .5, 200, 50, .5]);
      expect(s.hit(55, 55, 5), true);
      expect(s.hit(150, 150, 5), false);
      s.translate(10, 0);
      expect(s.box[0], closeTo(17, .01));
    });
    test('renders a page to PNG', () async {
      final pg = CanvasPage(bg: 'ruled', strokes: [Stroke(t: 'pen', c: '#000000', w: 3, p: [10, 10, .5, 100, 100, .5])], blocks: [HwBlock(id: 'b', text: 'hi', x: 100, y: 200, size: 18, w: 600, lh: 48, seed: 1)]);
      final png = await pageToPng(pg, HwEngine(HwProfile()), .25);
      expect(png.sublist(1, 4), utf8.encode('PNG'));
    });
  });

  group('state & storage', () {
    test('welcome note, create, persist, reload', () async {
      final st = await freshState();
      expect(st.notes.values.single.welcome, true);
      final n = await st.createNote(title: 'Hello', content: '- [ ] x #todo');
      n.content += '\nmore';
      st.touch(n);
      await st.flush();
      final again = AppState(IoStore());
      await again.init();
      expect(again.notes[n.id]!.content, endsWith('more'));
      expect(again.notes[n.id]!.allTags, contains('todo'));
    });
    test('imports a web-version backup (merge) incl. canvas, folders, profile and images', () async {
      final st = await freshState();
      final d = await AppState.parseBackup(File('test/fixtures/web_backup.nvault').readAsStringSync(), (_) async => 'correct horse');
      await st.applyData(d!, 'merge');
      expect(st.notes['webnote1']!.folderId, 'f1');
      expect(st.folders.single.name, 'Web folder');
      final cv = st.notes['webcanvas1']!;
      expect(cv.pages!.single.bg, 'graph');
      expect(cv.pages!.single.blocks.single.text, 'hello');
      expect(st.hw.profile.glyphs['a'], isNotNull);
      expect((await st.attachment('img1'))!.length, greaterThan(10));
      expect(st.notes.length, 3); // + welcome
    });
    test('export → overwrite import round trip; tombstones delete on merge', () async {
      final st = await freshState();
      final a = await st.createNote(title: 'A');
      final exported = await st.exportData();
      await st.deleteForever(a);
      final st2 = await freshState();
      await st2.applyData(jsonDecode(jsonEncode(exported)), 'overwrite');
      expect(st2.notes.containsKey(a.id), true);
      await st2.applyData(await st.exportData(), 'merge');
      expect(st2.notes.containsKey(a.id), false, reason: 'tombstone from the other device removes it');
    });
    test('photo analysis on synthetic handwriting', () async {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawRect(const Rect.fromLTWH(0, 0, 800, 300), Paint()..color = Colors.white);
      // two "lines" of slanted ink strokes
      final p = Paint()
        ..color = const Color(0xFF112244)
        ..strokeWidth = 4;
      for (final y in [80.0, 200.0]) {
        for (var x = 20.0; x < 760; x += 14) {
          if ((x ~/ 14) % 7 == 0) continue; // word gaps
          c.drawLine(Offset(x, y), Offset(x + 8, y - 30), p);
        }
      }
      final img = await rec.endRecording().toImage(800, 300);
      final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final r = await analyseHandwritingPhoto(png);
      expect(r.lines, 2);
      expect(r.slant, greaterThan(5)); // strokes lean right
    });
  });
}
