import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'store.dart';

Store createStore() => IoStore();

/// One JSON file per note under `app-support/notevault/`, written atomically.
class IoStore implements Store {
  late Directory root;
  Directory get _notes => Directory('${root.path}/notes');
  Directory get _meta => Directory('${root.path}/meta');
  Directory get _files => Directory('${root.path}/files');
  List<FileMeta>? _index;

  /// Tests can point the store at a temp folder.
  static Directory? overrideRoot;

  @override
  String get location => root.path;

  @override
  Future<void> init() async {
    root = overrideRoot ?? Directory('${(await getApplicationSupportDirectory()).path}/notevault');
    for (final d in [_notes, _meta, _files]) {
      await d.create(recursive: true);
    }
  }

  Future<void> _write(File f, List<int> bytes) async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<List<Map<String, dynamic>>> loadNotes() async {
    final out = <Map<String, dynamic>>[];
    await for (final e in _notes.list()) {
      if (e is File && e.path.endsWith('.json')) {
        try {
          out.add(Map<String, dynamic>.from(jsonDecode(await e.readAsString())));
        } catch (_) {/* skip corrupt file */}
      }
    }
    return out;
  }

  String _safe(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

  @override
  Future<void> saveNote(Map<String, dynamic> json) => _write(File('${_notes.path}/${_safe(json['id'])}.json'), utf8.encode(jsonEncode(json)));

  @override
  Future<void> deleteNote(String id) async {
    final f = File('${_notes.path}/${_safe(id)}.json');
    if (await f.exists()) await f.delete();
  }

  @override
  Future<void> clearNotes() async {
    await for (final e in _notes.list()) {
      await e.delete();
    }
  }

  @override
  Future<dynamic> getMeta(String key) async {
    final f = File('${_meta.path}/${_safe(key)}.json');
    if (!await f.exists()) return null;
    try {
      return jsonDecode(await f.readAsString());
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> putMeta(String key, Object? value) => _write(File('${_meta.path}/${_safe(key)}.json'), utf8.encode(jsonEncode(value)));

  @override
  Future<List<FileMeta>> listFiles() async {
    if (_index != null) return _index!;
    final f = File('${_files.path}/index.json');
    if (!await f.exists()) return _index = [];
    try {
      return _index = (jsonDecode(await f.readAsString()) as List).map((e) => FileMeta.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return _index = [];
    }
  }

  @override
  Future<Uint8List?> getFile(String id) async {
    final f = File('${_files.path}/${_safe(id)}.bin');
    return await f.exists() ? f.readAsBytes() : null;
  }

  @override
  Future<void> putFile(FileMeta meta, Uint8List bytes) async {
    await _write(File('${_files.path}/${_safe(meta.id)}.bin'), bytes);
    final idx = await listFiles();
    idx.removeWhere((e) => e.id == meta.id);
    idx.add(meta);
    await _write(File('${_files.path}/index.json'), utf8.encode(jsonEncode(idx.map((e) => e.toJson()).toList())));
  }

  @override
  Future<void> clearFiles() async {
    await for (final e in _files.list()) {
      await e.delete();
    }
    _index = [];
  }

  @override
  Future<void> wipe() async {
    await clearNotes();
    await clearFiles();
    await for (final e in _meta.list()) {
      await e.delete();
    }
  }
}
