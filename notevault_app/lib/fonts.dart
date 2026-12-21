import 'package:material_ui/material_ui.dart';

/// Fonts offered for typed text (notes, canvas text boxes, the app itself):
/// id → label. Sans/Serif/Mono are the device's own fonts; the two
/// handwriting fonts ship with the app.
const noteFonts = <String, String>{
  'sans': 'Sans',
  'serif': 'Serif',
  'mono': 'Mono',
  'hand': 'My handwriting',
  'caveat': 'Casual hand',
};

String? fontFamilyOf(String? f) => switch (f) {
      'serif' => 'serif',
      'mono' => 'monospace',
      'hand' => 'MyHandwritingScript',
      'caveat' => 'Caveat',
      _ => 'Roboto', // named, so notes keep Sans even when the app font is changed
    };

List<String> fontFallbackOf(String? f) => switch (f) {
      'serif' => const ['Noto Serif', 'Georgia', 'Times New Roman', 'DejaVu Serif'],
      'mono' => const ['Menlo', 'Consolas', 'Courier New', 'DejaVu Sans Mono'],
      'hand' => const ['Caveat'],
      _ => const ['Segoe UI', 'Noto Sans', 'Ubuntu', 'DejaVu Sans', 'Helvetica Neue', 'Arial'],
    };

/// The handwriting fonts draw small for their point size: this evens them out
/// so every font looks about as big as Sans at the same setting.
double fontScaleOf(String? f) => switch (f) {
      'hand' => 1.5,
      'caveat' => 1.25,
      _ => 1.0,
    };

/// Base style for a font id; [size] is the "Sans-equivalent" size.
TextStyle fontStyleOf(String? f, {double? size, double? height, Color? color}) => TextStyle(
      fontFamily: fontFamilyOf(f),
      fontFamilyFallback: fontFallbackOf(f),
      fontSize: size == null ? null : size * fontScaleOf(f),
      height: height,
      color: color,
    );

/// A font menu item: the font's name, shown in that font.
Widget fontLabel(String id, {double size = 15}) => Text(noteFonts[id] ?? id, style: fontStyleOf(id, size: size));
