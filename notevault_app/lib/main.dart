import 'package:material_ui/material_ui.dart';

import 'fonts.dart';
import 'state.dart';
import 'storage/store.dart';
import 'ui/common.dart';
import 'ui/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState(createStore());
  runApp(NoteVaultApp(state: state));
  await state.init();
}

class NoteVaultApp extends StatelessWidget {
  final AppState state;
  const NoteVaultApp({super.key, required this.state});

  static const seed = Color(0xFF4F6BED);

  ThemeData _theme(Brightness b, String appFont) {
    final dark = b == Brightness.dark;
    final cs = ColorScheme.fromSeed(seedColor: seed, brightness: b).copyWith(
      primary: dark ? const Color(0xFF8197FF) : seed,
      onPrimary: dark ? const Color(0xFF0D0F1A) : Colors.white,
      surface: dark ? const Color(0xFF1D1E22) : Colors.white,
      onSurface: dark ? const Color(0xFFE7E7EA) : const Color(0xFF1D1D1F),
      surfaceContainerLowest: dark ? const Color(0xFF131417) : const Color(0xFFF0EFEB),
      surfaceContainerLow: dark ? const Color(0xFF17181B) : const Color(0xFFF7F7F5),
      outlineVariant: dark ? const Color(0xFF2B2C31) : const Color(0xFFE4E2DD),
    );
    final custom = appFont != 'sans';
    final t = ThemeData(
      colorScheme: cs,
      brightness: b,
      fontFamily: custom ? fontFamilyOf(appFont) : null,
      fontFamilyFallback: custom ? fontFallbackOf(appFont) : null,
      scaffoldBackgroundColor: cs.surface,
      dividerColor: cs.outlineVariant,
      dividerTheme: DividerThemeData(color: cs.outlineVariant, thickness: 1, space: 1),
      visualDensity: VisualDensity.standard,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: cs.surfaceContainerLow,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cs.outlineVariant)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cs.outlineVariant)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cs.primary, width: 1.5)),
      ),
      dialogTheme: DialogThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
    );
    final k = fontScaleOf(appFont);
    return k == 1 ? t : t.copyWith(textTheme: t.textTheme.apply(fontSizeFactor: k), primaryTextTheme: t.primaryTextTheme.apply(fontSizeFactor: k));
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => MaterialApp(
          title: 'NoteVault',
          debugShowCheckedModeBanner: false,
          theme: _theme(Brightness.light, state.settings.appFont),
          darkTheme: _theme(Brightness.dark, state.settings.appFont),
          themeMode: switch (state.settings.theme) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system },
          home: state.loaded ? const Shell() : const Scaffold(body: Center(child: CircularProgressIndicator())),
        ),
      ),
    );
  }
}
