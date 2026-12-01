import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

/// BeamX's look: calm neutral surfaces, one accent colour, glass panels
/// over a soft moving background (see widgets/liquid.dart).
class AppTheme {
  AppTheme._();

  /// Accent colours, named in Settings. Picked to look like real materials
  /// rather than a neon gradient.
  static const accents = <Color>[
    Color(0xFF2F74E0), // tide (blue)
    Color(0xFF0E8C7E), // lagoon (teal)
    Color(0xFF5A8A32), // moss
    Color(0xFFD9822B), // amber
    Color(0xFFD9534F), // coral
    Color(0xFF5F6B78), // graphite
  ];

  static Color accent(int index) =>
      accents[index.clamp(0, accents.length - 1).toInt()];

  /// The plain colour under everything, shown where the moving background
  /// isn't (pushed pages, the Solid style).
  /// Midnight uses pure black, which also saves power on OLED screens.
  static Color base(Brightness b, {bool midnight = false}) => midnight
      ? Colors.black
      : b == Brightness.dark
      ? const Color(0xFF0C0E11)
      : const Color(0xFFEDEFF3);

  static final _cache = <(int, Brightness, bool), ThemeData>{};

  /// Same as [build], but reuses the result. Building a new ThemeData on
  /// every settings change made MaterialApp re-run its theme animation,
  /// which is what made switching options feel slow.
  static ThemeData of(
    Color seed,
    Brightness brightness, {
    bool midnight = false,
  }) => _cache.putIfAbsent((
    seed.toARGB32(),
    brightness,
    midnight,
  ), () => build(seed, brightness, midnight: midnight));

  static ThemeData build(
    Color seed,
    Brightness requested, {
    bool midnight = false,
  }) {
    // Midnight is always dark.
    final brightness = midnight ? Brightness.dark : requested;
    final dark = brightness == Brightness.dark;
    // Neutral surfaces: the accent shows in buttons and highlights, not as
    // a tint over every surface.
    final scheme =
        ColorScheme.fromSeed(
          seedColor: seed,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        ).copyWith(
          surface: midnight
              ? const Color(0xFF07080A)
              : dark
              ? const Color(0xFF14171B)
              : const Color(0xFFF8F9FB),
          surfaceContainerLowest: midnight
              ? Colors.black
              : dark
              ? const Color(0xFF0F1215)
              : Colors.white,
          surfaceContainerLow: midnight
              ? const Color(0xFF0E1013)
              : dark
              ? const Color(0xFF181B20)
              : const Color(0xFFF3F4F7),
          surfaceContainer: midnight
              ? const Color(0xFF14161A)
              : dark
              ? const Color(0xFF1D2026)
              : const Color(0xFFECEEF2),
          surfaceContainerHigh: dark
              ? const Color(0xFF23272E)
              : const Color(0xFFE5E8ED),
          surfaceContainerHighest: dark
              ? const Color(0xFF2A2F37)
              : const Color(0xFFDEE2E8),
          onSurface: dark ? const Color(0xFFE8EAED) : const Color(0xFF15181C),
          onSurfaceVariant: dark
              ? const Color(0xFFA3A9B2)
              : const Color(0xFF5A616B),
          outline: dark ? const Color(0xFF4A505A) : const Color(0xFFB9BFC8),
          outlineVariant: dark
              ? const Color(0xFF30353D)
              : const Color(0xFFD7DBE1),
        );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
      visualDensity: VisualDensity.adaptivePlatformDensity,
    );
    // Tighter, quieter headings: weight from size, not from w800.
    final text = base.textTheme.copyWith(
      headlineLarge: base.textTheme.headlineLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
      ),
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
      ),
      headlineSmall: base.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
      ),
    );
    final capsule = const StadiumBorder();
    final glassFill = dark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.white.withValues(alpha: 0.65);

    return base.copyWith(
      textTheme: text,
      scaffoldBackgroundColor: AppTheme.base(brightness, midnight: midnight),
      splashFactory: InkSparkle.splashFactory,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: capsule,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: capsule,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: capsule),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: capsule,
        side: BorderSide(color: scheme.outlineVariant),
        backgroundColor: glassFill,
        selectedColor: scheme.primary.withValues(alpha: dark ? 0.32 : 0.18),
        showCheckmark: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: glassFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? Colors.white
              : (dark ? const Color(0xFFB9BFC8) : Colors.white),
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        iconColor: scheme.onSurfaceVariant,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface.withValues(alpha: 0.96),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface.withValues(alpha: 0.97),
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: dark
            ? const Color(0xFFE8EAED)
            : const Color(0xFF1D2026),
        contentTextStyle: TextStyle(
          color: dark ? const Color(0xFF15181C) : Colors.white,
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: dark ? const Color(0xFFE8EAED) : const Color(0xFF1D2026),
          borderRadius: BorderRadius.circular(10),
        ),
        textStyle: TextStyle(
          color: dark ? const Color(0xFF15181C) : Colors.white,
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
