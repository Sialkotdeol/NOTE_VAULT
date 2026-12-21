import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notevault/gdrive.dart';
import 'package:notevault/state.dart';

import 'widget_test.dart' show MemStore;

/// One shared "Drive appDataFolder" for several simulated devices.
class Cloud {
  String? text;
  int version = 0;
  int uploads = 0;
}

class FakeDrive extends GDrive {
  final Cloud cloud;
  FakeDrive(this.cloud, AppState st) : super(() => st.settings.sync, st.saveSettings);
  String get _md5 => 'v${cloud.version}';
  @override
  Future<DriveFile?> find(String name) async => cloud.text == null ? null : DriveFile('file1', _md5);
  @override
  Future<String> download(String id) async => cloud.text!;
  @override
  Future<DriveFile> upload(String name, String? id, String text) async {
    cloud.text = text;
    cloud.version++;
    cloud.uploads++;
    return DriveFile('file1', _md5);
  }
}

Future<AppState> device(Cloud cloud, {String pass = 'correct horse'}) async {
  final st = AppState(MemStore());
  await st.init();
  st.drive = FakeDrive(cloud, st);
  st.sc
    ..provider = 'gdrive'
    ..gdriveConnected = true
    ..encrypt = true
    ..passphrase = pass;
  return st;
}

Future<void> tick() => Future.delayed(const Duration(milliseconds: 5));

void main() {
  test('Drive auto-sync: notes, edits and deletions reach every device', () async {
    final cloud = Cloud();
    final phone = await device(cloud), laptop = await device(cloud);

    final a = await phone.createNote(title: 'Groceries', content: 'milk');
    await phone.flush();
    expect(await phone.autoSync(), contains('Synced'));
    expect(jsonDecode(cloud.text!)['format'], 'nvault', reason: 'the Drive copy is encrypted');
    expect(cloud.text!.contains('Groceries'), isFalse);

    await laptop.autoSync();
    expect(laptop.notes.values.where((n) => !n.welcome).map((n) => n.title), ['Groceries']);
    expect(laptop.notes.values.where((n) => n.welcome).length, 1, reason: 'a second device adds no second welcome note');

    // edit on the laptop, see it on the phone
    await tick();
    final la = laptop.notes[a.id]!..content = 'milk, eggs';
    laptop.touch(la);
    await laptop.autoSync();
    await phone.autoSync();
    expect(phone.notes[a.id]!.content, 'milk, eggs');

    // both devices change different notes before syncing: nothing is lost
    await tick();
    await phone.createNote(title: 'From phone');
    await laptop.createNote(title: 'From laptop');
    await phone.flush();
    await laptop.flush();
    await phone.autoSync();
    await laptop.autoSync();
    await phone.autoSync();
    Set<String> titles(AppState s) => s.notes.values.where((n) => !n.welcome).map((n) => n.title).toSet();
    expect(titles(phone), {'Groceries', 'From phone', 'From laptop'});
    expect(titles(laptop), titles(phone));

    // nothing changed: no new upload
    final before = cloud.uploads;
    expect(await laptop.autoSync(), contains('Up to date'));
    expect(cloud.uploads, before);

    // deleting forever on one device removes it on the other
    await tick();
    await phone.deleteForever(phone.notes[a.id]!);
    await phone.autoSync();
    await laptop.autoSync();
    expect(laptop.notes.containsKey(a.id), isFalse);

    await phone.wipe();
    await laptop.wipe();
  });

  test('Drive auto-sync: a wrong passphrase never overwrites the cloud', () async {
    final cloud = Cloud();
    final phone = await device(cloud);
    await phone.createNote(title: 'Secret plan');
    await phone.flush();
    await phone.autoSync();
    final saved = cloud.text;

    final tablet = await device(cloud, pass: 'oops');
    final msg = await tablet.autoSync();
    expect(msg, contains('Wrong sync passphrase'));
    expect(tablet.syncError, isNotEmpty);
    expect(cloud.text, saved);

    final noPass = await device(cloud, pass: '');
    expect(await noPass.autoSync(), contains('passphrase'));
    expect(cloud.text, saved);
    for (final s in [phone, tablet, noPass]) {
      await s.wipe();
    }
  });
}
