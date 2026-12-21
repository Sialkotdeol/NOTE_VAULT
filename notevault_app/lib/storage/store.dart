// Storage abstraction: JSON files on native platforms, localStorage on web.
import 'dart:typed_data';

import 'store_stub.dart'
    if (dart.library.io) 'store_io.dart'
    if (dart.library.js_interop) 'store_web.dart' as impl;

class FileMeta {
  final String id, name, type;
  final int createdAt;
  FileMeta(this.id, this.name, this.type, this.createdAt);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'type': type, 'createdAt': createdAt};
  factory FileMeta.fromJson(Map<String, dynamic> j) => FileMeta(j['id'], j['name'] ?? 'file', j['type'] ?? 'application/octet-stream', (j['createdAt'] as num?)?.toInt() ?? 0);
}

abstract class Store {
  Future<void> init();
  Future<List<Map<String, dynamic>>> loadNotes();
  Future<void> saveNote(Map<String, dynamic> json);
  Future<void> deleteNote(String id);
  Future<void> clearNotes();
  Future<dynamic> getMeta(String key);
  Future<void> putMeta(String key, Object? value);
  Future<List<FileMeta>> listFiles();
  Future<Uint8List?> getFile(String id);
  Future<void> putFile(FileMeta meta, Uint8List bytes);
  Future<void> clearFiles();
  Future<void> wipe();
  String get location;
}

Store createStore() => impl.createStore();
