import 'package:flutter/material.dart';

import 'layout_tokens.dart';

@immutable
class AppThemeColors extends ThemeExtension<AppThemeColors> {
  const AppThemeColors({
    required this.primaryPanel,
    required this.softSurface,
    required this.softPanel,
  });

  final Color primaryPanel;
  final Color softSurface;
  final Color softPanel;

  @override
  AppThemeColors copyWith({
    Color? primaryPanel,
    Color? softSurface,
    Color? softPanel,
  }) {
    return AppThemeColors(
      primaryPanel: primaryPanel ?? this.primaryPanel,
      softSurface: softSurface ?? this.softSurface,
      softPanel: softPanel ?? this.softPanel,
    );
  }

  @override
  AppThemeColors lerp(ThemeExtension<AppThemeColors>? other, double t) {
    if (other is! AppThemeColors) {
      return this;
    }
    return AppThemeColors(
      primaryPanel:
          Color.lerp(primaryPanel, other.primaryPanel, t) ?? primaryPanel,
      softSurface: Color.lerp(softSurface, other.softSurface, t) ?? softSurface,
      softPanel: Color.lerp(softPanel, other.softPanel, t) ?? softPanel,
    );
  }
}

class AppTheme {
  static const Color stoneColor = Color(0xFFB4B4AC);
  static const Color sageColor = Color(0xFF869C8A);
  static const Color clayColor = Color(0xFFAE9887);
  static const Color slateColor = Color(0xFF566B74);

  static const Color primaryColor = slateColor;
  static const Color secondaryColor = sageColor;
  static const Color tertiaryColor = clayColor;
  static const Color backgroundColor = Color(0xFFEDE7DE);
  static const Color surfaceColor = Color(0xFFF7F2EA);
  static const Color errorColor = Color(0xFF7D6658);
  static const Color highlightColor = clayColor;
  static const Color successColor = sageColor;
  static const Color infoColor = slateColor;
  static const Color softBorderColor = Color(0xFFD4CEC4);
  static const Color surfaceTint = Color(0xFFF0EBE3);

  static const Color primaryPanelColor = slateColor;
  static const Color accentPanelColor = sageColor;
  static const Color softSurfaceColor = Color(0xFFF0E9E0);
  static const Color softPanelColor = Color(0xFFE3DBD0);

  static const Color darkPrimaryColor = Color(0xFF95A9B1);
  static const Color darkSecondaryColor = Color(0xFFA6B8A5);
  static const Color darkTertiaryColor = Color(0xFFD0BCAD);
  static const Color darkBackgroundColor = Color(0xFF161C1F);
  static const Color darkSurfaceColor = Color(0xFF20292C);
  static const Color darkSoftBorderColor = Color(0xFF415056);
  static const Color darkSurfaceTint = Color(0xFF232B2F);
  static const Color darkPrimaryPanelColor = Color(0xFF1F282C);
  static const Color darkAccentPanelColor = Color(0xFF607468);
  static const Color darkSoftSurfaceColor = Color(0xFF273135);
  static const Color darkSoftPanelColor = Color(0xFF2E393D);

  static const AppThemeColors _lightThemeColors = AppThemeColors(
    primaryPanel: primaryPanelColor,
    softSurface: softSurfaceColor,
    softPanel: softPanelColor,
  );
  static const AppThemeColors _darkThemeColors = AppThemeColors(
    primaryPanel: darkPrimaryPanelColor,
    softSurface: darkSoftSurfaceColor,
    softPanel: darkSoftPanelColor,
  );

  static final ThemeData _lightTheme = _buildTheme(
    brightness: Brightness.light,
  );
  static final ThemeData _darkTheme = _buildTheme(brightness: Brightness.dark);

  static ThemeData get lightTheme => _lightTheme;
  static ThemeData get darkTheme => _darkTheme;

  static Color tint(Color color, double amount) =>
      Color.alphaBlend(Colors.white.withValues(alpha: amount), color);

  static Color shade(Color color, double amount) =>
      Color.alphaBlend(Colors.black.withValues(alpha: amount), color);

  static List<Color> paletteSequence(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return [
        darkPrimaryColor,
        darkSecondaryColor,
        darkTertiaryColor,
        tint(stoneColor, 0.18),
        tint(darkPrimaryColor, 0.12),
        tint(darkSecondaryColor, 0.1),
        tint(darkTertiaryColor, 0.08),
        tint(stoneColor, 0.28),
      ];
    }
    return [
      primaryColor,
      secondaryColor,
      tertiaryColor,
      shade(stoneColor, 0.18),
      tint(primaryColor, 0.38),
      tint(secondaryColor, 0.32),
      tint(tertiaryColor, 0.28),
      shade(clayColor, 0.12),
    ];
  }

  static AppThemeColors colorsFor(BuildContext context) {
    return Theme.of(context).extension<AppThemeColors>() ??
        colorsForBrightness(Theme.of(context).brightness);
  }

  static AppThemeColors colorsForBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? _darkThemeColors : _lightThemeColors;

  static Color primaryPanelColorFor(BuildContext context) =>
      colorsFor(context).primaryPanel;

  static Color primaryPanelColorForBrightness(Brightness brightness) =>
      colorsForBrightness(brightness).primaryPanel;

  static Color softSurfaceColorForBrightness(Brightness brightness) =>
      colorsForBrightness(brightness).softSurface;

  static Color softPanelColorForBrightness(Brightness brightness) =>
      colorsForBrightness(brightness).softPanel;

  static ThemeData _buildTheme({required Brightness brightness}) {
    final isDark = brightness == Brightness.dark;
    final themeColors = colorsForBrightness(brightness);
    final schemePrimary = isDark ? darkPrimaryColor : primaryColor;
    final schemeSecondary = isDark ? darkSecondaryColor : secondaryColor;
    final schemeTertiary = isDark ? darkTertiaryColor : tertiaryColor;
    final schemeSurface = isDark ? darkSurfaceColor : surfaceColor;
    final scaffoldBackground = isDark ? darkBackgroundColor : backgroundColor;
    final onPrimary = isDark
        ? const Color(0xFF162024)
        : const Color(0xFFF9F6F0);
    final onSecondary = isDark
        ? const Color(0xFF16201B)
        : const Color(0xFFF8F6F1);
    final onTertiary = isDark
        ? const Color(0xFF241C19)
        : const Color(0xFFF9F5EF);
    final onSurface = isDark
        ? const Color(0xFFF2EEE7)
        : const Color(0xFF283036);
    final onSurfaceVariant = isDark
        ? const Color(0xFFC8C2B8)
        : const Color(0xFF66685F);
    final primaryContainer = isDark
        ? shade(darkPrimaryColor, 0.46)
        : tint(primaryColor, 0.72);
    final secondaryContainer = isDark
        ? shade(darkSecondaryColor, 0.48)
        : tint(secondaryColor, 0.7);
    final tertiaryContainer = isDark
        ? shade(darkTertiaryColor, 0.5)
        : tint(tertiaryColor, 0.68);
    final onPrimaryContainer = isDark
        ? const Color(0xFFF2EEE7)
        : shade(primaryColor, 0.32);
    final onSecondaryContainer = isDark
        ? const Color(0xFFF2EEE7)
        : shade(secondaryColor, 0.36);
    final onTertiaryContainer = isDark
        ? const Color(0xFFF2EEE7)
        : shade(tertiaryColor, 0.42);
    final surfaceContainerLowest = isDark
        ? shade(darkSoftSurfaceColor, 0.12)
        : tint(surfaceColor, 0.22);
    final surfaceContainerLow = isDark
        ? darkSoftSurfaceColor
        : softSurfaceColor;
    final surfaceContainer = isDark
        ? tint(darkSoftSurfaceColor, 0.06)
        : tint(softSurfaceColor, 0.14);
    final surfaceContainerHigh = isDark
        ? tint(darkSoftPanelColor, 0.04)
        : tint(softPanelColor, 0.12);
    final surfaceContainerHighest = isDark
        ? darkSoftPanelColor
        : softPanelColor;
    final outlineVariant = isDark ? darkSoftBorderColor : softBorderColor;
    final appBarForeground = isDark ? onSurface : primaryColor;
    final headlineColor = isDark ? onSurface : primaryColor;
    final titleColor = isDark ? onSurface : primaryColor;
    final bodyLargeColor = isDark
        ? const Color(0xFFE0D9CF)
        : const Color(0xFF4D5459);
    final bodyMediumColor = isDark
        ? const Color(0xFFCFC7BC)
        : const Color(0xFF5E635D);
    final bodySmallColor = isDark
        ? const Color(0xFFB4ADA3)
        : const Color(0xFF75736B);
    final labelLargeColor = isDark ? onSurface : primaryColor;
    final labelMediumColor = isDark ? onSurfaceVariant : secondaryColor;

    final baseScheme = ColorScheme.fromSeed(
      seedColor: schemePrimary,
      brightness: brightness,
    );
    final colorScheme = baseScheme.copyWith(
      primary: schemePrimary,
      onPrimary: onPrimary,
      secondary: schemeSecondary,
      onSecondary: onSecondary,
      tertiary: schemeTertiary,
      onTertiary: onTertiary,
      surface: schemeSurface,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      secondaryContainer: secondaryContainer,
      onSecondaryContainer: onSecondaryContainer,
      tertiaryContainer: tertiaryContainer,
      onTertiaryContainer: onTertiaryContainer,
      surfaceContainerLowest: surfaceContainerLowest,
      surfaceContainerLow: surfaceContainerLow,
      surfaceContainer: surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh,
      surfaceContainerHighest: surfaceContainerHighest,
      outlineVariant: outlineVariant,
      error: errorColor,
      onError: onPrimary,
      errorContainer: isDark ? shade(errorColor, 0.5) : tint(errorColor, 0.72),
      onErrorContainer: isDark
          ? const Color(0xFFF2EEE7)
          : shade(errorColor, 0.34),
      shadow: isDark
          ? Colors.black.withValues(alpha: 0.38)
          : primaryColor.withValues(alpha: 0.1),
      scrim: isDark
          ? Colors.black.withValues(alpha: 0.54)
          : primaryColor.withValues(alpha: 0.35),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'Roboto',
      colorScheme: colorScheme,
      extensions: <ThemeExtension<dynamic>>[themeColors],
      scaffoldBackgroundColor: scaffoldBackground,
      splashFactory: InkRipple.splashFactory,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      canvasColor: scaffoldBackground,
      dividerColor: colorScheme.outlineVariant.withValues(alpha: 0.8),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        },
      ),
      textTheme: TextTheme(
        displayLarge: TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w700,
          color: headlineColor,
          letterSpacing: -0.8,
        ),
        displayMedium: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: headlineColor,
          letterSpacing: -0.6,
        ),
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: headlineColor,
          letterSpacing: -0.4,
        ),
        headlineSmall: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: headlineColor,
          letterSpacing: -0.3,
        ),
        titleLarge: TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w700,
          color: titleColor,
          letterSpacing: -0.2,
        ),
        titleMedium: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: titleColor,
        ),
        titleSmall: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: titleColor,
        ),
        bodyLarge: TextStyle(
          fontSize: 15.5,
          color: bodyLargeColor,
          height: 1.42,
        ),
        bodyMedium: TextStyle(
          fontSize: 13.5,
          color: bodyMediumColor,
          height: 1.42,
        ),
        bodySmall: TextStyle(
          fontSize: 12.5,
          color: bodySmallColor,
          height: 1.35,
        ),
        labelLarge: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w700,
          color: labelLargeColor,
          letterSpacing: 0.1,
        ),
        labelMedium: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: labelMediumColor,
          letterSpacing: 0.15,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBackground,
        foregroundColor: appBarForeground,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        toolbarHeight: 62,
        iconTheme: IconThemeData(color: appBarForeground, size: 22),
        titleTextStyle: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          color: appBarForeground,
        ),
        actionsIconTheme: IconThemeData(color: appBarForeground, size: 22),
      ),
      cardTheme: CardThemeData(
        color: surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: colorScheme.shadow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppLayoutTokens.sectionRadius),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.72),
            width: 1,
          ),
        ),
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          disabledBackgroundColor: colorScheme.surfaceContainerHighest,
          disabledForegroundColor: colorScheme.onSurfaceVariant.withValues(
            alpha: 0.6,
          ),
          elevation: 0,
          minimumSize: const Size(88, AppLayoutTokens.buttonHeight),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppLayoutTokens.buttonRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
          surfaceTintColor: Colors.transparent,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          disabledBackgroundColor: colorScheme.surfaceContainerHighest,
          disabledForegroundColor: colorScheme.onSurfaceVariant.withValues(
            alpha: 0.6,
          ),
          elevation: 0,
          minimumSize: const Size(88, AppLayoutTokens.buttonHeight),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppLayoutTokens.buttonRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
          surfaceTintColor: Colors.transparent,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.primary,
          disabledForegroundColor: colorScheme.onSurfaceVariant.withValues(
            alpha: 0.55,
          ),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.95),
            width: 1.2,
          ),
          minimumSize: const Size(88, AppLayoutTokens.buttonHeight),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppLayoutTokens.buttonRadius),
          ),
          backgroundColor: colorScheme.surfaceContainerLow.withValues(
            alpha: isDark ? 0.86 : 0.94,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colorScheme.primary,
          minimumSize: const Size(72, AppLayoutTokens.compactButtonHeight),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: colorScheme.primary,
          backgroundColor: colorScheme.surfaceContainerLow,
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.72),
          ),
          padding: const EdgeInsets.all(9),
          minimumSize: const Size(
            AppLayoutTokens.compactIconButtonSize,
            AppLayoutTokens.compactIconButtonSize,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerLow,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.95),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: colorScheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: colorScheme.error, width: 1.8),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        labelStyle: TextStyle(color: colorScheme.onSurfaceVariant),
        hintStyle: TextStyle(
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
        ),
        prefixIconColor: colorScheme.onSurfaceVariant,
        suffixIconColor: colorScheme.onSurfaceVariant,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        selectedColor: colorScheme.primary.withValues(alpha: 0.16),
        secondarySelectedColor: colorScheme.secondary.withValues(alpha: 0.16),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppLayoutTokens.chipRadius),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
        labelStyle: TextStyle(
          color: isDark ? colorScheme.onSurface : colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
        secondaryLabelStyle: TextStyle(
          color: isDark ? colorScheme.onSurface : colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearMinHeight: 8,
        borderRadius: BorderRadius.circular(999),
        circularTrackColor: colorScheme.surfaceContainerHighest,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: surfaceContainerLow,
        selectedItemColor: colorScheme.onSurface,
        unselectedItemColor: colorScheme.onSurfaceVariant,
        showSelectedLabels: true,
        showUnselectedLabels: true,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        selectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
        unselectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.w500,
          fontSize: 12,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surfaceContainerLow,
        indicatorColor: colorScheme.primaryContainer,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected
                ? colorScheme.onSurface
                : colorScheme.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData?>((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 22,
            color: selected
                ? colorScheme.onSurface
                : colorScheme.onSurfaceVariant,
          );
        }),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppLayoutTokens.dialogRadius),
        ),
        backgroundColor: surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: titleColor,
        ),
        contentTextStyle: TextStyle(
          fontSize: 13.5,
          height: 1.4,
          color: bodyMediumColor,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfaceContainerLow,
        modalBackgroundColor: surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppLayoutTokens.dialogRadius),
          ),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.white;
          }
          return colorScheme.onSurfaceVariant.withValues(alpha: 0.9);
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return colorScheme.primary.withValues(alpha: 0.48);
          }
          return colorScheme.surfaceContainerHighest;
        }),
        trackOutlineColor: WidgetStatePropertyAll(
          colorScheme.outlineVariant.withValues(alpha: 0.9),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colorScheme.primary.withValues(alpha: 0.16);
            }
            return colorScheme.surface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colorScheme.primary;
            }
            return colorScheme.onSurfaceVariant;
          }),
          side: WidgetStatePropertyAll(
            BorderSide(color: colorScheme.outlineVariant),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colorScheme.primary,
        contentTextStyle: TextStyle(color: colorScheme.onPrimary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.all(16),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colorScheme.primary,
        selectionColor: colorScheme.primary.withValues(alpha: 0.22),
        selectionHandleColor: colorScheme.primary,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colorScheme.primary,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titleTextStyle: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 15,
          color: titleColor,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant.withValues(alpha: 0.9),
        thickness: 1,
        space: 1,
      ),
    );
  }
}
