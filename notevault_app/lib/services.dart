// Crypto, AI client, offline note generator, photo analysis, PDF export.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'handwriting.dart';
import 'models.dart';

// ================================================================ crypto
/// Same envelope as the web app: PBKDF2-SHA256 (310k) → AES-256-GCM.
/// `ct` = ciphertext‖tag (WebCrypto layout), base64.
class Vault {
  static const iterations = 310000;

  static Future<SecretKey> _key(String pass, List<int> salt, int iter) =>
      Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iter, bits: 256).deriveKeyFromPassword(password: pass, nonce: salt);

  static Future<String> encrypt(String plain, String pass) async {
    final rnd = Random.secure();
    final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
    final iv = List<int>.generate(12, (_) => rnd.nextInt(256));
    final box = await AesGcm.with256bits().encrypt(utf8.encode(plain), secretKey: await _key(pass, salt, iterations), nonce: iv);
    return jsonEncode({
      'app': 'NoteVault', 'format': 'nvault', 'v': 1, 'kdf': 'PBKDF2-SHA256', 'iter': iterations, 'cipher': 'AES-256-GCM',
      'salt': base64Encode(salt), 'iv': base64Encode(iv), 'ct': base64Encode([...box.cipherText, ...box.mac.bytes]),
    });
  }

  static Future<String> decrypt(Map<String, dynamic> env, String pass) async {
    try {
      final ct = base64Decode(env['ct']);
      final box = SecretBox(ct.sublist(0, ct.length - 16), nonce: base64Decode(env['iv']), mac: Mac(ct.sublist(ct.length - 16)));
      final pt = await AesGcm.with256bits().decrypt(box, secretKey: await _key(pass, base64Decode(env['salt']), (env['iter'] as num?)?.toInt() ?? iterations));
      return utf8.decode(pt);
    } catch (_) {
      throw Exception('Wrong password or corrupted file');
    }
  }
}

Future<String> sha256Hex(String s) async {
  final h = await Sha256().hash(utf8.encode(s));
  return h.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

// ================================================================ AI
const aiDefaults = {
  'gemini': ('gemini-2.5-flash', 'gemini-2.5-flash'),
  'groq': ('llama-3.3-70b-versatile', 'meta-llama/llama-4-scout-17b-16e-instruct'),
  'openai': ('gpt-4o-mini', 'gpt-4o-mini'),
};

class AiClient {
  final AiSettings s;
  AiClient(this.s);
  bool get ready => s.enabled && s.key.isNotEmpty;
  String model(bool vision) {
    final d = aiDefaults[s.provider] ?? aiDefaults['openai']!;
    final m = vision ? s.visionModel : s.model;
    return m.trim().isNotEmpty ? m.trim() : (vision ? d.$2 : d.$1);
  }

  Future<String> call({String system = '', required String prompt, Uint8List? image, String mime = 'image/png', bool force = false}) async {
    if (!force && !s.enabled) throw Exception('AI is off — enable it in Settings');
    if (s.key.isEmpty) throw Exception('Add an API key in Settings');
    try {
      if (s.provider == 'gemini') {
        final parts = <Map<String, dynamic>>[
          {'text': prompt},
          if (image != null) {'inline_data': {'mime_type': mime, 'data': base64Encode(image)}},
        ];
        final r = await http
            .post(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(model(image != null))}:generateContent'),
                headers: {'Content-Type': 'application/json', 'x-goog-api-key': s.key},
                body: jsonEncode({
                  'contents': [{'role': 'user', 'parts': parts}],
                  if (system.isNotEmpty) 'systemInstruction': {'parts': [{'text': system}]},
                  'generationConfig': {'temperature': 0.6},
                }))
            .timeout(const Duration(seconds: 60));
        final j = _json(r.body);
        if (r.statusCode >= 300) throw Exception(j['error']?['message'] ?? 'HTTP ${r.statusCode}');
        return ((j['candidates']?[0]?['content']?['parts'] as List?) ?? []).map((p) => p['text'] ?? '').join().trim();
      }
      final base = s.provider == 'groq' ? 'https://api.groq.com/openai/v1' : (s.baseUrl.isEmpty ? 'https://api.openai.com/v1' : s.baseUrl).replaceAll(RegExp(r'/+$'), '');
      final content = image == null
          ? prompt
          : [
              {'type': 'text', 'text': prompt},
              {'type': 'image_url', 'image_url': {'url': 'data:$mime;base64,${base64Encode(image)}'}},
            ];
      final r = await http
          .post(Uri.parse('$base/chat/completions'),
              headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer ${s.key}'},
              body: jsonEncode({
                'model': model(image != null),
                'temperature': 0.6,
                'messages': [if (system.isNotEmpty) {'role': 'system', 'content': system}, {'role': 'user', 'content': content}],
              }))
          .timeout(const Duration(seconds: 60));
      final j = _json(r.body);
      if (r.statusCode >= 300) throw Exception(j['error']?['message'] ?? 'HTTP ${r.statusCode}');
      return ((j['choices']?[0]?['message']?['content']) ?? '').toString().trim();
    } on TimeoutException {
      throw Exception('AI request timed out');
    }
  }

  static Map<String, dynamic> _json(String b) {
    try {
      final v = jsonDecode(b);
      return v is Map<String, dynamic> ? v : {};
    } catch (_) {
      return {};
    }
  }
}

String stripFences(String t) => t.trim().replaceFirst(RegExp(r'^```(?:markdown|md)?\s*\n', caseSensitive: false), '').replaceFirst(RegExp(r'\n```\s*$'), '').trim();

String tidyOffline(String t) {
  var s = t.replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(RegExp(r' ?\n ?'), '\n').replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m[1]!);
  s = s.replaceAllMapped(RegExp(r'''([,.;:!?])(?=[^\s\d.,!?)"'])'''), (m) => '${m[1]} ');
  s = s.replaceAllMapped(RegExp(r'(^|[.!?]\s+|\n)(\p{Ll})', unicode: true), (m) => '${m[1]}${m[2]!.toUpperCase()}');
  s = s.replaceAll(RegExp(r'\bi\b'), 'I').replaceAllMapped(RegExp(r"\bi'(m|ve|ll|d)\b", caseSensitive: false), (m) => "I'${m[1]}");
  return s.trim();
}

// ================================================================ Prompt → Note
class GeneratedNote {
  final String title, content, source;
  final List<String> tags;
  GeneratedNote(this.title, this.content, this.tags, this.source);
}

class _Arch {
  final String id, label, tag;
  final List<String> keys;
  final String Function(String topic) body;
  const _Arch(this.id, this.label, this.tag, this.keys, this.body);
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
String titleCase(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim().split(' ').map(_cap).join(' ');

String _longDate() {
  const wd = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  const mo = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  final d = DateTime.now();
  return '${wd[d.weekday - 1]}, ${mo[d.month - 1]} ${d.day}, ${d.year}';
}

String _monthYear() {
  const mo = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  final d = DateTime.now();
  return '${mo[d.month - 1]} ${d.year}';
}

final _archetypes = <_Arch>[
  _Arch('buildlog', 'Build Log', 'buildlog', ['build', 'log', 'compile', 'deploy', 'ci', 'pipeline', 'release', 'devlog', 'changelog', 'debug', 'server', 'firmware', 'printer', 'pc build'],
      (t) => '| Field | Value |\n| --- | --- |\n| Date | ${todayISO()} |\n| Project | $t |\n| Version / branch |  |\n| Status | 🟡 In progress |\n\n## Goal\n- \n\n## Timeline\n| Time | Action | Result |\n| --- | --- | --- |\n|  |  |  |\n\n## Errors & fixes\n- **Error:** \n  - **Fix:** \n\n## Notes\n- \n\n## Next steps\n- [ ] '),
  _Arch('study', 'Study Notes', 'study', ['study', 'lecture', 'exam', 'learn', 'course', 'class', 'revision', 'revise', 'chapter', 'lesson', 'module', 'homework', 'textbook', 'flashcard', 'test', 'quiz', 'university', 'school'],
      (t) => '**Subject:** $t  \n**Date:** ${todayISO()}  \n**Source:** \n\n## Key concepts\n- \n\n## Notes\n- \n\n## Questions / cues\n- ❓ \n\n## Examples\n1. \n\n## Flashcards\n- **Q:** \n  **A:** \n\n## Summary (in my own words)\n\n\n## Review\n- [ ] Re-read within 24h\n- [ ] Self-test in 3 days\n- [ ] Review in a week'),
  _Arch('poetry', 'Rough Draft', 'writing', ['poem', 'poetry', 'lyrics', 'lyric', 'verse', 'song', 'haiku', 'rough', 'creative', 'story', 'draft', 'prose', 'rap', 'stanza'],
      (t) => '*${t.isNotEmpty ? 'on $t' : 'untitled'} — ${todayISO()}*\n\n## Spark\n> what started this\n\n## Lines\n\n\n\n\n## Images & words\n- \n\n## Fragments / maybes\n- \n\n## Form\n- Mood: \n- Rhythm: '),
  _Arch('ideas', 'Ideas', 'ideas', ['idea', 'ideas', 'brainstorm', 'inspiration', 'concept', 'thoughts', 'mind', 'shower'],
      (t) => '## The idea\n${_cap(t)}\n\n## Why it matters\n- \n\n## Variations\n1. \n2. \n3. \n\n## Open questions\n- \n\n## Next tiny step\n- [ ] '),
  _Arch('meeting', 'Meeting Notes', 'meeting', ['meeting', 'standup', 'stand-up', 'sync', '1:1', 'one-on-one', 'call', 'interview', 'retro', 'retrospective', 'agenda', 'minutes'],
      (t) => '**Date:** ${todayISO()}  \n**Attendees:** \n\n## Agenda\n1. \n\n## Discussion\n- \n\n## Decisions\n- \n\n## Action items\n- [ ] @owner — task — due '),
  _Arch('journal', 'Journal', 'journal', ['journal', 'diary', 'gratitude', 'mood', 'reflection', 'reflect', 'today', 'morning pages', 'feelings', 'evening'],
      (t) => '*${_longDate()}*\n\n**Mood:** ☐ 😞 ☐ 😐 ☐ 🙂 ☐ 😄\n\n## Grateful for\n1. \n2. \n3. \n\n## What happened\n\n\n## What I learned\n- \n\n## Tomorrow\n- [ ] '),
  _Arch('recipe', 'Recipe', 'recipe', ['recipe', 'cook', 'cooking', 'bake', 'baking', 'ingredients', 'meal', 'dish', 'food'],
      (t) => '**Serves:**  · **Prep:**  · **Cook:** \n\n## Ingredients\n- [ ] \n\n## Method\n1. \n\n## Notes & tweaks\n- '),
  _Arch('workout', 'Workout Log', 'fitness', ['workout', 'gym', 'exercise', 'training', 'fitness', 'run', 'running', 'lift', 'lifting', 'reps', 'cardio', 'yoga'],
      (t) => '**Date:** ${todayISO()} · **Duration:** · **Energy:** /10\n\n## Warm-up\n- \n\n## Exercises\n| Exercise | Sets | Reps | Weight | Notes |\n| --- | --- | --- | --- | --- |\n|  |  |  |  |  |\n\n## Cool-down\n- \n\n## How it felt\n- '),
  _Arch('travel', 'Trip Plan', 'travel', ['travel', 'trip', 'itinerary', 'vacation', 'holiday', 'packing', 'flight', 'hotel'],
      (t) => '**Dates:** · **Budget:** \n\n## Itinerary\n| Day | Plan | Bookings |\n| --- | --- | --- |\n| 1 |  |  |\n\n## Packing\n- [ ] Passport / ID\n- [ ] Chargers\n- [ ] \n\n## Places to see\n- \n\n## Bookings & confirmations\n- '),
  _Arch('project', 'Project Plan', 'project', ['project', 'spec', 'plan', 'roadmap', 'feature', 'prd', 'requirements', 'proposal', 'startup', 'app', 'launch', 'okr', 'goals'],
      (t) => '**Owner:**  · **Status:** Draft · **Updated:** ${todayISO()}\n\n## Goal\n${t.isNotEmpty ? 'Build $t.' : ''}\n\n## Scope\n- **In:** \n- **Out:** \n\n## Requirements\n- [ ] \n\n## Milestones\n| Milestone | Target date | Status |\n| --- | --- | --- |\n|  |  |  |\n\n## Risks\n- \n\n## Open questions\n- '),
  _Arch('reading', 'Reading Notes', 'reading', ['book', 'reading', 'read', 'article', 'paper', 'podcast', 'summary', 'review', 'notes on'],
      (t) => '**Author:**  · **Started:** ${todayISO()} · **Rating:** ☆☆☆☆☆\n\n## Big ideas\n1. \n\n## Quotes\n> \n\n## My thoughts\n- \n\n## Apply it\n- [ ] '),
  _Arch('bug', 'Bug Report', 'bug', ['bug', 'issue', 'crash', 'error', 'broken', 'regression', 'incident', 'postmortem'],
      (t) => '**Severity:**  · **Environment:**  · **Found:** ${todayISO()}\n\n## Summary\n\n\n## Steps to reproduce\n1. \n\n## Expected\n\n\n## Actual\n\n\n## Logs\n```\n\n```\n\n## Fix / workaround\n- [ ] '),
  _Arch('budget', 'Budget', 'finance', ['budget', 'expense', 'expenses', 'spending', 'money', 'finance', 'savings', 'bills', 'invoice'],
      (t) => '**Period:** ${_monthYear()}\n\n## Income\n| Source | Amount |\n| --- | --- |\n|  |  |\n\n## Expenses\n| Date | Item | Category | Amount |\n| --- | --- | --- | --- |\n|  |  |  |  |\n\n## Savings goals\n- [ ] '),
  _Arch('habit', 'Habit Tracker', 'habits', ['habit', 'habits', 'tracker', 'streak', 'routine'],
      (t) => '**Week of:** ${todayISO()}\n\n| Habit | Mon | Tue | Wed | Thu | Fri | Sat | Sun |\n| --- | --- | --- | --- | --- | --- | --- | --- |\n|  | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |\n\n## Reflection\n- '),
  _Arch('todo', 'To-Do', 'todo', ['todo', 'to-do', 'to do', 'tasks', 'task', 'checklist', 'errands', 'shopping', 'groceries', 'list'],
      (t) => '## Must do\n- [ ] \n\n## Should do\n- [ ] \n\n## Could do\n- [ ] \n\n## Done\n'),
  _Arch('research', 'Research', 'research', ['research', 'experiment', 'hypothesis', 'lab', 'investigation', 'analysis', 'compare', 'comparison'],
      (t) => '## Question\n\n\n## Hypothesis\n\n\n## Sources\n1. \n\n## Findings\n- \n\n## Comparison\n| Option | Pros | Cons |\n| --- | --- | --- |\n|  |  |  |\n\n## Conclusion\n'),
];

GeneratedNote generateOfflineNote(String prompt) {
  final p = prompt.trim();
  final sm = RegExp(r'\b(?:with|including|include|includes|containing|covering|sections?(?: for| on)?|track(?:ing)?|columns? for|fields? for|having|has)\b\s*:?\s+(.+)$', caseSensitive: false).firstMatch(p);
  var sections = <String>[];
  if (sm != null) {
    sections = sm
        .group(1)!
        .replaceFirst(RegExp(r'\.$'), '')
        .split(RegExp(r'\s*(?:,|;|\band\b|&|\+|/|\bplus\b)\s*', caseSensitive: false))
        .map((s) => s.replaceFirst(RegExp(r'^(a|an|the|some|my)\s+', caseSensitive: false), '').trim())
        .where((s) => s.length > 1 && s.length < 40)
        .take(10)
        .toList();
  }
  String norm(String t) => ' ${t.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}:\-\s]', unicode: true), ' ')} ';
  final mainTxt = norm(sm != null ? p.substring(0, sm.start) : p), secTxt = norm(sm?.group(1) ?? '');
  bool hits(String txt, String k) => txt.contains(' $k ') || txt.contains(' ${k}s ');
  _Arch? best;
  double bestScore = 0;
  for (final a in _archetypes) {
    double s = 0;
    for (final k in a.keys) {
      final w = k.length > 4 ? 2.0 : 1.5;
      if (hits(mainTxt, k)) {
        s += w;
      } else if (hits(secTxt, k)) {
        s += w * .3;
      }
    }
    if (s > bestScore) {
      bestScore = s;
      best = a;
    }
  }
  if (bestScore < 1) best = null;
  final rest = sm != null ? p.substring(0, sm.start) : p;
  var topic = '';
  final tm = RegExp(r'\b(?:for|about|on|of|regarding)\s+(?:my\s+|the\s+|a\s+|an\s+)?(.+)$', caseSensitive: false).firstMatch(rest);
  if (tm != null) topic = tm.group(1)!.replaceFirst(RegExp(r'[.!?]+$'), '').trim();
  if (topic.isEmpty) {
    topic = rest
        .replaceFirst(RegExp(r'^(please\s+)?(make|create|build|give|generate|write|set up|start|i need|i want|need)\s+(me\s+)?(a|an|some)?\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'\b(note|notes|template|page|doc|document)\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
  if (best != null) {
    topic = topic.replaceAll(RegExp('\\b(${best.keys.map(RegExp.escape).join('|')})s?\\b', caseSensitive: false), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  }
  if (topic.length > 60) topic = topic.substring(0, 60);
  var body = best != null ? best.body(topic) : (sections.isNotEmpty ? '' : '## Overview\n- \n\n## Details\n- \n\n## Next steps\n- [ ] ');
  final existing = RegExp(r'^## (.+)$', multiLine: true).allMatches(body).map((m) => m.group(1)!.toLowerCase()).toList();
  final extra = sections.where((s) => !existing.any((e) => e.contains(s.toLowerCase()) || s.toLowerCase().contains(e))).toList();
  String block(String s) {
    final l = s.toLowerCase(), t = titleCase(s);
    if (RegExp(r'(time|timing|duration|date|schedule|log|cost|price|score|metric|stat|reading|measurement|result|version)s?\b').hasMatch(l)) return '## $t\n| $t | Value | Notes |\n| --- | --- | --- |\n|  |  |  |';
    if (RegExp(r'(todo|to-do|task|action|next|step|checklist|goal|fix|follow)').hasMatch(l)) return '## $t\n- [ ] ';
    if (RegExp(r'(question|faq|doubt)').hasMatch(l)) return '## $t\n- ❓ ';
    if (RegExp(r'(code|snippet|command|config|log output|stack)').hasMatch(l)) return '## $t\n```\n\n```';
    if (RegExp(r'(quote|line|verse|lyric|stanza)').hasMatch(l)) return '## $t\n> ';
    if (RegExp(r'(summary|reflection|thought|idea|overview|description|context)').hasMatch(l)) return '## $t\n\n';
    return '## $t\n- ';
  }

  if (extra.isNotEmpty) body = (best != null ? '$body\n\n' : '') + extra.map(block).join('\n\n');
  final title = (best?.label ?? 'Note') +
      (topic.isNotEmpty
          ? ' — ${titleCase(topic)}'
          : (best != null && ['buildlog', 'journal', 'workout', 'meeting'].contains(best.id) ? ' — ${todayISO()}' : ''));
  return GeneratedNote(title, '${body.trim()}\n', best != null ? [best.tag] : [], 'offline');
}

Future<GeneratedNote> generateNote(String prompt, AiClient? ai) async {
  if (ai != null && ai.ready) {
    final out = stripFences(await ai.call(
      system: 'You design the structure of a personal markdown note from a short description. Output ONLY the note in GitHub-flavoured Markdown, starting with a single "# Title" line. Use headings, tables, "- [ ]" checklists, and short placeholder prompts where the user will fill in content. Tailor sections precisely to the request; no generic filler, no commentary, no code fences around the whole note. Today is ${todayISO()}.',
      prompt: prompt,
    ));
    final m = RegExp(r'^#\s+(.+)\n?').firstMatch(out);
    return GeneratedNote(m != null ? m.group(1)!.trim() : generateOfflineNote(prompt).title, '${(m != null ? out.substring(m.end) : out).trim()}\n', [], 'ai');
  }
  return generateOfflineNote(prompt);
}

// ================================================================ photo analysis
class PhotoStyle {
  final String color;
  final double slant, width, spacing, wordSpacing, wobble, xh;
  final int lines;
  PhotoStyle(this.color, this.slant, this.width, this.spacing, this.wordSpacing, this.wobble, this.lines, this.xh);
}

/// Estimates handwriting traits from a photo: Otsu threshold, projection
/// profiles for lines/x-height/spacing, shear search for slant.
Future<PhotoStyle> analyseHandwritingPhoto(Uint8List bytes) async {
  final codec0 = await ui.instantiateImageCodec(bytes);
  final f0 = await codec0.getNextFrame();
  final sc = min(1.0, 1100 / max(f0.image.width, f0.image.height));
  final W = max(1, (f0.image.width * sc).round()), H = max(1, (f0.image.height * sc).round());
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: W, targetHeight: H);
  final img = (await codec.getNextFrame()).image;
  final d = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  final N = W * H;
  final L = Uint8List(N);
  for (var i = 0; i < N; i++) {
    L[i] = (d[i * 4] * 299 + d[i * 4 + 1] * 587 + d[i * 4 + 2] * 114) ~/ 1000;
  }
  const B = 32;
  final bw = (W / B).ceil(), bh = (H / B).ceil();
  final bmax = Uint8List(bw * bh);
  for (var y = 0; y < H; y++) {
    for (var x = 0; x < W; x++) {
      final k = (y ~/ B) * bw + (x ~/ B);
      if (L[y * W + x] > bmax[k]) bmax[k] = L[y * W + x];
    }
  }
  for (var y = 0; y < H; y++) {
    for (var x = 0; x < W; x++) {
      final m = max(40, bmax[(y ~/ B) * bw + (x ~/ B)]);
      L[y * W + x] = min(255, L[y * W + x] * 255 ~/ m);
    }
  }
  final hist = List<int>.filled(256, 0);
  for (var i = 0; i < N; i++) {
    hist[L[i]]++;
  }
  double sum = 0;
  for (var i = 0; i < 256; i++) {
    sum += i * hist[i];
  }
  double sB = 0, wB = 0, best = 0;
  var th = 128;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = N - wB;
    if (wF == 0) break;
    sB += t * hist[t];
    final mB = sB / wB, mF = (sum - sB) / wF;
    final v = wB * wF * (mB - mF) * (mB - mF);
    if (v > best) {
      best = v;
      th = t;
    }
  }
  th = min(th, 200);
  final ink = Uint8List(N);
  var inkN = 0, cN = 0;
  double rS = 0, gS = 0, bS = 0;
  for (var i = 0; i < N; i++) {
    if (L[i] < th) {
      ink[i] = 1;
      inkN++;
      if (L[i] < th * 0.7) {
        rS += d[i * 4];
        gS += d[i * 4 + 1];
        bS += d[i * 4 + 2];
        cN++;
      }
    }
  }
  if (inkN < 200) throw Exception('No handwriting detected');
  if (inkN > N * 0.45) throw Exception('Image too dark — use dark ink on light paper');
  String hx(double v) => v.round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  final color = cN > 0 ? '#${hx(rS / cN)}${hx(gS / cN)}${hx(bS / cN)}' : '#1b2a6b';
  int runs(bool horiz) {
    final r = <int>[];
    final A = horiz ? H : W, bn = horiz ? W : H;
    for (var a = 0; a < A; a += 2) {
      var run = 0;
      for (var b = 0; b < bn; b++) {
        final v = horiz ? ink[a * W + b] : ink[b * W + a];
        if (v == 1) {
          run++;
        } else if (run > 0) {
          r.add(run);
          run = 0;
        }
      }
    }
    r.sort();
    return r.isEmpty ? 2 : r[r.length >> 1];
  }

  final sw = min(runs(true), runs(false));
  final rows = List<double>.filled(H, 0);
  for (var y = 0; y < H; y++) {
    var s = 0;
    for (var x = 0; x < W; x++) {
      s += ink[y * W + x];
    }
    rows[y] = s.toDouble();
  }
  final rmax = rows.reduce(max);
  final lines = <(int, int)>[];
  var st = -1;
  for (var y = 0; y <= H; y++) {
    final on = y < H && rows[y] > rmax * 0.08;
    if (on && st < 0) st = y;
    if (!on && st >= 0) {
      if (y - st > 6) lines.add((st, y));
      st = -1;
    }
  }
  if (lines.isEmpty) throw Exception('No text lines found');
  final xhs = <double>[], letterGaps = <double>[], wordGaps = <double>[], wob = <double>[];
  for (final (a, b) in lines) {
    double lm = 0;
    for (var y = a; y < b; y++) {
      lm = max(lm, rows[y]);
    }
    var ca = -1, cb = -1;
    for (var y = a; y < b; y++) {
      if (rows[y] > lm * 0.45) {
        if (ca < 0) ca = y;
        cb = y;
      }
    }
    final xh = max(4, cb - ca + 1).toDouble();
    xhs.add(xh);
    final cols = Uint16List(W);
    for (var y = a; y < b; y++) {
      for (var x = 0; x < W; x++) {
        cols[x] += ink[y * W + x];
      }
    }
    var gap = 0;
    var seen = false;
    for (var x = 0; x < W; x++) {
      if (cols[x] > 0) {
        if (seen && gap > 0) (gap >= xh * 0.5 ? wordGaps : letterGaps).add(gap / xh);
        gap = 0;
        seen = true;
      } else if (seen) {
        gap++;
      }
    }
    final chunk = max(8, (xh * 2.5).round());
    final bases = <double>[];
    for (var x0 = 0; x0 < W; x0 += chunk) {
      final ys = <int>[];
      for (var y = a; y < b; y++) {
        for (var x = x0; x < min(W, x0 + chunk); x++) {
          if (ink[y * W + x] == 1) ys.add(y);
        }
      }
      if (ys.length > 10) {
        ys.sort();
        bases.add(ys[(ys.length * 0.8).floor()].toDouble());
      }
    }
    if (bases.length > 2) {
      final mean = bases.reduce((s, v) => s + v) / bases.length;
      final sd = sqrt(bases.map((v) => (v - mean) * (v - mean)).reduce((s, v) => s + v) / bases.length);
      wob.add(sd / xh);
    }
  }
  double med(List<double> a) {
    if (a.isEmpty) return 0;
    final s = [...a]..sort();
    return s[s.length >> 1];
  }

  final xh = med(xhs);
  final pts = <int>[];
  final stepN = max(1, inkN ~/ 60000);
  for (var i = 0, k = 0; i < N; i++) {
    if (ink[i] == 1 && (k++ % stepN == 0)) pts..add(i % W)..add(i ~/ W);
  }
  double bestA = 0, bestS = -1;
  for (var deg = -35.0; deg <= 35; deg += 1.5) {
    final t = tan(deg * pi / 180);
    final hcol = <int, int>{};
    for (var i = 0; i < pts.length; i += 2) {
      final x = (pts[i] + (pts[i + 1] - H / 2) * t).round();
      hcol[x] = (hcol[x] ?? 0) + 1;
    }
    double s = 0;
    for (final v in hcol.values) {
      s += v * v;
    }
    if (s > bestS) {
      bestS = s;
      bestA = deg;
    }
  }
  return PhotoStyle(
    color,
    bestA.clamp(-30, 30).toDouble(),
    (sw / xh * 22 * 0.9).clamp(0.8, 7).toDouble(),
    (med(letterGaps) * 0.6).clamp(-0.1, 0.8).toDouble(),
    (med(wordGaps) == 0 ? 0.75 : med(wordGaps)).clamp(0.35, 1.8).toDouble(),
    ((med(wob) == 0 ? 0.08 : med(wob)) * 3.5).clamp(0.05, 1.1).toDouble(),
    lines.length,
    xh,
  );
}

// ================================================================ export
Future<Uint8List> pageToPng(CanvasPage pg, HwEngine hw, double scale) async {
  final img = await renderPageImage(pg, hw, scale);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}


/// Just the drawings of a page (no text), cropped to what was drawn, on white.
Future<Uint8List?> drawingPng(CanvasPage pg, HwEngine hw, {double scale = 1.5}) async {
  if (pg.strokes.isEmpty) return null;
  double x0 = double.infinity, y0 = double.infinity, x1 = -double.infinity, y1 = -double.infinity;
  for (final k in pg.strokes) {
    final b = k.box;
    x0 = min(x0, b[0]);
    y0 = min(y0, b[1]);
    x1 = max(x1, b[2]);
    y1 = max(y1, b[3]);
  }
  final r = ui.Rect.fromLTRB(max(0, x0 - 16), max(0, y0 - 16), min(pageW, x1 + 16), min(pageH, y1 + 16));
  if (r.width < 2 || r.height < 2) return null;
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.scale(scale);
  c.translate(-r.left, -r.top);
  c.drawRect(r, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  paintPage(c, CanvasPage(bg: 'plain', strokes: pg.strokes), hw, background: false);
  final img = await rec.endRecording().toImage((r.width * scale).round(), (r.height * scale).round());
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<Uint8List> canvasToPdf(List<CanvasPage> pages, HwEngine hw) async {
  final doc = pw.Document();
  for (final pg in pages) {
    final png = await pageToPng(pg, hw, 1.6);
    doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero, build: (_) => pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.fill)));
  }
  return doc.save();
}
