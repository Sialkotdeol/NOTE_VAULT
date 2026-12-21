// Data model. JSON shape is identical to the NoteVault web version, so
// backups and sync files are interchangeable between the two.
import 'dart:math';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

final _rnd = Random();
String uid() =>
    DateTime.now().millisecondsSinceEpoch.toRadixString(36) +
    List.generate(7, (_) => '0123456789abcdefghijklmnopqrstuvwxyz'[_rnd.nextInt(36)]).join();

String todayISO() {
  final d = DateTime.now();
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

double _d(dynamic v, [double def = 0]) => v is num ? v.toDouble() : def;
int _i(dynamic v, [int def = 0]) => v is num ? v.toInt() : def;

/// A freehand stroke. [p] is a flat list x,y,pressure,x,y,pressure…
class Stroke {
  String t; // 'pen' | 'hl'
  String c; // #rrggbb
  double w;
  List<double> p;
  Stroke({required this.t, required this.c, required this.w, required this.p});
  factory Stroke.fromJson(Map<String, dynamic> j) => Stroke(
        t: j['t'] ?? 'pen',
        c: j['c'] ?? '#1d1d1f',
        w: _d(j['w'], 2.5),
        p: ((j['p'] as List?) ?? const []).map((e) => _d(e)).toList(),
      );
  Map<String, dynamic> toJson() => {'t': t, 'c': c, 'w': w, 'p': p.map((v) => (v * 10).round() / 10).toList()};
  Stroke copy() => Stroke(t: t, c: c, w: w, p: List.of(p));

  List<double>? _bb;
  int _bbKey = 0;
  /// Bounding box [x0,y0,x1,y1] including half the width.
  List<double> get box {
    final key = Object.hash(p.length, p.isEmpty ? 0 : p[0], p.isEmpty ? 0 : p[1]);
    if (_bb != null && _bbKey == key) return _bb!;
    double x0 = double.infinity, y0 = double.infinity, x1 = -double.infinity, y1 = -double.infinity;
    for (var i = 0; i + 1 < p.length; i += 3) {
      x0 = min(x0, p[i]);
      x1 = max(x1, p[i]);
      y0 = min(y0, p[i + 1]);
      y1 = max(y1, p[i + 1]);
    }
    _bbKey = key;
    return _bb = [x0 - w, y0 - w, x1 + w, y1 + w];
  }

  bool hit(double x, double y, double r) {
    final b = box;
    if (x < b[0] - r || x > b[2] + r || y < b[1] - r || y > b[3] + r) return false;
    if (p.length <= 3) return sqrt(pow(p[0] - x, 2) + pow(p[1] - y, 2)) < r + w / 2;
    final rr = r + w / 2;
    for (var i = 3; i + 1 < p.length; i += 3) {
      final ax = p[i - 3], ay = p[i - 2], bx = p[i], by = p[i + 1];
      final dx = bx - ax, dy = by - ay, l2 = dx * dx + dy * dy;
      final t = l2 == 0 ? 0.0 : (((x - ax) * dx + (y - ay) * dy) / l2).clamp(0.0, 1.0);
      final px = ax + t * dx - x, py = ay + t * dy - y;
      if (px * px + py * py < rr * rr) return true;
    }
    return false;
  }

  void translate(double dx, double dy) {
    for (var i = 0; i + 1 < p.length; i += 3) {
      p[i] += dx;
      p[i + 1] += dy;
    }
    _bb = null;
  }
}

/// A block of typed text rendered in the user's handwriting.
class HwBlock {
  String id;
  String text;
  double x, y, size, w, lh;
  int seed;
  String? color;
  bool typed; // printed text (e.g. exercise prompts), not handwriting
  /// Set for a typed text box (see fonts.dart); null = written by the handwriting engine.
  String? font;
  bool bold, italic, underline;
  String align; // left | center | right
  HwBlock({required this.id, required this.text, required this.x, required this.y, required this.size, required this.w, required this.lh, required this.seed, this.color, this.typed = false, this.font, this.bold = false, this.italic = false, this.underline = false, this.align = 'left'});
  bool get isTextBox => font != null && !typed;
  factory HwBlock.fromJson(Map<String, dynamic> j) => HwBlock(
        id: j['id'] ?? uid(),
        text: j['text'] ?? '',
        x: _d(j['x']),
        y: _d(j['y']),
        size: _d(j['size'], 20),
        w: _d(j['w'], 600),
        lh: _d(j['lh'], 50),
        seed: _i(j['seed'], 1),
        color: j['color'],
        typed: j['typed'] == true,
        font: j['font'],
        bold: j['bold'] == true,
        italic: j['italic'] == true,
        underline: j['underline'] == true,
        align: j['align'] ?? 'left',
      );
  Map<String, dynamic> toJson() => {
        'id': id, 'text': text, 'x': x, 'y': y, 'size': size, 'w': w, 'lh': lh, 'seed': seed, 'color': color, if (typed) 'typed': true,
        if (font != null) 'font': font, if (bold) 'bold': true, if (italic) 'italic': true, if (underline) 'underline': true, if (align != 'left') 'align': align,
      };
  HwBlock copy() => HwBlock(id: id, text: text, x: x, y: y, size: size, w: w, lh: lh, seed: seed, color: color, typed: typed, font: font, bold: bold, italic: italic, underline: underline, align: align);
}

class CanvasPage {
  String bg; // plain | ruled | dots | graph
  List<Stroke> strokes;
  List<HwBlock> blocks;
  CanvasPage({this.bg = 'ruled', List<Stroke>? strokes, List<HwBlock>? blocks})
      : strokes = strokes ?? [],
        blocks = blocks ?? [];
  factory CanvasPage.fromJson(Map<String, dynamic> j) => CanvasPage(
        bg: j['bg'] ?? 'ruled',
        strokes: ((j['strokes'] as List?) ?? []).map((e) => Stroke.fromJson(Map<String, dynamic>.from(e))).toList(),
        blocks: ((j['blocks'] as List?) ?? []).map((e) => HwBlock.fromJson(Map<String, dynamic>.from(e))).toList(),
      );
  Map<String, dynamic> toJson() => {'bg': bg, 'strokes': strokes.map((s) => s.toJson()).toList(), 'blocks': blocks.map((b) => b.toJson()).toList()};
}

class Note {
  String id;
  String type; // 'md' | 'canvas'
  String title;
  String content;
  String? folderId;
  List<String> tags;
  bool pinned, favorite, trashed, welcome;
  int createdAt, updatedAt;
  List<CanvasPage>? pages;
  String? font; // typed notes: font id (fonts.dart); null = the default from Settings

  Note({
    required this.id,
    this.type = 'md',
    this.title = '',
    this.content = '',
    this.folderId,
    List<String>? tags,
    this.pinned = false,
    this.favorite = false,
    this.trashed = false,
    this.welcome = false,
    int? createdAt,
    int? updatedAt,
    this.pages,
    this.font,
  })  : tags = tags ?? [],
        createdAt = createdAt ?? nowMs(),
        updatedAt = updatedAt ?? nowMs() {
    if (type == 'canvas' && (pages == null || pages!.isEmpty)) pages = [CanvasPage()];
  }

  bool get isCanvas => type == 'canvas';

  factory Note.fromJson(Map<String, dynamic> j) {
    final cv = j['canvas'];
    return Note(
      id: j['id'],
      type: j['type'] ?? 'md',
      title: j['title'] ?? '',
      content: j['content'] ?? '',
      folderId: j['folderId'],
      tags: ((j['tags'] as List?) ?? []).map((e) => '$e').toList(),
      pinned: j['pinned'] == true,
      favorite: j['favorite'] == true,
      trashed: j['trashed'] == true,
      welcome: j['welcome'] == true,
      createdAt: _i(j['createdAt'], nowMs()),
      updatedAt: _i(j['updatedAt'], nowMs()),
      pages: cv is Map ? ((cv['pages'] as List?) ?? []).map((e) => CanvasPage.fromJson(Map<String, dynamic>.from(e))).toList() : null,
      font: j['font'],
    );
  }
  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'content': content,
        'folderId': folderId,
        'tags': tags,
        'pinned': pinned,
        'favorite': favorite,
        'trashed': trashed,
        if (welcome) 'welcome': true,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        if (isCanvas) 'canvas': {'pages': pages!.map((p) => p.toJson()).toList()},
        if (font != null) 'font': font,
      };

  static final _tagRe = RegExp(r'(^|\s)#([\p{L}\p{N}_\-/]{1,40})', unicode: true);
  static final _fenceRe = RegExp(r'```[\s\S]*?```');

  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    if (isCanvas) return 'Untitled canvas';
    for (final l in content.split('\n')) {
      if (l.trim().isNotEmpty) {
        final t = l.replaceFirst(RegExp(r'^#+\s*'), '').trim();
        return t.length > 80 ? t.substring(0, 80) : t;
      }
    }
    return 'Untitled';
  }

  String get snippet {
    if (isCanvas) {
      final txt = pages!.expand((p) => p.blocks.map((b) => b.text)).join(' ');
      if (txt.trim().isNotEmpty) return txt.replaceAll(RegExp(r'\s+'), ' ');
      return '${pages!.length} page${pages!.length > 1 ? 's' : ''} · handwriting';
    }
    final s = content
        .replaceAll(_fenceRe, ' ')
        .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '🖼')
        .replaceAll(RegExp(r'[#>*_`~\-\[\]|]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return s.length > 180 ? s.substring(0, 180) : s;
  }

  /// Explicit tags plus #hashtags found in markdown content.
  List<String> get allTags {
    final set = <String>{...tags};
    if (!isCanvas) {
      for (final m in _tagRe.allMatches(content.replaceAll(_fenceRe, ''))) {
        set.add(m.group(2)!.toLowerCase());
      }
    }
    return set.toList();
  }

  Note clone() => Note.fromJson(toJson());
}

class Folder {
  String id, name;
  int createdAt, updatedAt;
  Folder({required this.id, required this.name, int? createdAt, int? updatedAt})
      : createdAt = createdAt ?? nowMs(),
        updatedAt = updatedAt ?? nowMs();
  factory Folder.fromJson(Map<String, dynamic> j) => Folder(id: j['id'], name: j['name'] ?? 'Folder', createdAt: _i(j['createdAt']), updatedAt: _i(j['updatedAt']));
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'createdAt': createdAt, 'updatedAt': updatedAt};
}

/// One drawn variant of a glyph: list of strokes in a 100×100 cell (flat x,y,p).
class GlyphVariant {
  List<List<double>> s;
  GlyphVariant(this.s);
  factory GlyphVariant.fromJson(Map<String, dynamic> j) =>
      GlyphVariant(((j['s'] as List?) ?? []).map((st) => (st as List).map((e) => _d(e)).toList()).toList());
  Map<String, dynamic> toJson() => {'s': s};
  (double, double)? _b;
  (double, double) get bounds {
    if (_b != null) return _b!;
    double a = double.infinity, b = -double.infinity;
    for (final st in s) {
      for (var i = 0; i < st.length; i += 3) {
        a = min(a, st[i]);
        b = max(b, st[i]);
      }
    }
    return _b = a.isFinite ? (a, b) : (40.0, 60.0);
  }

  (List<double>?, List<double>?)? _io;

  /// Where this letter can be joined, as [x, y, pressure] in glyph units:
  /// entry = where the pen first touches down, exit = where it finally lifts
  /// (dots skipped). Each is null unless it sits on the correct side of the
  /// letter (entry left, exit right) between the x-height and the baseline,
  /// i.e. unless the letter was written to be joined. Print letters (an "o"
  /// started at the top, an "l" started at the top of its stem) therefore
  /// stay unjoined instead of getting a line slashed through them.
  (List<double>?, List<double>?) get joinPoints {
    if (_io != null) return _io!;
    const xh = 44.0, base = 70.0;
    final main = <List<double>>[];
    for (final st in s) {
      if (st.length < 3) continue;
      double len = 0;
      for (var i = 3; i + 1 < st.length; i += 3) {
        len += sqrt(pow(st[i] - st[i - 3], 2) + pow(st[i + 1] - st[i - 2], 2));
      }
      if (len >= 8 || s.length == 1) main.add(st);
    }
    if (main.isEmpty) return _io = (null, null);
    double a = double.infinity, b = -double.infinity;
    for (final st in main) {
      for (var i = 0; i < st.length; i += 3) {
        a = min(a, st[i]);
        b = max(b, st[i]);
      }
    }
    final zone = max(4.0, (b - a) * 0.3);
    bool band(double y) => y >= xh - 10 && y <= base + 6;
    final f = main.first, l = main.last;
    final en = [f[0], f[1], f[2]], ex = [l[l.length - 3], l[l.length - 2], l[l.length - 1]];
    return _io = (band(en[1]) && en[0] <= a + zone ? en : null, band(ex[1]) && ex[0] >= b - zone ? ex : null);
  }
}

class HwTraits {
  double width, slant, spacing, wordSpacing, wobble, sizeVar, lineHeight;
  String color;
  bool joined; // cursive: link drawn letters inside a word (stored as 'cursive')
  HwTraits({this.width = 2.4, this.slant = 6, this.spacing = 0.14, this.wordSpacing = 0.75, this.wobble = 0.35, this.sizeVar = 0.07, this.color = '#1b2a6b', this.lineHeight = 2.7, this.joined = false});
  factory HwTraits.fromJson(Map<String, dynamic> j) => HwTraits(
        width: _d(j['width'], 2.4),
        slant: _d(j['slant'], 6),
        spacing: _d(j['spacing'], 0.14),
        wordSpacing: _d(j['wordSpacing'], 0.75),
        wobble: _d(j['wobble'], 0.35),
        sizeVar: _d(j['sizeVar'], 0.07),
        color: j['color'] ?? '#1b2a6b',
        lineHeight: _d(j['lineHeight'], 2.7),
        joined: j['cursive'] == true,
      );
  Map<String, dynamic> toJson() => {'width': width, 'slant': slant, 'spacing': spacing, 'wordSpacing': wordSpacing, 'wobble': wobble, 'sizeVar': sizeVar, 'color': color, 'lineHeight': lineHeight, 'cursive': joined};
}

class HwProfile {
  HwTraits traits;
  Map<String, List<GlyphVariant>> glyphs;
  double glyphSlant;
  HwProfile({HwTraits? traits, Map<String, List<GlyphVariant>>? glyphs, this.glyphSlant = 0})
      : traits = traits ?? HwTraits(),
        glyphs = glyphs ?? {};
  factory HwProfile.fromJson(Map<String, dynamic>? j) {
    if (j == null) return HwProfile();
    final g = <String, List<GlyphVariant>>{};
    (j['glyphs'] as Map?)?.forEach((k, v) {
      g['$k'] = (v as List).map((e) => GlyphVariant.fromJson(Map<String, dynamic>.from(e))).toList();
    });
    return HwProfile(traits: HwTraits.fromJson(Map<String, dynamic>.from(j['traits'] ?? {})), glyphs: g, glyphSlant: _d(j['glyphSlant']));
  }
  Map<String, dynamic> toJson() => {
        'traits': traits.toJson(),
        'glyphs': glyphs.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
        'glyphSlant': glyphSlant,
      };
  int get glyphCount => glyphs.values.where((v) => v.isNotEmpty).length;
}

class AiSettings {
  bool enabled;
  String provider, key, model, visionModel, baseUrl;
  AiSettings({this.enabled = false, this.provider = 'gemini', this.key = '', this.model = '', this.visionModel = '', this.baseUrl = ''});
  factory AiSettings.fromJson(Map<String, dynamic> j) => AiSettings(
      enabled: j['enabled'] == true, provider: j['provider'] ?? 'gemini', key: j['key'] ?? '', model: j['model'] ?? '', visionModel: j['visionModel'] ?? '', baseUrl: j['baseUrl'] ?? '');
  Map<String, dynamic> toJson() => {'enabled': enabled, 'provider': provider, 'key': key, 'model': model, 'visionModel': visionModel, 'baseUrl': baseUrl};
}

class SyncSettings {
  String provider, gistToken, gistId, davUrl, davUser, davPass, passphrase, lastRemoteHash, lastLocalHash, gdriveRefresh;
  bool encrypt, gdriveConnected;
  int lastSyncAt;
  SyncSettings({this.provider = 'none', this.gistToken = '', this.gistId = '', this.davUrl = '', this.davUser = '', this.davPass = '', this.passphrase = '', this.lastRemoteHash = '', this.lastLocalHash = '', this.encrypt = false, this.lastSyncAt = 0, this.gdriveRefresh = '', this.gdriveConnected = false});
  factory SyncSettings.fromJson(Map<String, dynamic> j) => SyncSettings(
        provider: j['provider'] ?? 'none',
        gistToken: j['gistToken'] ?? '',
        gistId: j['gistId'] ?? '',
        davUrl: j['davUrl'] ?? '',
        davUser: j['davUser'] ?? '',
        davPass: j['davPass'] ?? '',
        passphrase: j['passphrase'] ?? '',
        lastRemoteHash: j['lastRemoteHash'] ?? '',
        lastLocalHash: j['lastLocalHash'] ?? '',
        encrypt: j['encrypt'] == true,
        lastSyncAt: _i(j['lastSyncAt']),
        gdriveRefresh: j['gdriveRefresh'] ?? '',
        gdriveConnected: j['gdriveConnected'] == true,
      );
  Map<String, dynamic> toJson() => {
        'provider': provider, 'gistToken': gistToken, 'gistId': gistId, 'davUrl': davUrl, 'davUser': davUser, 'davPass': davPass,
        'passphrase': passphrase, 'lastRemoteHash': lastRemoteHash, 'lastLocalHash': lastLocalHash, 'encrypt': encrypt, 'lastSyncAt': lastSyncAt,
        'gdriveRefresh': gdriveRefresh, 'gdriveConnected': gdriveConnected,
      };
}

class Settings {
  String theme; // system | light | dark
  String editorMode; // edit | split | preview
  double fontSize;
  bool fingerDraw;
  String penButton; // stylus barrel button while held: eraser | hl | select | off
  String sort; // updated | created | title
  String noteFont; // default font of typed notes (fonts.dart)
  String appFont; // font of the app's own interface
  double lineHeight; // typed notes: 1.35 compact | 1.65 normal | 2.0 relaxed
  AiSettings ai;
  SyncSettings sync;
  Settings({this.theme = 'system', this.editorMode = 'split', this.fontSize = 16, this.fingerDraw = true, this.penButton = 'eraser', this.sort = 'updated', this.noteFont = 'sans', this.appFont = 'sans', this.lineHeight = 1.65, AiSettings? ai, SyncSettings? sync})
      : ai = ai ?? AiSettings(),
        sync = sync ?? SyncSettings();
  factory Settings.fromJson(Map<String, dynamic>? j) {
    j ??= {};
    return Settings(
      theme: j['theme'] ?? 'system',
      editorMode: j['editorMode'] ?? 'split',
      fontSize: _d(j['fontSize'], 16),
      fingerDraw: j['fingerDraw'] != false,
      penButton: j['penButton'] ?? 'eraser',
      sort: j['sort'] ?? 'updated',
      noteFont: j['noteFont'] ?? 'sans',
      appFont: j['appFont'] ?? 'sans',
      lineHeight: _d(j['lineHeight'], 1.65),
      ai: AiSettings.fromJson(Map<String, dynamic>.from(j['ai'] ?? {})),
      sync: SyncSettings.fromJson(Map<String, dynamic>.from(j['sync'] ?? {})),
    );
  }
  Map<String, dynamic> toJson() => {'theme': theme, 'editorMode': editorMode, 'fontSize': fontSize, 'fingerDraw': fingerDraw, 'penButton': penButton, 'sort': sort, 'noteFont': noteFont, 'appFont': appFont, 'lineHeight': lineHeight, 'ai': ai.toJson(), 'sync': sync.toJson()};
}

/// Image attachment referenced from markdown as `![alt](att:ID)`.
class Attachment {
  String id, name, type;
  int createdAt;
  List<int> bytes;
  Attachment({required this.id, required this.name, required this.type, required this.bytes, int? createdAt}) : createdAt = createdAt ?? nowMs();
}
