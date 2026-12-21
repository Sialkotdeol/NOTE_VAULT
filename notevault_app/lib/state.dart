// App state: notes, folders, settings, persistence, backup/merge, cloud sync.
import 'dart:async';
import 'dart:math';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'handwriting.dart';
import 'markdown.dart';
import 'exercise.dart';
import 'gdrive.dart';
import 'models.dart';
import 'services.dart';
import 'storage/store.dart';

const appVersion = '1.0.3';

class Filter {
  final String kind; // all | pinned | fav | canvas | trash | folder | tag
  final String? id;
  const Filter(this.kind, [this.id]);
  @override
  bool operator ==(Object other) => other is Filter && other.kind == kind && other.id == id;
  @override
  int get hashCode => Object.hash(kind, id);
}

/// Hooks the UI provides so sync can ask questions mid-operation.
typedef ChoiceAsker = Future<String?> Function(String title, String body, List<(String label, String value)> choices);
typedef PasswordAsker = Future<String?> Function(String title);

class AppState extends ChangeNotifier {
  final Store store;
  AppState(this.store);

  final Map<String, Note> notes = {};
  List<Folder> folders = [];
  Map<String, int> tombstones = {};
  Settings settings = Settings();
  late HwEngine hw;
  Filter filter = const Filter('all');
  String? currentId;
  bool loaded = false;
  bool zen = false;
  String saveState = '';

  Note? get current => currentId == null ? null : notes[currentId];

  // ------------------------------------------------------------ init
  Future<void> init() async {
    await store.init();
    settings = Settings.fromJson((await store.getMeta('settings')) as Map<String, dynamic>?);
    tombstones = Map<String, int>.from(((await store.getMeta('tombstones')) as Map?)?.map((k, v) => MapEntry('$k', (v as num).toInt())) ?? {});
    folders = (((await store.getMeta('folders')) as List?) ?? []).map((e) => Folder.fromJson(Map<String, dynamic>.from(e))).toList();
    for (final j in await store.loadNotes()) {
      try {
        final n = Note.fromJson(j);
        notes[n.id] = n;
      } catch (_) {}
    }
    hw = HwEngine(HwProfile.fromJson((await store.getMeta('hwProfile')) as Map<String, dynamic>?));
    if (notes.isEmpty && await store.getMeta('welcomed') != true) {
      final n = Note(id: uid(), title: 'Welcome to NoteVault 👋', content: welcomeText, pinned: true, welcome: true);
      notes[n.id] = n;
      await store.saveNote(n.toJson());
      await store.putMeta('welcomed', true);
    }
    loaded = true;
    notifyListeners();
    startAutoSync();
  }

  // ------------------------------------------------------------ queries
  List<Note> filtered([Filter? f]) {
    f ??= filter;
    var arr = notes.values.where((n) => f!.kind == 'trash' ? n.trashed : !n.trashed);
    switch (f.kind) {
      case 'pinned':
        arr = arr.where((n) => n.pinned);
      case 'fav':
        arr = arr.where((n) => n.favorite);
      case 'canvas':
        arr = arr.where((n) => n.isCanvas);
      case 'folder':
        arr = arr.where((n) => n.folderId == f!.id);
      case 'tag':
        arr = arr.where((n) => n.allTags.contains(f!.id));
    }
    final list = arr.toList();
    list.sort((a, b) {
      if (f!.kind != 'trash' && a.pinned != b.pinned) return a.pinned ? -1 : 1;
      switch (settings.sort) {
        case 'title':
          return a.displayTitle.toLowerCase().compareTo(b.displayTitle.toLowerCase());
        case 'created':
          return b.createdAt.compareTo(a.createdAt);
        default:
          return b.updatedAt.compareTo(a.updatedAt);
      }
    });
    return list;
  }

  String filterLabel([Filter? f]) {
    f ??= filter;
    return switch (f.kind) {
      'all' => 'All notes',
      'pinned' => 'Pinned',
      'fav' => 'Favorites',
      'canvas' => 'Handwriting',
      'trash' => 'Trash',
      'folder' => folders.where((x) => x.id == f!.id).firstOrNull?.name ?? 'Folder',
      _ => '#${f.id}',
    };
  }

  Map<String, int> tagCounts() {
    final m = <String, int>{};
    for (final n in notes.values) {
      if (n.trashed) continue;
      for (final t in n.allTags) {
        m[t] = (m[t] ?? 0) + 1;
      }
    }
    return Map.fromEntries(m.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
  }

  int count(String kind) => filtered(Filter(kind)).length;

  // ------------------------------------------------------------ mutations
  void setFilter(Filter f) {
    filter = f;
    notifyListeners();
  }

  Future<void> open(String? id) async {
    await flush();
    currentId = id;
    notifyListeners();
  }

  Future<Note> createNote({String type = 'md', String title = '', String content = '', List<String>? tags, String? folderId}) async {
    if (filter.kind == 'trash') filter = const Filter('all');
    final n = Note(
      id: uid(),
      type: type,
      title: title,
      content: content,
      folderId: folderId ?? (filter.kind == 'folder' ? filter.id : null),
      tags: tags ?? (filter.kind == 'tag' ? [filter.id!] : []),
    );
    notes[n.id] = n;
    await store.saveNote(n.toJson());
    await open(n.id);
    return n;
  }

  final Set<String> _pending = {};
  Timer? _saveTimer;

  /// Mark a note changed; it is written to disk shortly (debounced).
  /// Opens the handwriting exercise note, creating it the first time.
  Future<Note> openExercise() async {
    final ex = notes.values.where((n) => n.isCanvas && !n.trashed && n.title == exerciseTitle).firstOrNull;
    if (ex != null) {
      await open(ex.id);
      return ex;
    }
    final n = await createNote(type: 'canvas', title: exerciseTitle, folderId: null, tags: const []);
    n.pages = buildExercisePages();
    touch(n);
    return n;
  }

  void touch(Note n, {bool bumpTime = true, bool notify = true}) {
    if (bumpTime) n.updatedAt = nowMs();
    _pending.add(n.id);
    saveState = 'Saving…';
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 450), flush);
    if (notify) notifyListeners();
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    if (_pending.isEmpty) return;
    final ids = _pending.toList();
    _pending.clear();
    for (final id in ids) {
      final n = notes[id];
      if (n != null) await store.saveNote(n.toJson());
    }
    saveState = 'Saved';
    notifyListeners();
    scheduleAutoSync();
  }

  Future<void> saveNow(Note n, {bool bumpTime = true}) async {
    if (bumpTime) n.updatedAt = nowMs();
    _pending.remove(n.id);
    await store.saveNote(n.toJson());
    notifyListeners();
  }

  Future<void> trash(Note n) async {
    n.trashed = true;
    await saveNow(n);
    if (currentId == n.id) currentId = null;
    notifyListeners();
  }

  Future<void> restore(Note n) async {
    n.trashed = false;
    await saveNow(n);
  }

  Future<void> deleteForever(Note n) async {
    notes.remove(n.id);
    _pending.remove(n.id);
    tombstones[n.id] = nowMs();
    await store.deleteNote(n.id);
    await store.putMeta('tombstones', tombstones);
    if (currentId == n.id) currentId = null;
    notifyListeners();
  }

  Future<void> emptyTrash() async {
    for (final n in notes.values.where((n) => n.trashed).toList()) {
      notes.remove(n.id);
      tombstones[n.id] = nowMs();
      await store.deleteNote(n.id);
    }
    await store.putMeta('tombstones', tombstones);
    if (currentId != null && !notes.containsKey(currentId)) currentId = null;
    notifyListeners();
  }

  Future<Note> duplicate(Note n) async {
    await flush();
    final d = n.clone()
      ..id = uid()
      ..title = '${n.displayTitle} (copy)'
      ..pinned = false
      ..createdAt = nowMs()
      ..updatedAt = nowMs();
    notes[d.id] = d;
    await store.saveNote(d.toJson());
    await open(d.id);
    return d;
  }

  /// Saves an untouched copy of [n] (not opened), e.g. before switching its type.
  Future<Note> keepCopy(Note n, String label) async {
    await flush();
    final d = n.clone()
      ..id = uid()
      ..title = '${n.displayTitle} ($label)'
      ..pinned = false
      ..createdAt = nowMs()
      ..updatedAt = nowMs();
    notes[d.id] = d;
    await store.saveNote(d.toJson());
    notifyListeners();
    return d;
  }

  /// Canvas → typed note, in place: the text on each page becomes typed text
  /// in reading order, and drawings become pictures where they were.
  Future<void> canvasToTyped(Note n) async {
    if (!n.isCanvas) return;
    await flush();
    final parts = <String>[];
    for (var i = 0; i < n.pages!.length; i++) {
      final pg = n.pages![i];
      final items = <(double, String)>[for (final b in pg.blocks) if (b.text.trim().isNotEmpty) (b.y, b.text.trim())];
      final png = await drawingPng(pg, hw);
      if (png != null) {
        final id = await storeAttachment(png, 'drawing-page-${i + 1}.png', 'image/png');
        items.add((pg.strokes.map((k) => k.box[1]).reduce(min), '![Drawing](att:$id)'));
      }
      items.sort((a, b) => a.$1.compareTo(b.$1));
      if (items.isNotEmpty) parts.add(items.map((e) => e.$2).join('\n\n'));
    }
    n
      ..type = 'md'
      ..content = parts.isEmpty ? '' : '${parts.join('\n\n---\n\n')}\n'
      ..pages = null;
    await saveNow(n);
  }

  /// Typed note → canvas, in place. Returns the note's text with the Markdown
  /// marks removed, for the canvas to lay out (typed or handwritten).
  Future<String> typedToCanvas(Note n) async {
    if (n.isCanvas) return '';
    await flush();
    final text = markdownForCanvas(n.content);
    n
      ..type = 'canvas'
      ..content = ''
      ..pages = [CanvasPage()];
    await saveNow(n);
    return (n.title.isNotEmpty ? '${n.title}\n\n' : '') + text;
  }

  Future<Folder> addFolder(String name) async {
    final f = Folder(id: uid(), name: name.trim());
    folders.add(f);
    await store.putMeta('folders', folders.map((e) => e.toJson()).toList());
    notifyListeners();
    return f;
  }

  Future<void> renameFolder(Folder f, String name) async {
    f
      ..name = name.trim()
      ..updatedAt = nowMs();
    await store.putMeta('folders', folders.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  Future<void> deleteFolder(Folder f) async {
    folders.remove(f);
    await store.putMeta('folders', folders.map((e) => e.toJson()).toList());
    for (final n in notes.values.where((n) => n.folderId == f.id).toList()) {
      n.folderId = null;
      await store.saveNote(n.toJson());
    }
    if (filter.kind == 'folder' && filter.id == f.id) filter = const Filter('all');
    notifyListeners();
  }

  Future<void> saveSettings() async {
    await store.putMeta('settings', settings.toJson());
    notifyListeners();
  }

  Future<void> saveProfile() async {
    hw.bump();
    await store.putMeta('hwProfile', hw.profile.toJson());
    notifyListeners();
  }

  void toggleZen() {
    zen = !zen;
    notifyListeners();
  }

  // ------------------------------------------------------------ attachments
  final Map<String, Uint8List> _attCache = {};
  Future<String> storeAttachment(Uint8List bytes, String name, String type) async {
    final id = uid();
    await store.putFile(FileMeta(id, name, type, nowMs()), bytes);
    _attCache[id] = bytes;
    return id;
  }

  Future<Uint8List?> attachment(String id) async => _attCache[id] ??= (await store.getFile(id)) ?? Uint8List(0);

  // ------------------------------------------------------------ backup / merge
  Future<Map<String, dynamic>> exportData({bool includeFiles = true}) async {
    await flush();
    final files = <Map<String, dynamic>>[];
    if (includeFiles) {
      for (final f in await store.listFiles()) {
        final b = await store.getFile(f.id);
        if (b != null) files.add({...f.toJson(), 'data': 'data:${f.type};base64,${base64Encode(b)}'});
      }
    }
    return {
      'app': 'NoteVault',
      'version': 1,
      'appVersion': appVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'notes': notes.values.map((n) => n.toJson()).toList(),
      'folders': folders.map((f) => f.toJson()).toList(),
      'tombstones': tombstones,
      'hwProfile': hw.profile.toJson(),
      'prefs': {'theme': settings.theme, 'editorMode': settings.editorMode, 'fontSize': settings.fontSize},
      'files': files,
    };
  }

  static Map<String, dynamic> validate(dynamic d) {
    if (d is! Map || d['notes'] is! List) throw Exception('Not a NoteVault backup');
    return Map<String, dynamic>.from(d);
  }

  Future<void> applyData(Map<String, dynamic> d, String mode) async {
    d = validate(d);
    await flush();
    final incoming = (d['notes'] as List).whereType<Map>().where((j) => j['id'] is String).map((j) => Note.fromJson(Map<String, dynamic>.from(j))).toList();
    final inFolders = ((d['folders'] as List?) ?? []).whereType<Map>().where((f) => f['id'] != null && f['name'] != null).map((f) => Folder.fromJson(Map<String, dynamic>.from(f))).toList();
    final inTomb = Map<String, int>.from(((d['tombstones'] as Map?) ?? {}).map((k, v) => MapEntry('$k', (v as num).toInt())));
    final inProfile = d['hwProfile'] is Map ? HwProfile.fromJson(Map<String, dynamic>.from(d['hwProfile'])) : null;
    if (mode == 'overwrite') {
      await store.clearNotes();
      await store.clearFiles();
      notes
        ..clear()
        ..addEntries(incoming.map((n) => MapEntry(n.id, n)));
      folders = inFolders;
      tombstones = inTomb;
      if (inProfile != null) hw.profile = inProfile;
    } else {
      inTomb.forEach((id, t) => tombstones[id] = (tombstones[id] ?? 0) > t ? tombstones[id]! : t);
      for (final n in incoming) {
        final l = notes[n.id];
        if (l == null || n.updatedAt > l.updatedAt) notes[n.id] = n;
      }
      for (final f in inFolders) {
        final i = folders.indexWhere((x) => x.id == f.id);
        if (i < 0) {
          folders.add(f);
        } else if (f.updatedAt > folders[i].updatedAt) {
          folders[i] = f;
        }
      }
      for (final e in tombstones.entries) {
        final n = notes[e.key];
        if (n != null && n.updatedAt <= e.value) {
          notes.remove(e.key);
          await store.deleteNote(e.key);
        }
      }
      if (inProfile != null) {
        final P = hw.profile;
        final hadGlyphs = P.glyphs.isNotEmpty;
        inProfile.glyphs.forEach((c, vs) {
          if ((P.glyphs[c] ?? []).isEmpty) P.glyphs[c] = vs;
        });
        if (!hadGlyphs) P.traits = inProfile.traits;
      }
    }
    for (final n in notes.values) {
      await store.saveNote(n.toJson());
    }
    await store.putMeta('folders', folders.map((f) => f.toJson()).toList());
    await store.putMeta('tombstones', tombstones);
    await store.putMeta('hwProfile', hw.profile.toJson());
    hw.bump();
    final have = (await store.listFiles()).map((f) => f.id).toSet();
    for (final f in ((d['files'] as List?) ?? []).whereType<Map>()) {
      final id = f['id'] as String?, data = f['data'] as String?;
      if (id == null || data == null || have.contains(id)) continue;
      final comma = data.indexOf(',');
      if (comma < 0) continue;
      await store.putFile(FileMeta(id, f['name'] ?? 'file', f['type'] ?? 'application/octet-stream', (f['createdAt'] as num?)?.toInt() ?? nowMs()), base64Decode(data.substring(comma + 1)));
    }
    if (currentId != null && !notes.containsKey(currentId)) currentId = null;
    notifyListeners();
  }

  /// Parses a .json or .nvault backup (asks for the password when encrypted).
  static Future<Map<String, dynamic>?> parseBackup(String text, PasswordAsker askPassword, {String title = 'Backup password'}) async {
    dynamic d;
    try {
      d = jsonDecode(text);
    } catch (_) {
      throw Exception('File is not a valid backup');
    }
    if (d is Map && d['format'] == 'nvault') {
      final pass = await askPassword(title);
      if (pass == null) return null;
      d = jsonDecode(await Vault.decrypt(Map<String, dynamic>.from(d), pass));
    }
    return validate(d);
  }

  // ------------------------------------------------------------ sync
  static const syncFile = 'notevault.json';
  SyncSettings get sc => settings.sync;
  bool syncBusy = false;
  String syncMessage = '';

  Future<String> localHash() {
    final ns = notes.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    return sha256Hex(jsonEncode([
      ns.map((n) => [n.id, n.updatedAt, n.trashed]).toList(),
      folders.map((f) => [f.id, f.name]).toList(),
      (tombstones.keys.toList()..sort()),
    ]));
  }

  Map<String, String> get _gh => {
        'Accept': 'application/vnd.github+json',
        'Authorization': 'Bearer ${sc.gistToken.trim()}',
        'X-GitHub-Api-Version': '2022-11-28',
        'Content-Type': 'application/json',
      };
  Map<String, String> get _dav => sc.davUser.isEmpty ? {} : {'Authorization': 'Basic ${base64Encode(utf8.encode('${sc.davUser}:${sc.davPass}'))}'};

  static String _ghMsg(http.Response r) {
    try {
      return 'GitHub: ${jsonDecode(r.body)['message'] ?? r.statusCode}';
    } catch (_) {
      return 'GitHub: HTTP ${r.statusCode}';
    }
  }

  Future<String?> _remoteGet() async {
    if (sc.provider == 'gist') {
      if (sc.gistToken.isEmpty) throw Exception('Add a GitHub token first');
      if (sc.gistId.isEmpty) {
        final r = await http.get(Uri.parse('https://api.github.com/gists?per_page=100'), headers: _gh);
        if (r.statusCode >= 300) throw Exception(_ghMsg(r));
        final g = (jsonDecode(r.body) as List).firstWhere((g) => (g['files'] as Map?)?.containsKey(syncFile) == true, orElse: () => null);
        if (g == null) return null;
        sc.gistId = g['id'];
        await saveSettings();
      }
      final r = await http.get(Uri.parse('https://api.github.com/gists/${sc.gistId}'), headers: _gh);
      if (r.statusCode == 404) {
        sc.gistId = '';
        await saveSettings();
        return null;
      }
      if (r.statusCode >= 300) throw Exception(_ghMsg(r));
      final f = (jsonDecode(r.body)['files'] as Map?)?[syncFile];
      if (f == null) return null;
      if (f['truncated'] == true) {
        final rr = await http.get(Uri.parse(f['raw_url']));
        if (rr.statusCode >= 300) throw Exception('Could not download large gist file');
        return utf8.decode(rr.bodyBytes);
      }
      return f['content'] as String;
    }
    if (sc.provider == 'webdav') {
      if (sc.davUrl.isEmpty) throw Exception('Add a WebDAV file URL first');
      final r = await http.get(Uri.parse(sc.davUrl), headers: _dav);
      if (r.statusCode == 404) return null;
      if (r.statusCode >= 300) throw Exception('WebDAV: HTTP ${r.statusCode}');
      return utf8.decode(r.bodyBytes);
    }
    throw Exception('Choose a sync provider');
  }

  Future<void> _remotePut(String text) async {
    if (sc.provider == 'gist') {
      final body = jsonEncode({
        'description': 'NoteVault Sync (do not edit by hand)',
        if (sc.gistId.isEmpty) 'public': false,
        'files': {syncFile: {'content': text}},
      });
      final r = sc.gistId.isEmpty
          ? await http.post(Uri.parse('https://api.github.com/gists'), headers: _gh, body: body)
          : await http.patch(Uri.parse('https://api.github.com/gists/${sc.gistId}'), headers: _gh, body: body);
      if (r.statusCode >= 300) throw Exception(_ghMsg(r));
      sc.gistId = jsonDecode(r.body)['id'];
      return;
    }
    final r = await http.put(Uri.parse(sc.davUrl), headers: {..._dav, 'Content-Type': 'application/json'}, body: utf8.encode(text));
    if (r.statusCode >= 300) throw Exception('WebDAV: HTTP ${r.statusCode}');
  }

  Future<String> _passphrase(PasswordAsker ask) async {
    if (sc.passphrase.isNotEmpty) return sc.passphrase;
    final p = await ask('Sync passphrase');
    if (p == null) throw const _Cancelled();
    return p;
  }

  Future<Map<String, dynamic>> _parseRemote(String text, PasswordAsker ask) async {
    var d = jsonDecode(text);
    if (d is Map && d['format'] == 'nvault') d = jsonDecode(await Vault.decrypt(Map<String, dynamic>.from(d), await _passphrase(ask)));
    return validate(d);
  }

  Future<void> _done(String remoteText) async {
    sc.lastRemoteHash = await sha256Hex(remoteText);
    sc.lastLocalHash = await localHash();
    sc.lastSyncAt = nowMs();
    await saveSettings();
  }

  /// Returns a user-facing result message; throws on error.
  Future<String> sync(String kind, ChoiceAsker ask, PasswordAsker askPass) async {
    if (syncBusy) return 'Sync already running';
    syncBusy = true;
    syncMessage = kind == 'push' ? 'Pushing…' : 'Pulling…';
    notifyListeners();
    try {
      final remote = await _remoteGet();
      if (kind == 'push') {
        if (remote != null && await sha256Hex(remote) != sc.lastRemoteHash) {
          final ch = await ask('⚠️ Remote has changed',
              'The cloud copy was updated from another device since this device last synced.\n\nMerge then push: combines both (newest edit of each note wins).\nOverwrite remote: replaces the cloud copy with this device’s notes.',
              [('Cancel', ''), ('Overwrite remote', 'over'), ('Merge then push', 'merge')]);
          if (ch == null || ch.isEmpty) throw const _Cancelled();
          if (ch == 'merge') await applyData(await _parseRemote(remote, askPass), 'merge');
        }
        var text = jsonEncode(await exportData());
        if (sc.encrypt) text = await Vault.encrypt(text, await _passphrase(askPass));
        await _remotePut(text);
        await _done(text);
        return 'Pushed to cloud ✓';
      } else {
        if (remote == null) return 'Nothing in the cloud yet — Push first';
        final rh = await sha256Hex(remote), lh = await localHash();
        if (rh == sc.lastRemoteHash && lh == sc.lastLocalHash) return 'Already up to date';
        final localChanged = sc.lastLocalHash.isNotEmpty ? lh != sc.lastLocalHash : notes.values.any((n) => !n.welcome);
        final d = await _parseRemote(remote, askPass);
        var mode = 'overwrite';
        if (localChanged) {
          final ch = await ask('⚠️ Local changes not pushed',
              'This device has changes that are not in the cloud copy (${(d['notes'] as List).length} notes in cloud, ${notes.length} here).\n\nMerge: keeps both (newest edit of each note wins).\nReplace local: discards this device’s unsynced changes.',
              [('Cancel', ''), ('Replace local', 'overwrite'), ('Merge', 'merge')]);
          if (ch == null || ch.isEmpty) throw const _Cancelled();
          mode = ch;
        }
        await applyData(d, mode);
        await _done(remote);
        return 'Pulled from cloud (${mode == 'merge' ? 'merged' : 'replaced'}) ✓';
      }
    } on _Cancelled {
      return 'Sync cancelled';
    } finally {
      syncBusy = false;
      syncMessage = '';
      notifyListeners();
    }
  }

  // ------------------------------------------------------------ Google Drive auto-sync
  late GDrive drive = GDrive(() => settings.sync, saveSettings);
  Timer? _autoTimer, _autoTick;
  bool _autoAgain = false;

  /// Shown under Backup & Sync; empty when all is well.
  String syncError = '';

  bool get autoSyncOn => sc.provider == 'gdrive' && sc.gdriveConnected;

  /// Starts (or stops) the background loop that matches the current settings.
  void startAutoSync() {
    _autoTick?.cancel();
    _autoTimer?.cancel();
    if (!autoSyncOn) return;
    _autoTick = Timer.periodic(const Duration(seconds: 60), (_) => autoSync());
    scheduleAutoSync(Duration.zero);
  }

  /// Syncs a few seconds after the last change, so a burst of typing is one upload.
  void scheduleAutoSync([Duration delay = const Duration(seconds: 4)]) {
    if (!autoSyncOn) return;
    _autoTimer?.cancel();
    _autoTimer = Timer(delay, autoSync);
  }

  Future<void> connectDrive() async {
    await drive.connect();
    sc.provider = 'gdrive';
    sc.encrypt = true;
    sc.lastRemoteHash = '';
    sc.lastLocalHash = '';
    syncError = '';
    await saveSettings();
    startAutoSync();
    notifyListeners();
  }

  Future<void> disconnectDrive() async {
    _autoTick?.cancel();
    _autoTimer?.cancel();
    await drive.disconnect();
    sc.lastRemoteHash = '';
    sc.lastLocalHash = '';
    syncError = '';
    await saveSettings();
    notifyListeners();
  }

  /// Merges the Drive copy into this device and uploads the result, without
  /// asking anything: the newest edit of each note wins, deletions carry over.
  /// Returns a message for a manual "Sync now".
  Future<String> autoSync() async {
    if (!autoSyncOn) return 'Google Drive is not connected';
    if (syncBusy) {
      _autoAgain = true;
      return 'Sync already running';
    }
    if (sc.encrypt && sc.passphrase.isEmpty) {
      syncError = 'Enter your sync passphrase to start syncing';
      notifyListeners();
      return syncError;
    }
    syncBusy = true;
    syncMessage = 'Syncing with Google Drive…';
    notifyListeners();
    try {
      await flush();
      _autoTimer?.cancel(); // the flush above would only schedule this same sync again
      final firstSync = sc.lastRemoteHash.isEmpty;
      final localChanged = sc.lastLocalHash.isEmpty || await localHash() != sc.lastLocalHash;
      var remote = await drive.find(syncFile);
      var uploaded = false;
      for (var round = 0; round < 3; round++) {
        if (remote != null && remote.md5 != sc.lastRemoteHash) {
          final d = await _parseRemote(await drive.download(remote.id), (_) async => null);
          if (firstSync) await _dropUntouchedWelcome();
          await applyData(d, 'merge');
        }
        // Upload only when this device has something the cloud copy lacks.
        if (remote != null && !localChanged) break;
        // Someone else may have uploaded while this device was merging: merge that first.
        final again = await drive.find(syncFile);
        if (again?.md5 != remote?.md5) {
          remote = again;
          continue;
        }
        var text = jsonEncode(await exportData());
        if (sc.encrypt) text = await Vault.encrypt(text, sc.passphrase);
        remote = await drive.upload(syncFile, remote?.id, text);
        uploaded = true;
        break;
      }
      if (remote != null) sc.lastRemoteHash = remote.md5;
      sc.lastLocalHash = await localHash();
      sc.lastSyncAt = nowMs();
      syncError = '';
      await saveSettings();
      return uploaded ? 'Synced with Google Drive ✓' : 'Up to date ✓';
    } on NeedsSignIn {
      syncError = 'Google Drive needs you to sign in again (tap Connect)';
      sc.gdriveConnected = false;
      await saveSettings();
      return syncError;
    } on _Cancelled {
      syncError = 'Enter your sync passphrase to start syncing';
      return syncError;
    } catch (e) {
      var m = e.toString().replaceFirst('Exception: ', '');
      if (m.startsWith('Wrong password')) m = 'Wrong sync passphrase: use the same one as your other devices';
      if (m.contains('SocketException') || m.contains('ClientException') || m.contains('Failed host lookup')) m = 'Offline: will sync when you are back online';
      syncError = m;
      return m;
    } finally {
      syncBusy = false;
      syncMessage = '';
      notifyListeners();
      if (_autoAgain) {
        _autoAgain = false;
        scheduleAutoSync(const Duration(seconds: 1));
      }
    }
  }

  /// A new device's welcome note would otherwise be copied to every device.
  Future<void> _dropUntouchedWelcome() async {
    for (final n in notes.values.where((n) => n.welcome && n.updatedAt <= n.createdAt + 1000).toList()) {
      notes.remove(n.id);
      await store.deleteNote(n.id);
    }
  }

  Future<void> wipe() async {
    _autoTick?.cancel();
    _autoTimer?.cancel();
    await store.wipe();
    notes.clear();
    folders = [];
    tombstones = {};
    settings = Settings();
    hw.profile = HwProfile();
    hw.bump();
    currentId = null;
    notifyListeners();
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}

const welcomeText = '''Welcome! Everything here is stored **on this device** and works offline. A few things to try:

## Checklists
- [x] Install NoteVault
- [ ] Tap this checkbox in the preview — the Markdown updates itself
- [ ] Press **Ctrl/Cmd + K** to search everything
- [ ] Press **Ctrl/Cmd + Shift + F** for distraction-free focus mode

## Make any kind of note
Tap ✨ (or **Ctrl/Cmd + Shift + G**) and describe what you need — *"build log for my homelab with errors, fixes and timings"*, *"study notes on photosynthesis"*, *"rough poetry about rain"*. NoteVault builds a custom structure offline; add a free Gemini or Groq key in **Settings** for AI-generated structures.

## Handwriting
Tap ✏️ for a canvas (Plain, Ruled, Dot grid or Graph paper). Open **My Handwriting** to draw your own letters or analyse a photo of your handwriting, then type into the **AI Handwriting** panel and tap **Add to Canvas** to have it written in *your* style.

## Markdown
**Bold**, *italic*, ~~strike~~, ==highlight==, `inline code`, [links](https://example.com), tags (type # before a word), tables and code blocks:

```dart
print('hello from NoteVault');
```

| Shortcut | Action |
| --- | --- |
| Ctrl/Cmd + N | New note |
| Ctrl/Cmd + E | Edit / split / preview |
| Ctrl/Cmd + / | All shortcuts |

> Back up regularly from **Backup & Sync** — plain .json, password-encrypted .nvault, or free cloud sync via GitHub Gist / WebDAV. Backups work with the NoteVault web version too.

#welcome
''';
