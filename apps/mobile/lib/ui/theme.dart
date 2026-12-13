import 'package:material_ui/material_ui.dart';

/// OffDoc's design tokens: Kindstride's Daylight language (paper, ink, Manrope, pill buttons,
/// soft grouped cards) with OffDoc's own ink: fountain-pen blue, and a highlighter kept for results.
/// Figma: "OffDoc · App design", page "Foundations & components".
class Brand {
  static const paper = Color(0xFFF6F3EE);
  static const surface = Color(0xFFFFFFFF);
  static const raised = Color(0xFFEFEAE2);
  static const ink = Color(0xFF1D2420);
  static const ink2 = Color(0xFF55605A);
  static const ink3 = Color(0xFF7C857F);
  static const line = Color(0xFFE2DCD2);
  static const pen = Color(0xFF1F4E8C);
  static const penSoft = Color(0xFFE3EBF6);
  static const marker = Color(0xFFF3D34A);
  static const ok = Color(0xFF2F7D4F);
  static const danger = Color(0xFFB83A30);
  static const noteTint = Color(0xFFFFF7D6);

  // Dark: the same roles at night.
  static const night = Color(0xFF111614);
  static const nightSurface = Color(0xFF1A201D);
  static const nightRaised = Color(0xFF242B28);
  static const nightLine = Color(0xFF2E3632);
  static const nightInk = Color(0xFFE8EEEA);
  static const nightInk2 = Color(0xFFA6B1AC);
  static const nightPen = Color(0xFF8DB4EA);
  static const nightPenSoft = Color(0xFF1C2A3E);

  // Kept for older call sites: one accent everywhere now.
  static const accent = pen;
  static const pdf = pen, word = pen, image = pen, scan = pen, notes = pen;
}

/// Colours for the current brightness.
class Tone {
  const Tone._(this.dark);
  final bool dark;
  static Tone of(BuildContext c) => Tone._(Theme.of(c).brightness == Brightness.dark);
  Color get paper => dark ? Brand.night : Brand.paper;
  Color get surface => dark ? Brand.nightSurface : Brand.surface;
  Color get raised => dark ? Brand.nightRaised : Brand.raised;
  Color get line => dark ? Brand.nightLine : Brand.line;
  Color get ink => dark ? Brand.nightInk : Brand.ink;
  Color get ink2 => dark ? Brand.nightInk2 : Brand.ink2;
  Color get ink3 => dark ? Brand.nightInk2.withValues(alpha: .75) : Brand.ink3;
  Color get pen => dark ? Brand.nightPen : Brand.pen;
  Color get penSoft => dark ? Brand.nightPenSoft : Brand.penSoft;
  Color get onPen => dark ? Brand.night : Brand.surface;
}

/// Manrope is a variable font: every weight needs its `wght` axis set.
TextStyle manrope(double size, int weight, {double height = 1.45, double tracking = 0, Color? color}) => TextStyle(
      fontFamily: 'Manrope',
      fontSize: size,
      height: height,
      fontWeight: FontWeight.values[(weight ~/ 100).clamp(1, 9) - 1],
      fontVariations: [FontVariation.weight(weight.toDouble())],
      fontFeatures: const [FontFeature.disable('calt')],
      letterSpacing: size * tracking / 100,
      color: color,
    );

/// The type roles from the Figma foundations.
class Txt {
  static TextStyle display(BuildContext c) => manrope(32, 800, height: 1.1, tracking: -4.5, color: Tone.of(c).ink);
  static TextStyle title(BuildContext c) => manrope(30, 800, height: 1.12, tracking: -4, color: Tone.of(c).ink);
  static TextStyle heading(BuildContext c) => manrope(18, 700, height: 1.3, color: Tone.of(c).ink);
  static TextStyle body(BuildContext c) => manrope(16, 400, height: 1.48, color: Tone.of(c).ink);
  static TextStyle bodyStrong(BuildContext c) => manrope(16, 600, height: 1.4, color: Tone.of(c).ink);
  static TextStyle lead(BuildContext c) => manrope(16, 400, height: 1.48, color: Tone.of(c).ink2);
  static TextStyle small(BuildContext c) => manrope(14, 400, height: 1.42, color: Tone.of(c).ink2);
  static TextStyle smallStrong(BuildContext c) => manrope(14, 600, height: 1.42, color: Tone.of(c).ink);
  static TextStyle caption(BuildContext c) => manrope(12, 500, height: 1.35, color: Tone.of(c).ink3);
  static TextStyle result(BuildContext c) => manrope(44, 800, height: 1.08, tracking: -4.5, color: Colors.white);
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final t = dark ? const Tone._(true) : const Tone._(false);
  final scheme = ColorScheme(
    brightness: b,
    primary: t.pen,
    onPrimary: t.onPen,
    primaryContainer: t.penSoft,
    onPrimaryContainer: t.pen,
    secondary: t.pen,
    onSecondary: t.onPen,
    error: Brand.danger,
    onError: Colors.white,
    surface: t.paper,
    onSurface: t.ink,
    onSurfaceVariant: t.ink2,
    surfaceContainerLowest: t.surface,
    surfaceContainerLow: t.surface,
    surfaceContainer: t.raised,
    surfaceContainerHigh: t.raised,
    surfaceContainerHighest: t.raised,
    outline: t.line,
    outlineVariant: t.line,
  );
  TextStyle m(double s, int w, [double h = 1.45]) => manrope(s, w, height: h, color: t.ink);
  final text = TextTheme(
    displaySmall: m(32, 800, 1.1),
    headlineMedium: manrope(32, 800, height: 1.1, tracking: -4.5, color: t.ink),
    headlineSmall: manrope(26, 800, height: 1.18, tracking: -2, color: t.ink),
    titleLarge: manrope(20, 700, height: 1.3, color: t.ink),
    titleMedium: m(16, 600, 1.4),
    titleSmall: m(15, 600, 1.4),
    bodyLarge: m(16, 400, 1.48),
    bodyMedium: m(15, 400, 1.48),
    bodySmall: manrope(13, 400, height: 1.42, color: t.ink2),
    labelLarge: m(16, 600, 1.2),
    labelMedium: manrope(13, 600, height: 1.3, color: t.ink2),
    labelSmall: manrope(12, 500, height: 1.3, color: t.ink3),
  );
  const pill = StadiumBorder();
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    fontFamily: 'Manrope',
    textTheme: text,
    scaffoldBackgroundColor: t.paper,
    splashFactory: InkSparkle.constantTurbulenceSeedSplashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: t.paper,
      foregroundColor: t.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: manrope(17, 700, color: t.ink),
    ),
    cardTheme: CardThemeData(
      color: t.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: pill,
        backgroundColor: t.pen,
        foregroundColor: t.onPen,
        disabledBackgroundColor: t.raised,
        disabledForegroundColor: t.ink3,
        textStyle: manrope(16, 600, height: 1.2),
        padding: const EdgeInsets.symmetric(horizontal: 24),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 52),
        shape: pill,
        foregroundColor: t.ink,
        backgroundColor: t.surface,
        side: BorderSide(color: t.line),
        textStyle: manrope(16, 600, height: 1.2),
        padding: const EdgeInsets.symmetric(horizontal: 22),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: t.pen, textStyle: manrope(15, 600, height: 1.2), minimumSize: const Size(0, 44)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.surface,
      hintStyle: manrope(16, 400, color: t.ink3),
      labelStyle: manrope(15, 500, color: t.ink2),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: t.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: t.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: t.pen, width: 1.6)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide(color: t.line),
      backgroundColor: t.surface,
      selectedColor: t.penSoft,
      labelStyle: manrope(14, 600, color: t.ink),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      showCheckmark: false,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.onPen : t.ink3),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.pen : t.raised),
      trackOutlineColor: WidgetStatePropertyAll(t.line),
    ),
    sliderTheme: SliderThemeData(activeTrackColor: t.pen, thumbColor: t.pen, inactiveTrackColor: t.raised, trackHeight: 4),
    listTileTheme: ListTileThemeData(titleTextStyle: manrope(16, 600, color: t.ink), subtitleTextStyle: manrope(14, 400, color: t.ink2), iconColor: t.ink2),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.paper,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: t.line,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
    ),
    dialogTheme: DialogThemeData(backgroundColor: t.paper, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)), titleTextStyle: manrope(20, 800, color: t.ink)),
    popupMenuTheme: PopupMenuThemeData(color: t.surface, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)), textStyle: manrope(15, 500, color: t.ink)),
    dividerTheme: DividerThemeData(color: t.line, space: 1, thickness: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: t.ink,
      contentTextStyle: manrope(15, 500, color: t.paper),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: t.pen, linearTrackColor: t.raised),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: t.pen, foregroundColor: t.onPen, shape: const StadiumBorder()),
  );
}

/// Each tool family's colour: a deep ink for the icon on a soft tint of the same hue.
/// Muted on purpose, so they sit on paper like coloured pencils, not stickers.
class Hue {
  const Hue(this.ink, this.tint);
  final Color ink, tint;

  static const _light = {
    'PDF': Hue(Color(0xFFB23A2E), Color(0xFFFBE6E2)),
    'Edit & sign': Hue(Color(0xFF1F4E8C), Color(0xFFE2EBF8)),
    'Convert': Hue(Color(0xFF0E6F64), Color(0xFFDBF0EA)),
    'Images': Hue(Color(0xFF6844AD), Color(0xFFEDE6FA)),
    'Photo edit': Hue(Color(0xFFAE560A), Color(0xFFFCEAD6)),
    'Scan & text': Hue(Color(0xFF2A7646), Color(0xFFE0F2E5)),
  };
  static const _dark = {
    'PDF': Hue(Color(0xFFF2A398), Color(0xFF4A2724)),
    'Edit & sign': Hue(Color(0xFF9CC0F2), Color(0xFF1F3350)),
    'Convert': Hue(Color(0xFF86D6C7), Color(0xFF173D38)),
    'Images': Hue(Color(0xFFC6B0F2), Color(0xFF342950)),
    'Photo edit': Hue(Color(0xFFF2B983), Color(0xFF4A3220)),
    'Scan & text': Hue(Color(0xFF94D6A9), Color(0xFF1C3D28)),
  };

  /// The family's colour, or the pen blue for anything without a family.
  static Hue of(BuildContext context, String? family) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return (dark ? _dark : _light)[family] ?? (dark ? _dark : _light)['Edit & sign']!;
  }
}
