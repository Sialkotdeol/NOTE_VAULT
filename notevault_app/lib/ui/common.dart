import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../state.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);
  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

bool get isApple => defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS;
String get modKey => isApple ? '⌘' : 'Ctrl';

String fmtDate(int ms, {bool long = false}) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms), n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final time = '${two(d.hour)}:${two(d.minute)}';
  const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final sameDay = d.year == n.year && d.month == n.month && d.day == n.day;
  if (!long && sameDay) return time;
  final y = n.subtract(const Duration(days: 1));
  if (!long && d.year == y.year && d.month == y.month && d.day == y.day) return 'Yesterday';
  final date = '${mo[d.month - 1]} ${d.day}${d.year != n.year || long ? ', ${d.year}' : ''}';
  return long ? '$date $time' : date;
}

void toast(BuildContext context, String msg, {bool error = false, int ms = 2600}) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    content: Text(msg),
    duration: Duration(milliseconds: ms),
    backgroundColor: error ? const Color(0xFFB23B3B) : null,
    width: MediaQuery.sizeOf(context).width > 600 ? 420 : null,
  ));
}

Future<bool> confirmDialog(BuildContext context, String title, String body, String ok, {bool danger = true}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r == true;
}

Future<String?> textDialog(BuildContext context, String title, String label, {String value = '', String ok = 'OK', String? hint, bool obscure = false}) {
  final ctl = TextEditingController(text: value);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: ctl, autofocus: true, obscureText: obscure, decoration: InputDecoration(labelText: label), onSubmitted: (v) => Navigator.pop(c, v)),
          if (hint != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(hint, style: Theme.of(c).textTheme.bodySmall)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: Text(ok)),
      ],
    ),
  );
}

Future<String?> passwordDialog(BuildContext context, String title, {bool confirm = false}) {
  final a = TextEditingController(), b = TextEditingController();
  String? err;
  return showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      void ok() {
        if (a.text.isEmpty) return set(() => err = 'Enter a password');
        if (confirm && a.text.length < 6) return set(() => err = 'Use at least 6 characters');
        if (confirm && a.text != b.text) return set(() => err = 'Passwords do not match');
        Navigator.pop(c, a.text);
      }

      return AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: a, obscureText: true, autofocus: true, decoration: const InputDecoration(labelText: 'Password'), onSubmitted: (_) => ok()),
            if (confirm) ...[
              const SizedBox(height: 10),
              TextField(controller: b, obscureText: true, decoration: const InputDecoration(labelText: 'Repeat password'), onSubmitted: (_) => ok()),
              const SizedBox(height: 8),
              Text('There is no way to recover a forgotten password. AES-256-GCM, key from PBKDF2-SHA256 (310k iterations).', style: Theme.of(c).textTheme.bodySmall),
            ],
            if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: TextStyle(color: Theme.of(c).colorScheme.error))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: ok, child: const Text('OK')),
        ],
      );
    }),
  );
}

Future<String?> choiceDialog(BuildContext context, String title, String body, List<(String, String)> choices) {
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: 440, child: Text(body, style: const TextStyle(height: 1.5))),
      actions: [
        for (var i = 0; i < choices.length; i++)
          i == choices.length - 1
              ? FilledButton(onPressed: () => Navigator.pop(c, choices[i].$2), child: Text(choices[i].$1))
              : TextButton(onPressed: () => Navigator.pop(c, choices[i].$2), child: Text(choices[i].$1)),
      ],
    ),
  );
}

String safeName(String s) {
  final t = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ').trim();
  final n = t.isEmpty ? 'untitled' : t;
  return n.length > 80 ? n.substring(0, 80) : n;
}

/// Save bytes through the platform "save as" dialog (download on web).
const _files = MethodChannel('notevault/files');

/// Android: saved straight into the Download folder (no picker; the "Save to"
/// picker silently did nothing on some tablets), then a message box says
/// where it went and offers the Share screen too. iOS: Share screen.
/// Desktop and web: save dialog / download.
Future<bool> _share(BuildContext context, String name, Uint8List bytes, String mime) async {
  try {
    final box = context.findRenderObject() as RenderBox?;
    final r = await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, mimeType: mime, name: name)],
      fileNameOverrides: [name],
      subject: name,
      sharePositionOrigin: box != null && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null,
    ));
    return r.status != ShareResultStatus.unavailable;
  } catch (e) {
    if (context.mounted) toast(context, 'Could not share: $e', error: true);
    return false;
  }
}

Future<bool> saveBytes(BuildContext context, String name, Uint8List bytes, String mime) async {
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  if (android) {
    String? where;
    String? err;
    try {
      where = await _files.invokeMethod<String>('saveToDownloads', {'name': name, 'mime': mime, 'bytes': bytes});
    } catch (e) {
      err = '$e';
    }
    if (!context.mounted) return where != null;
    final share = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(where != null ? 'Saved' : 'Could not save to Downloads'),
        content: Text(where != null
            ? 'Saved to your Download folder as:\n$where\n\nOpen the Files app → Downloads to find it, or share it now.'
            : 'Use Share to send it to Drive, Gmail or Nearby Share instead.${err != null ? '\n\n($err)' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Share…')),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('OK')),
        ],
      ),
    );
    if (share == true && context.mounted) return await _share(context, name, bytes, mime) || where != null;
    return where != null;
  }
  if (ios) return _share(context, name, bytes, mime);
  try {
    final r = await FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime, dialogTitle: 'Save $name');
    if (r == null && !kIsWeb) return false;
    if (context.mounted) toast(context, 'Saved $name');
    return true;
  } catch (e) {
    if (context.mounted) toast(context, 'Could not save: $e', error: true);
    return false;
  }
}

class PickedFile {
  final String name;
  final Uint8List bytes;
  PickedFile(this.name, this.bytes);
}

Future<List<PickedFile>> pickFiles({List<String>? extensions, bool image = false, bool multiple = false}) async {
  final res = await FilePicker.pickFiles(type: image ? FileType.image : (extensions != null ? FileType.custom : FileType.any), allowedExtensions: image ? null : extensions);
  final out = <PickedFile>[];
  for (final f in multiple ? res : res.take(1)) {
    out.add(PickedFile(f.name, await f.readAsBytes()));
  }
  return out;
}

Future<void> openLink(BuildContext context, String url) async {
  final u = Uri.tryParse(url);
  if (u == null || !(u.scheme == 'http' || u.scheme == 'https' || u.scheme == 'mailto')) return;
  if (!await launchUrl(u, mode: LaunchMode.externalApplication) && context.mounted) toast(context, 'Could not open link', error: true);
}

/// Small rounded icon button used across toolbars.
class TB extends StatelessWidget {
  final IconData icon;
  final String tip;
  final VoidCallback? onTap;
  final bool on;
  final double size;
  const TB(this.icon, this.tip, this.onTap, {super.key, this.on = false, this.size = 19});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: on ? cs.primary.withValues(alpha: .14) : null, borderRadius: BorderRadius.circular(8)),
          child: Icon(icon, size: size, color: onTap == null ? cs.onSurface.withValues(alpha: .3) : (on ? cs.primary : cs.onSurface.withValues(alpha: .7))),
        ),
      ),
    );
  }
}

class Hint extends StatelessWidget {
  final String text;
  const Hint(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Text(text, style: TextStyle(fontSize: 12.5, height: 1.45, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .55)));
}

class Section extends StatelessWidget {
  final String title;
  final IconData? icon;
  final List<Widget> children;
  final Widget? trailing;
  const Section(this.title, this.children, {super.key, this.icon, this.trailing});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (icon != null) ...[Icon(icon, size: 18, color: cs.primary), const SizedBox(width: 8)],
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5))),
          ?trailing,
        ]),
        const SizedBox(height: 10),
        ...children.expand((w) => [w, const SizedBox(height: 10)]).take(children.length * 2 - 1),
      ]),
    );
  }
}
