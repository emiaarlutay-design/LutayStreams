import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// Two hand-built, strictly monochrome themes. The app always runs the dark
/// (Obsidian) theme; [light] is kept only as a palette definition.
abstract final class AppTheme {
  static final ThemeData dark = _build(
    brightness: Brightness.dark,
    background: AppColors.obsidianBackground,
    surface: AppColors.obsidianSurface,
    elevated: AppColors.obsidianElevated,
    border: AppColors.obsidianBorder,
    text: AppColors.obsidianText,
    muted: AppColors.obsidianMuted,
  );

  static final ThemeData light = _build(
    brightness: Brightness.light,
    background: AppColors.pearlBackground,
    surface: AppColors.pearlSurface,
    elevated: AppColors.pearlElevated,
    border: AppColors.pearlBorder,
    text: AppColors.pearlText,
    muted: AppColors.pearlMuted,
  );

  static ThemeData _build({
    required Brightness brightness,
    required Color background,
    required Color surface,
    required Color elevated,
    required Color border,
    required Color text,
    required Color muted,
  }) {
    final base = ColorScheme.fromSeed(
      seedColor: const Color(0xFF808080),
      brightness: brightness,
    );
    final scheme = base.copyWith(
      primary: text,
      onPrimary: background,
      primaryContainer: elevated,
      onPrimaryContainer: text,
      secondary: muted,
      onSecondary: background,
      secondaryContainer: surface,
      onSecondaryContainer: text,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: muted,
      outline: border,
      outlineVariant: border,
      error: AppColors.danger,
      onError: background,
      inverseSurface: brightness == Brightness.dark ? text : background,
      onInverseSurface: brightness == Brightness.dark ? background : text,
      inversePrimary: muted,
    );

    final textTheme = Typography.material2021().black.apply(
      bodyColor: text,
      displayColor: text,
      decorationColor: text,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      canvasColor: background,
      visualDensity: VisualDensity.compact,
      textTheme: textTheme,
      // The stock 12% focus fill is invisible on the dark palette at TV
      // distance; lift it app-wide. Surfaces that need to distinguish
      // focus from selected state additionally draw their own border
      // (see TvFocusable).
      focusColor: Colors.white.withValues(alpha: 0.38),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
        ),
        iconTheme: IconThemeData(color: text),
      ),
      iconTheme: IconThemeData(color: text, size: 22),
      // No elevation shadows: every Card (grid tiles, detail cards) would
      // otherwise rasterise a blurred shadow layer — pure cost on TV GPUs,
      // invisible on this dark theme anyway.
      cardTheme: const CardThemeData(elevation: 0),
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
      chipTheme: ChipThemeData(
        backgroundColor: elevated,
        selectedColor: text,
        secondarySelectedColor: elevated,
        disabledColor: surface,
        brightness: brightness,
        labelStyle: TextStyle(color: text, fontSize: 12),
        secondaryLabelStyle: TextStyle(
          color: background,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        indicatorColor: elevated,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? text : muted,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 11,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            color: states.contains(WidgetState.selected) ? text : muted,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: text,
          foregroundColor: background,
          disabledBackgroundColor: border,
          disabledForegroundColor: muted,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: text,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: elevated,
        hintStyle: TextStyle(color: muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: text, width: 1.5),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: text,
        linearTrackColor: border,
        circularTrackColor: border,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: text,
        inactiveTrackColor: border,
        thumbColor: text,
        overlayColor: text.withValues(alpha: 0.12),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        textStyle: TextStyle(color: text, fontSize: 12),
      ),
      splashFactory: InkRipple.splashFactory,
    );
  }

  /// A focus outline that is visible in both themes and on Siri Remote / D-pad.
  static BoxDecoration focusDecoration(ThemeData theme, {double radius = 18}) =>
      BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: theme.colorScheme.onSurface, width: 2.5),
      );

  static const double cardRadius = 18;
  static const double sectionSpacing = 28;
  static const double cardSpacing = 14;
  static const double pagePadding = 20;
  static const double tvPagePadding = 48;
  static const double tvFocusScale = 1.06;

  /// System-safe family: no network font dependency, works on TVs too.
  static const String fontFamily = 'Roboto';
}
