import 'dart:convert';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'store.dart';

Store createStore() => WebStore();

/// Browser build: keeps data in localStorage (fine for testing / light use;
/// the installable native apps store data as files instead).
class WebStore implements Store {
  web.Storage get _ls => web.window.localStorage;
  static const _p = 'nvapp.';

  @override
  String get location => 'browser localStorage';

  @override
  Future<void> init() async {}

  Iterable<String> _keys(String prefix) sync* {
    for (var i = 0; i < _ls.length; i++) {
      final k = _ls.key(i);
      if (k != null && k.startsWith(prefix)) yield k;
    }
  }

  @override
  Future<List<Map<String, dynamic>>> loadNotes() async =>
      _keys('${_p}note.').map((k) => Map<String, dynamic>.from(jsonDecode(_ls.getItem(k)!))).toList();

  @override
  Future<void> saveNote(Map<String, dynamic> json) async => _ls.setItem('${_p}note.${json['id']}', jsonEncode(json));

  @override
  Future<void> deleteNote(String id) async => _ls.removeItem('${_p}note.$id');

  @override
  Future<void> clearNotes() async {
    for (final k in _keys('${_p}note.').toList()) {
      _ls.removeItem(k);
    }
  }

  @override
  Future<dynamic> getMeta(String key) async {
    final v = _ls.getItem('${_p}meta.$key');
    return v == null ? null : jsonDecode(v);
  }

  @override
  Future<void> putMeta(String key, Object? value) async => _ls.setItem('${_p}meta.$key', jsonEncode(value));

  @override
  Future<List<FileMeta>> listFiles() async =>
      _keys('${_p}fmeta.').map((k) => FileMeta.fromJson(Map<String, dynamic>.from(jsonDecode(_ls.getItem(k)!)))).toList();

  @override
  Future<Uint8List?> getFile(String id) async {
    final v = _ls.getItem('${_p}file.$id');
    return v == null ? null : base64Decode(v);
  }

  @override
  Future<void> putFile(FileMeta meta, Uint8List bytes) async {
    _ls.setItem('${_p}file.${meta.id}', base64Encode(bytes));
    _ls.setItem('${_p}fmeta.${meta.id}', jsonEncode(meta.toJson()));
  }

  @override
  Future<void> clearFiles() async {
    for (final k in [..._keys('${_p}file.'), ..._keys('${_p}fmeta.')]) {
      _ls.removeItem(k);
    }
  }

  @override
  Future<void> wipe() async {
    for (final k in _keys(_p).toList()) {
      _ls.removeItem(k);
    }
  }
}
