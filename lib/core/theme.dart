// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socialmesh/core/logging.dart';
import 'package:socialmesh/core/theme.dart';
import 'package:socialmesh/services/accessibility_preferences_service.dart';

/// Available accent colors for the app
class AccentColors {
  static const magenta = Color(0xFFE91E8C);
  static const purple = Color(0xFF8B5CF6);
  static const indigo = Color(0xFF6366F1);
  static const blue = Color(0xFF4F6AF6);
  static const sky = Color(0xFF0EA5E9);
  static const cyan = Color(0xFF06B6D4);
  static const teal = Color(0xFF14B8A6);
  static const emerald = Color(0xFF10B981);
  static const green = Color(0xFF22C55E);
  static const lime = Color(0xFF84CC16);
  static const yellow = Color(0xFFEAB308);
  static const orange = Color(0xFFF97316);
  static const coral = Color(0xFFFF6B6B);
  static const red = Color(0xFFEF4444);
  static const pink = Color(0xFFEC4899);
  static const rose = Color(0xFFF43F5E);
  static const lavender = Color(0xFFA78BFA);
  static const slate = Color(0xFF64748B);

  // Gold gradient colors for premium features
  static const goldDarkYellow = Color(0xFFFFCC00);
  static const goldMetallic = Color(0xFFD4AF37);
  static const goldDarkGoldenrod = Color(0xFFB8860B);
  static const goldBrown = Color(0xFF996515);

  /// Gold gradient for premium buttons
  static const LinearGradient goldGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [goldDarkYellow, goldMetallic, goldDarkGoldenrod, goldBrown],
  );

  static const List<Color> all = [
    magenta,
    purple,
    indigo,
    blue,
    sky,
    cyan,
    teal,
    emerald,
    green,
    lime,
    orange,
    coral,
    red,
    pink,
    rose,
    lavender,
    slate,
    goldMetallic, // Special: requires Complete Pack
  ];

  static const List<String> names = [
    'Magenta',
    'Purple',
    'Indigo',
    'Blue',
    'Sky',
    'Cyan',
    'Teal',
    'Emerald',
    'Green',
    'Lime',
    'Orange',
    'Coral',
    'Red',
    'Pink',
    'Rose',
    'Lavender',
    'Slate',
    'Gold', // Special: requires Complete Pack
  ];

  /// Index of the special Gold color that requires Complete Pack
  static const int goldColorIndex = 17;

  /// Gradient colors for each accent (used for story rings, etc.)
  /// Each gradient has 3 colors that blend well with the base accent
  /// Indexed same as [all] list
  static const List<List<Color>> gradients = [
    // magenta (0xFFE91E8C)
    [
      Color(0xFFE91E8C),
      Color(0xFFEB3698),
      Color(0xFFED4DA4),
      Color(0xFFEF6AB2),
      Color(0xFFED4DA4),
      Color(0xFFEB3698),
      Color(0xFFE61687),
      Color(0xFFD4147C),
    ],

    // purple (0xFF8B5CF6)
    [
      Color(0xFF8B5CF6),
      Color(0xFF9C75F7),
      Color(0xFFAE8DF8),
      Color(0xFFC2AAF9),
      Color(0xFFAE8DF8),
      Color(0xFF9C75F7),
      Color(0xFF8452F6),
      Color(0xFF763FF5),
    ],

    // indigo (0xFF6366F1)
    [
      Color(0xFF6366F1),
      Color(0xFF7A7DF3),
      Color(0xFF9194F5),
      Color(0xFFACAEF7),
      Color(0xFF9194F5),
      Color(0xFF7A7DF3),
      Color(0xFF5558EF),
      Color(0xFF4447ED),
    ],

    // blue (0xFF4F6AF6)
    [
      Color(0xFF4F6AF6),
      Color(0xFF687FF7),
      Color(0xFF8094F8),
      Color(0xFF9EACF9),
      Color(0xFF8094F8),
      Color(0xFF687FF7),
      Color(0xFF4562F6),
      Color(0xFF3251F5),
    ],

    // sky (0xFF0EA5E9)
    [
      Color(0xFF0EA5E9),
      Color(0xFF22B4F0),
      Color(0xFF38C3F7),
      Color(0xFF52CFFB),
      Color(0xFF38C3F7),
      Color(0xFF22B4F0),
      Color(0xFF0C9AD9),
      Color(0xFF0A8AC5),
    ],

    // cyan (0xFF06B6D4)
    [
      Color(0xFF06B6D4),
      Color(0xFF07CBEC),
      Color(0xFF16D6F7),
      Color(0xFF34DBF7),
      Color(0xFF16D6F7),
      Color(0xFF07CBEC),
      Color(0xFF06AECA),
      Color(0xFF059DB7),
    ],

    // teal (0xFF14B8A6)
    [
      Color(0xFF14B8A6),
      Color(0xFF17CEBA),
      Color(0xFF1AE5CF),
      Color(0xFF36E7D4),
      Color(0xFF1AE5CF),
      Color(0xFF17CEBA),
      Color(0xFF13AF9E),
      Color(0xFF119D8D),
    ],

    // emerald (0xFF10B981)
    [
      Color(0xFF10B981),
      Color(0xFF14CC91),
      Color(0xFF1ADFA1),
      Color(0xFF38E5AF),
      Color(0xFF1ADFA1),
      Color(0xFF14CC91),
      Color(0xFF0EAE79),
      Color(0xFF0C9B6B),
    ],

    // green (0xFF22C55E)
    [
      Color(0xFF22C55E),
      Color(0xFF27D969),
      Color(0xFF3EDC78),
      Color(0xFF58E18A),
      Color(0xFF3EDC78),
      Color(0xFF27D969),
      Color(0xFF20BC5A),
      Color(0xFF1DAB51),
    ],

    // lime (0xFF84CC16)
    [
      Color(0xFF84CC16),
      Color(0xFF93E219),
      Color(0xFF9EE72E),
      Color(0xFFAAEA4A),
      Color(0xFF9EE72E),
      Color(0xFF93E219),
      Color(0xFF7EC315),
      Color(0xFF72B113),
    ],

    // orange (0xFFF97316)
    [
      Color(0xFFF97316),
      Color(0xFFF9822F),
      Color(0xFFF99149),
      Color(0xFFFAA367),
      Color(0xFFF99149),
      Color(0xFFF9822F),
      Color(0xFFF96D0C),
      Color(0xFFEB6406),
    ],

    // coral (0xFFFF6B6B)
    [
      Color(0xFFFF6B6B),
      Color(0xFFFF8080),
      Color(0xFFFF9595),
      Color(0xFFFFADAD),
      Color(0xFFFF9595),
      Color(0xFFFF8080),
      Color(0xFFFF5C5C),
      Color(0xFFFF4A4A),
    ],

    // red (0xFFEF4444)
    [
      Color(0xFFEF4444),
      Color(0xFFF15C5C),
      Color(0xFFF27474),
      Color(0xFFF49090),
      Color(0xFFF27474),
      Color(0xFFF15C5C),
      Color(0xFFEE3A3A),
      Color(0xFFED2727),
    ],

    // pink (0xFFEC4899)
    [
      Color(0xFFEC4899),
      Color(0xFFEE60A6),
      Color(0xFFF077B3),
      Color(0xFFF393C2),
      Color(0xFFF077B3),
      Color(0xFFEE60A6),
      Color(0xFFEB3F94),
      Color(0xFFE92C8A),
    ],

    // rose (0xFFF43F5E)
    [
      Color(0xFFF43F5E),
      Color(0xFFF55873),
      Color(0xFFF67087),
      Color(0xFFF78D9F),
      Color(0xFFF67087),
      Color(0xFFF55873),
      Color(0xFFF43556),
      Color(0xFFF32245),
    ],

    // lavender (0xFFA78BFA)
    [
      Color(0xFFA78BFA),
      Color(0xFFB59FFB),
      Color(0xFFC3B3FC),
      Color(0xFFD4CAFD),
      Color(0xFFC3B3FC),
      Color(0xFFB59FFB),
      Color(0xFF9D7FF9),
      Color(0xFF906FF8),
    ],

    // slate (0xFF64748B)
    [
      Color(0xFF64748B),
      Color(0xFF768599),
      Color(0xFF8896A7),
      Color(0xFF9DAAB8),
      Color(0xFF8896A7),
      Color(0xFF768599),
      Color(0xFF5A6A80),
      Color(0xFF4E5D72),
    ],

    // gold (Special: requires Complete Pack)
    [
      Color(0xFFD4AF37), // goldMetallic
      Color(0xFFE6C058),
      Color(0xFFF7D179),
      Color(0xFFFFCC00), // goldDarkYellow
      Color(0xFFF7D179),
      Color(0xFFE6C058),
      Color(0xFFB8860B), // goldDarkGoldenrod
      Color(0xFF996515), // goldBrown
    ],
  ];

  /// Get the gradient colors for a given accent color
  static List<Color> gradientFor(Color color) {
    final colorValue = color.toARGB32();
    for (int i = 0; i < all.length; i++) {
      if (all[i].toARGB32() == colorValue) {
        return gradients[i];
      }
    }
    // Default to magenta gradient (index 0)
    return gradients[0];
  }

  static String nameFor(Color color) {
    final colorValue = color.toARGB32();
    for (int i = 0; i < all.length; i++) {
      if (all[i].toARGB32() == colorValue) {
        return names[i];
      }
    }
    return 'Custom';
  }
}

/// Colors used for chart series, widget builder, and data visualization
class ChartColors {
  // Primary series colors - used for data series in charts
  static const blue = Color(0xFF4F6AF6);
  static const green = Color(0xFF4ADE80);
  static const yellow = Color(0xFFFBBF24);
  static const pink = Color(0xFFF472B6);
  static const purple = Color(0xFFA78BFA);
  static const cyan = Color(0xFF22D3EE);
  static const red = Color(0xFFFF6B6B);
  static const orange = Color(0xFFFF9F43);

  // Gradient colors for value-based coloring
  static const gradientGreen = Color(0xFF4CAF50);
  static const gradientRed = Color(0xFFFF5252);
  static const gradientOrange = Color(0xFFFF9800);
  static const gradientPurple = Color(0xFF9C27B0);

  // Threshold colors
  static const thresholdRed = Color(0xFFFF5252);
  static const thresholdYellow = Color(0xFFFBBF24);
  static const thresholdGreen = Color(0xFF4CAF50);
  static const thresholdBlue = Color(0xFF4F6AF6);
  static const thresholdPink = Color(0xFFE91E63);
  static const thresholdPurple = Color(0xFF9C27B0);

  // Category colors for binding categories
  static const categoryNode = Color(0xFF60A5FA);
  static const categoryDevice = Color(0xFFA78BFA);
  static const categoryNetwork = Color(0xFF4ADE80);
  static const categoryEnvironment = Color(0xFF22D3EE);
  static const categoryPower = Color(0xFFFBBF24);
  static const categoryAirQuality = Color(0xFF34D399);
  static const categoryGps = Color(0xFFF472B6);
  static const categoryMessaging = Color(0xFFFF6B6B);

  /// Default series colors for charts (ordered for visual distinction)
  static const List<Color> seriesColors = [
    blue,
    green,
    yellow,
    pink,
    purple,
    cyan,
    red,
    orange,
  ];

  /// Colors available in gradient picker
  static const List<Color> gradientPickerColors = [
    gradientGreen,
    yellow,
    gradientOrange,
    gradientRed,
    blue,
    gradientPurple,
  ];

  /// Colors available in threshold picker
  static const List<Color> thresholdPickerColors = [
    thresholdRed,
    thresholdYellow,
    thresholdGreen,
    thresholdBlue,
    thresholdPink,
    thresholdPurple,
  ];

  /// Get color for a series index (cycles through available colors)
  static Color forIndex(int index) => seriesColors[index % seriesColors.length];
}

/// App taglines shown on splash/connecting screens
const appTaglines = [
  'Off-grid communication.', // lint-allow: hardcoded-string
  'No towers. No subscriptions.', // lint-allow: hardcoded-string
  'Your voice. Your network.', // lint-allow: hardcoded-string
  'Device to device. Mile after mile.', // lint-allow: hardcoded-string
  'Build infrastructure together.', // lint-allow: hardcoded-string
];

/// Notifier for accent color - loads from SharedPreferences on startup
class AccentColorNotifier extends AsyncNotifier<Color> {
  /// Saved accent read before the first frame, used while [build] is still
  /// loading so the title screen does not flash the default accent.
  static Color? launchColor;

  /// Reads the saved accent ahead of `runApp`; see [launchColor].
  static Future<void> preloadLaunchColor() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedColorValue = prefs.getInt('accent_color');
      if (savedColorValue != null) launchColor = Color(savedColorValue);
    } catch (e) {
      AppLogging.settings('Failed to preload accent color: $e');
    }
  }

  @override
  Future<Color> build() async {
    try {
      // Load saved accent color from SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final savedColorValue = prefs.getInt('accent_color');
      if (savedColorValue != null) {
        return Color(savedColorValue);
      }
    } catch (e) {
      // If SharedPreferences fails, just use default color
      AppLogging.settings('Failed to load accent color from preferences: $e');
    }
    return AccentColors.magenta;
  }

  /// Set accent color and persist to SharedPreferences
  /// This ensures cloud-synced colors persist locally for next app start
  Future<void> setColor(Color color) async {
    state = AsyncData(color);
    // Save to SharedPreferences so it persists on restart
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('accent_color', color.toARGB32());
    } catch (e) {
      AppLogging.settings('Failed to save accent color to preferences: $e');
    }
  }
}

/// Provider for the current accent color
final accentColorProvider = AsyncNotifierProvider<AccentColorNotifier, Color>(
  AccentColorNotifier.new,
);

/// Notifier for theme mode (dark/light/system)
class ThemeModeNotifier extends Notifier<ThemeMode> {
  /// Saved theme mode read before the first frame, so a light theme user
  /// does not see the dark default on a cold start.
  static ThemeMode? launchMode;

  /// Reads the saved theme mode ahead of `runApp`; see [launchMode].
  static Future<void> preloadLaunchMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final index = prefs.getInt('theme_mode');
      if (index != null && index >= 0 && index < ThemeMode.values.length) {
        launchMode = ThemeMode.values[index];
      }
    } catch (e) {
      AppLogging.settings('Failed to preload theme mode: $e');
    }
  }

  @override
  ThemeMode build() => launchMode ?? ThemeMode.dark;

  void setThemeMode(ThemeMode mode) => state = mode;
}

/// Provider for the current theme mode
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class AppTheme {
  // -------------------------------------------------------
  // Spacing scale (use for EdgeInsets, SizedBox, gaps)
  // -------------------------------------------------------
  static const double spacing0 = 0;
  static const double spacing1 = 1;
  static const double spacing2 = 2;
  static const double spacing3 = 3;
  static const double spacing4 = 4;
  static const double spacing5 = 5;
  static const double spacing6 = 6;
  static const double spacing8 = 8;
  static const double spacing10 = 10;
  static const double spacing12 = 12;
  static const double spacing14 = 14;
  static const double spacing16 = 16;
  static const double spacing18 = 18;
  static const double spacing20 = 20;
  static const double spacing24 = 24;
  static const double spacing32 = 32;
  static const double spacing40 = 40;
  static const double spacing28 = 28;
  static const double spacing48 = 48;
  static const double spacing50 = 50;
  static const double spacing60 = 60;
  static const double spacing64 = 64;
  static const double spacing70 = 70;
  static const double spacing80 = 80;
  static const double spacing100 = 100;
  static const double spacing200 = 200;

  // -------------------------------------------------------
  // Border-radius scale (use for BorderRadius / Radius)
  // -------------------------------------------------------
  static const double radius0 = 0;
  static const double radius1 = 1;
  static const double radius2 = 2;
  static const double radius3 = 3;
  static const double radius4 = 4;
  static const double radius5 = 5;
  static const double radius6 = 6;
  static const double radius8 = 8;
  static const double radius9 = 9;
  static const double radius10 = 10;
  static const double radius11 = 11;
  static const double radius12 = 12;
  static const double radius14 = 14;
  static const double radius15 = 15;
  static const double radius16 = 16;
  static const double radius18 = 18;
  static const double radius19 = 19;
  static const double radius20 = 20;
  static const double radius24 = 24;
  static const double radius28 = 28;
  static const double radius30 = 30;

  // -------------------------------------------------------
  // Jumbomoji font sizes (emoji-only chat bodies)
  // -------------------------------------------------------
  // Emoji-only messages render larger than emoji-with-text, shrinking toward
  // the regular body size as the count grows (1 biggest → baseline at 4+),
  // matching common messengers. See chatBubbleFontSize in chat_bubble_text.dart.
  static const double fontSizeEmoji1 = 34; // single emoji
  static const double fontSizeEmoji2 = 28; // two emoji
  static const double fontSizeEmoji3 = 22; // three emoji

  // -------------------------------------------------------
  // Scroll bars
  // -------------------------------------------------------
  // Shared by GlassScaffold's scroll bar and PositionedListScrollbar so every
  // draggable bar has the same look and timing. The fade delay is long
  // enough to reach for the thumb after a fling.
  static const double scrollbarThickness = 4;
  static const double scrollbarMinThumbLength = 48;
  static const double scrollbarMargin = 2;
  static const Duration scrollbarTimeToFade = Duration(milliseconds: 1200);
  static const Duration scrollbarFadeDuration = Duration(milliseconds: 300);

  // Font families
  //
  // `fontFamily` resolves the user's font-mode accessibility preference at
  // access time so every explicit reference tracks the setting instead of
  // pinning the branded font. The MaterialApp rebuilds the whole widget tree
  // when the preference changes (main.dart watches
  // accessibilityPreferencesProvider), which re-evaluates the getter and
  // applies the new family app-wide. Text that omits an explicit fontFamily
  // already inherits the same value through the adapted theme; this getter
  // brings the explicit callsites in line.
  static const brandedFontFamily = 'JetBrainsMono';
  static const fontFamilyFallback = 'Inter';

  static String get fontFamily {
    final family =
        AccessibilityPreferencesService().current.fontMode.fontFamily;
    return family.isEmpty ? systemFontFamily : family;
  }

  /// The platform's default system UI font family name. Used when the font
  /// mode is `FontMode.system`, mirroring the value the theme adapter applies
  /// to inherited text so explicit and inherited callsites stay consistent.
  static String get systemFontFamily {
    if (kIsWeb) {
      return 'Roboto';
    }
    try {
      if (Platform.isIOS || Platform.isMacOS) {
        return '.AppleSystemUIFont';
      } else if (Platform.isAndroid) {
        return 'Roboto';
      } else if (Platform.isWindows) {
        return 'Segoe UI';
      } else if (Platform.isLinux) {
        return 'Roboto';
      }
    } catch (_) {
      // Platform not available, use safe default
    }
    return 'Roboto';
  }

  // Brand colors - extracted from app icon gradient
  static const primaryMagenta = Color(0xFFE91E8C); // Hot pink/magenta
  static const primaryPurple = Color(0xFF8B5CF6); // Purple
  static const primaryBlue = Color(0xFF4F6AF6); // Blue

  // CarPlay surface accent (Apple CarPlay blue).
  static const carPlayBlue = Color(0xFF3B82F6);

  // Accent colors
  static const secondaryPink = Color(0xFFF97BBD);
  static const accentOrange = Color(0xFFFF9D6E);
  static const successGreen = Color(0xFF4ADE80);
  static const warningYellow = Color(0xFFFBBF24);
  static const errorRed = Color(0xFFEF4444);

  // Dark theme colors - exact match from design
  static const darkBackground = Color(0xFF1F2633);
  static const darkSurface = Color(0xFF29303D);
  static const darkCard = Color(0xFF29303D);
  static const darkCardAlt = Color(0xFF29303D);
  static const darkBorder = Color(0xFF414A5A);

  // Light theme colors
  static const lightBackground = Color(0xFFF5F7FA);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightCardAlt = Color(0xFFF0F2F5);
  static const lightBorder = Color(0xFFE0E4EA);

  // Text colors - dark theme
  static const textPrimary = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFFD1D5DB);
  static const textTertiary = Color(0xFF9CA3AF);

  // Text colors - light theme
  static const textPrimaryLight = Color(0xFF1A1F2E);
  static const textSecondaryLight = Color(0xFF4B5563);
  static const textTertiaryLight = Color(0xFF9CA3AF);

  // Graph colors
  static const graphPurple = Color(0xFF8B5CF6);
  static const graphBlue = Color(0xFF3B82F6);
  static const graphYellow = Color(0xFFFBBF24);
  static const graphRed = Color(0xFFEF4444);

  // Brand gradient (matches app icon)
  static const brandGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFFE91E8C), // Magenta
      Color(0xFF8B5CF6), // Purple
      Color(0xFF4F6AF6), // Blue
    ],
  );

  // Horizontal brand gradient for buttons
  static const brandGradientHorizontal = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [
      Color(0xFFE91E8C), // Magenta
      Color(0xFF8B5CF6), // Purple
    ],
  );

  // Gradients
  static const backgroundGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF4A148C), Color(0xFF1A1F2E)],
  );

  static const cardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF374151), Color(0xFF2D3748)],
  );

  /// Create dark theme with the given accent color
  static ThemeData darkTheme(Color accentColor) {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,

      // Color scheme
      colorScheme: ColorScheme.dark(
        primary: accentColor,
        secondary: secondaryPink,
        tertiary: accentOrange,
        surface: darkCard,
        error: errorRed,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: textPrimary,
        outline: darkBorder,
      ),

      // Professional page transitions
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.android: ZoomPageTransitionsBuilder(
            allowSnapshotting: true,
            allowEnterRouteSnapshotting: true,
          ),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
        },
      ),

      // Scaffold
      scaffoldBackgroundColor: darkBackground,

      // App bar
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          fontFamily: brandedFontFamily,
        ),
        iconTheme: IconThemeData(color: textPrimary, size: 24),
      ),

      // Card
      cardTheme: CardThemeData(
        color: darkCard,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),

      // Text theme
      fontFamily: brandedFontFamily,
      textTheme: const TextTheme(
        displayLarge: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.bold,
          color: textPrimary,
          fontFamily: brandedFontFamily,
          letterSpacing: -0.5,
        ),
        displayMedium: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.bold,
          color: textPrimary,
          fontFamily: brandedFontFamily,
          letterSpacing: -0.5,
        ),
        displaySmall: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          color: textPrimary,
          fontFamily: brandedFontFamily,
          letterSpacing: -0.25,
        ),
        headlineLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: textPrimary,
          fontFamily: brandedFontFamily,
        ),
        headlineMedium: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: textPrimary,
          fontFamily: brandedFontFamily,
        ),
        headlineSmall: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: textPrimary,
          fontFamily: brandedFontFamily,
        ),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w500,
          color: textPrimary,
          fontFamily: brandedFontFamily,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: textPrimary,
          fontFamily: brandedFontFamily,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: textPrimary,
          fontFamily: brandedFontFamily,
        ),
        bodyLarge: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.normal,
          color: textPrimary,
          fontFamily: brandedFontFamily,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.normal,
          color: textSecondary,
          fontFamily: brandedFontFamily,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.normal,
          color: textTertiary,
          fontFamily: brandedFontFamily,
        ),
        labelLarge: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: textPrimary,
          fontFamily: brandedFontFamily,
          letterSpacing: 0.5,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: textSecondary,
          fontFamily: brandedFontFamily,
          letterSpacing: 0.5,
        ),
        labelSmall: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w500,
          color: textTertiary,
          fontFamily: brandedFontFamily,
          letterSpacing: 0.5,
        ),
      ),

      // Input decoration
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: darkSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accentColor, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: errorRed),
        ),
        labelStyle: const TextStyle(color: textSecondary),
        hintStyle: const TextStyle(color: textTertiary),
      ),

      // Elevated button
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accentColor,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            fontFamily: brandedFontFamily,
          ),
        ),
      ),

      // Filled button
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accentColor,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            fontFamily: brandedFontFamily,
          ),
        ),
      ),

      // Outlined button
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accentColor,
          side: BorderSide(color: accentColor),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            fontFamily: brandedFontFamily,
          ),
        ),
      ),

      // Text button
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accentColor,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            fontFamily: brandedFontFamily,
          ),
        ),
      ),

      // Divider
      dividerTheme: const DividerThemeData(
        color: darkBorder,
        thickness: 1,
        space: 1,
      ),

      // Switch theme - uses accent color
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return accentColor;
          }
          return Colors.grey.shade600;
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return accentColor.withValues(alpha: 0.12);
          }
          if (states.contains(WidgetState.hovered)) {
            return accentColor.withValues(alpha: 0.08);
          }
          if (states.contains(WidgetState.focused)) {
            return accentColor.withValues(alpha: 0.12);
          }
          return Colors.transparent;
        }),
      ),

      // Bottom navigation bar
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: darkSurface,
        selectedItemColor: accentColor,
        unselectedItemColor: textTertiary,
        type: BottomNavigationBarType.fixed,
        elevation: 8,
      ),

      // Dialog
      dialogTheme: DialogThemeData(
        backgroundColor: darkCard,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titleTextStyle: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: textPrimary,
          fontFamily: brandedFontFamily,
        ),
        contentTextStyle: const TextStyle(
          fontSize: 14,
          color: textSecondary,
          fontFamily: brandedFontFamily,
        ),
      ),

      // Bottom sheet
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: darkCard,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),

      // Snackbar
      snackBarTheme: SnackBarThemeData(
        backgroundColor: darkSurface,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          fontFamily: brandedFontFamily,
        ),
        behavior: SnackBarBehavior.fixed,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),

      // Chip
      chipTheme: ChipThemeData(
        backgroundColor: darkSurface,
        selectedColor: accentColor.withValues(alpha: 0.3),
        disabledColor: darkSurface.withValues(alpha: 0.5),
        labelStyle: const TextStyle(color: textPrimary),
        secondaryLabelStyle: const TextStyle(color: textSecondary),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),

      // Icon theme
      iconTheme: const IconThemeData(color: textPrimary, size: 24),

      // Accessibility-aware text colors (overridden under high contrast)
      extensions: const [AppTextColors.dark],
    );
  }

  /// Create light theme with the given accent color
  static ThemeData lightTheme(Color accentColor) {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,

      // Color scheme
      colorScheme: ColorScheme.light(
        primary: accentColor,
        secondary: secondaryPink,
        tertiary: accentOrange,
        surface: lightCard,
        error: errorRed,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: textPrimaryLight,
        outline: lightBorder,
      ),

      // Professional page transitions
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.android: ZoomPageTransitionsBuilder(
            allowSnapshotting: true,
            allowEnterRouteSnapshotting: true,
          ),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
        },
      ),

      // Scaffold
      scaffoldBackgroundColor: lightBackground,

      // App bar
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        titleTextStyle: TextStyle(
          color: textPrimaryLight,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          fontFamily: brandedFontFamily,
        ),
        iconTheme: IconThemeData(color: textPrimaryLight, size: 24),
      ),

      // Card
      cardTheme: CardThemeData(
        color: lightCard,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),

      // Text theme
      fontFamily: brandedFontFamily,
      textTheme: const TextTheme(
        displayLarge: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.bold,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
          letterSpacing: -0.5,
        ),
        displayMedium: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.bold,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
          letterSpacing: -0.5,
        ),
        displaySmall: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
          letterSpacing: -0.25,
        ),
        headlineLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
        ),
        headlineMedium: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
        ),
        headlineSmall: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
        ),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w500,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
        ),
        bodyLarge: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.normal,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.normal,
          color: textSecondaryLight,
          fontFamily: brandedFontFamily,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.normal,
          color: textTertiaryLight,
          fontFamily: brandedFontFamily,
        ),
        labelLarge: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
          letterSpacing: 0.5,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: textSecondaryLight,
          fontFamily: brandedFontFamily,
          letterSpacing: 0.5,
        ),
        labelSmall: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w500,
          color: textTertiaryLight,
          fontFamily: brandedFontFamily,
          letterSpacing: 0.5,
        ),
      ),

      // Input decoration
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: lightSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: lightBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: lightBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accentColor, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: errorRed),
        ),
        labelStyle: const TextStyle(color: textSecondaryLight),
        hintStyle: const TextStyle(color: textTertiaryLight),
      ),

      // Elevated button
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accentColor,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            fontFamily: brandedFontFamily,
          ),
        ),
      ),

      // Filled button
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accentColor,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            fontFamily: brandedFontFamily,
          ),
        ),
      ),

      // Outlined button
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accentColor,
          side: BorderSide(color: accentColor),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            fontFamily: brandedFontFamily,
          ),
        ),
      ),

      // Text button
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accentColor,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            fontFamily: brandedFontFamily,
          ),
        ),
      ),

      // Divider
      dividerTheme: const DividerThemeData(
        color: lightBorder,
        thickness: 1,
        space: 1,
      ),

      // Switch theme - uses accent color
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.white;
          }
          return Colors.white;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return accentColor;
          }
          return Colors.grey.shade300;
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return accentColor.withValues(alpha: 0.12);
          }
          if (states.contains(WidgetState.hovered)) {
            return accentColor.withValues(alpha: 0.08);
          }
          if (states.contains(WidgetState.focused)) {
            return accentColor.withValues(alpha: 0.12);
          }
          return Colors.transparent;
        }),
      ),

      // Bottom navigation bar
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: lightSurface,
        selectedItemColor: accentColor,
        unselectedItemColor: textTertiaryLight,
        type: BottomNavigationBarType.fixed,
        elevation: 8,
      ),

      // Dialog
      dialogTheme: DialogThemeData(
        backgroundColor: lightCard,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titleTextStyle: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: textPrimaryLight,
          fontFamily: brandedFontFamily,
        ),
        contentTextStyle: const TextStyle(
          fontSize: 14,
          color: textSecondaryLight,
          fontFamily: brandedFontFamily,
        ),
      ),

      // Bottom sheet
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: lightCard,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),

      // Snackbar
      snackBarTheme: SnackBarThemeData(
        backgroundColor: textPrimaryLight,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          fontFamily: brandedFontFamily,
        ),
        behavior: SnackBarBehavior.fixed,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),

      // Chip
      chipTheme: ChipThemeData(
        backgroundColor: lightSurface,
        selectedColor: accentColor.withValues(alpha: 0.2),
        disabledColor: lightSurface.withValues(alpha: 0.5),
        labelStyle: const TextStyle(color: textPrimaryLight),
        secondaryLabelStyle: const TextStyle(color: textSecondaryLight),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),

      // Icon theme
      iconTheme: const IconThemeData(color: textPrimaryLight, size: 24),

      // Accessibility-aware text colors (overridden under high contrast)
      extensions: const [AppTextColors.light],
    );
  }

  /// @deprecated Use Theme.of(context).colorScheme.primary instead
  /// Legacy alias kept temporarily for compatibility during migration
  static const primaryGreen = AccentColors.magenta;
}

/// Extension on BuildContext for easy accent color access
extension AccentColorExtension on BuildContext {
  /// Returns the current accent color from the theme
  Color get accentColor => Theme.of(this).colorScheme.primary;
}

/// Theme-aware color extension for proper light/dark mode support
/// Use these instead of hardcoded AppTheme.dark* etc.
extension ThemeAwareColors on BuildContext {
  bool get isDarkMode => Theme.of(this).brightness == Brightness.dark;

  // Background colors
  Color get background =>
      isDarkMode ? AppTheme.darkBackground : AppTheme.lightBackground;
  Color get surface =>
      isDarkMode ? AppTheme.darkSurface : AppTheme.lightSurface;
  Color get surfaceVariant =>
      Theme.of(this).colorScheme.surfaceContainerHighest;
  Color get card => isDarkMode ? AppTheme.darkCard : AppTheme.lightCard;
  Color get cardAlt =>
      isDarkMode ? AppTheme.darkCardAlt : AppTheme.lightCardAlt;
  Color get border => isDarkMode ? AppTheme.darkBorder : AppTheme.lightBorder;

  // Accent colors
  Color get primary => Theme.of(this).colorScheme.primary;

  // Text colors
  Color get textPrimary =>
      isDarkMode ? AppTheme.textPrimary : AppTheme.textPrimaryLight;
  Color get textSecondary =>
      Theme.of(this).extension<AppTextColors>()?.secondary ??
      (isDarkMode ? AppTheme.textSecondary : AppTheme.textSecondaryLight);
  Color get textTertiary =>
      Theme.of(this).extension<AppTextColors>()?.tertiary ??
      (isDarkMode ? AppTheme.textTertiary : AppTheme.textTertiaryLight);

  /// Legibility guard for tinted chip/badge foregrounds. Bright status
  /// colours (warning yellow, success green) are unreadable as text on the
  /// low-alpha tint of themselves that pill badges use in light mode. In
  /// light mode this darkens the colour along its own hue until it clears
  /// roughly 4.5:1 against a white surface; dark mode passes through
  /// unchanged. Use for text/icon/border foregrounds on tinted pills, not
  /// for filled surfaces.
  Color readableAccent(Color color) {
    if (isDarkMode) return color;
    // Relative luminance ceiling giving ~4.5:1 contrast against white.
    const maxLuminance = 0.18;
    if (color.computeLuminance() <= maxLuminance) return color;
    final hsl = HSLColor.fromColor(color);
    var lo = 0.0;
    var hi = hsl.lightness;
    for (var i = 0; i < 8; i++) {
      final mid = (lo + hi) / 2;
      if (hsl.withLightness(mid).toColor().computeLuminance() > maxLuminance) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return hsl.withLightness(lo).toColor();
  }

  /// Accent colour for text only (labels, links, state words). Reaches
  /// [TextContrast.minimumTextContrast] against both the screen background
  /// and the card surface in the current theme. Fills, icons and borders
  /// keep [accentColor].
  Color get accentTextColor =>
      TextContrast.readableOn(accentColor, surfaces: [background, card]);

  /// Error colour for text only. Reaches
  /// [TextContrast.minimumTextContrast] against both the screen background
  /// and the card surface. Fills and icons keep [SemanticColors.error].
  Color get errorTextColor => TextContrast.readableOn(
    SemanticColors.error,
    surfaces: [background, card],
  );

  /// Accent for a filled surface that carries [SemanticColors.onAccent]
  /// text: primary buttons and outgoing message bubbles.
  Color get accentFillColor => TextContrast.fillFor(accentColor);

  /// Error colour for a filled destructive button with
  /// [SemanticColors.onAccent] text.
  Color get errorFillColor => TextContrast.fillFor(SemanticColors.error);
}

/// WCAG 2.2 contrast helpers for text colours.
class TextContrast {
  TextContrast._();

  /// Minimum contrast for normal-size text (WCAG 2.2 success criterion
  /// 1.4.3, level AA).
  static const double minimumTextContrast = 4.5;

  /// Contrast ratio between [a] and [b], from 1 (none) to 21.
  static double ratio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = la > lb ? la : lb;
    final darker = la > lb ? lb : la;
    return (lighter + 0.05) / (darker + 0.05);
  }

  /// [color] itself when it already reaches [minimumTextContrast] on every
  /// one of [surfaces]; otherwise the closest colour of the same hue and
  /// saturation that does, lighter on dark surfaces and darker on light
  /// ones.
  static Color readableOn(Color color, {required List<Color> surfaces}) {
    bool passes(Color c) =>
        surfaces.every((s) => ratio(c, s) >= minimumTextContrast);
    if (passes(color)) return color;
    final darkSurfaces = surfaces.every((s) => s.computeLuminance() < 0.5);
    final hsl = HSLColor.fromColor(color);
    // Search the lightness between the colour and white (dark surfaces) or
    // black (light surfaces); the far end always passes.
    var failing = hsl.lightness;
    var passing = darkSurfaces ? 1.0 : 0.0;
    for (var i = 0; i < 16; i++) {
      final mid = (failing + passing) / 2;
      if (passes(hsl.withLightness(mid).toColor())) {
        passing = mid;
      } else {
        failing = mid;
      }
    }
    return hsl.withLightness(passing).toColor();
  }

  /// [color] as a fill under [SemanticColors.onAccent] text: itself when
  /// that text already reaches [minimumTextContrast] on it, otherwise the
  /// closest darker colour of the same hue that does.
  static Color fillFor(Color color) =>
      readableOn(color, surfaces: const [SemanticColors.onAccent]);

  /// How far [fillShade] moves a fill towards black.
  static const double _fillShadeAmount = 0.2;

  /// A darker shade of [fill] for the far stop of a filled gradient.
  /// Darker only, so [SemanticColors.onAccent] text keeps at least the
  /// contrast it has on [fill] across the whole gradient.
  static Color fillShade(Color fill) =>
      Color.lerp(fill, Colors.black, _fillShadeAmount)!;
}

/// Semantic color constants for intentional white usage on colored backgrounds.
/// These remain visually white in both themes - use for content on accent/brand surfaces.
class SemanticColors {
  SemanticColors._();

  /// White foreground for content on accent-colored surfaces (buttons, FABs, badges)
  static const Color onAccent = Colors.white;

  /// White foreground for content on brand gradient backgrounds
  static const Color onBrand = Colors.white;

  /// White foreground for map markers, pins, and overlays on colored backgrounds
  static const Color onMarker = Colors.white;

  /// White for QR code contrast and similar high-contrast requirements
  static const Color highContrast = Colors.white;

  /// Semi-transparent white for glows, gradients, and visual effects
  static Color glow([double opacity = 0.5]) =>
      Colors.white.withValues(alpha: opacity);

  // ---------------------------------------------------------------------------
  // Neutral / disabled / muted state colors
  // ---------------------------------------------------------------------------

  /// Neutral grey for disabled, unknown, or inactive states (icons, badges, chips).
  /// Use instead of Colors.grey.
  static const Color disabled = Color(0xFF9CA3AF);

  /// Muted grey for secondary/tertiary icons and decorative elements.
  /// Use instead of Colors.grey.shade600 / Colors.grey[600].
  static const Color muted = Color(0xFF6B7280);

  /// Subtle grey for borders, dividers, and separators.
  /// Use instead of Colors.grey.shade700 / Colors.grey[700].
  static const Color divider = Color(0xFF4B5563);

  /// Faint grey for placeholder backgrounds and shimmer base.
  /// Use instead of Colors.grey.shade800 / Colors.grey[800].
  static const Color placeholder = Color(0xFF374151);

  /// Overlay scrim for modals and bottom sheets.
  /// Use instead of Colors.black.withOpacity(0.5).
  static const Color scrim = Color(0x80000000);

  // ---------------------------------------------------------------------------
  // Status colors (context-free - no BuildContext needed)
  // ---------------------------------------------------------------------------

  /// Success / healthy / online / approved.
  /// Alias for AppTheme.successGreen - use in non-widget contexts.
  static const Color success = Color(0xFF4ADE80);

  /// Warning / caution / moderate / pending.
  /// Alias for AppTheme.warningYellow.
  static const Color warning = Color(0xFFFBBF24);

  /// Error / danger / offline / rejected.
  /// Alias for AppTheme.errorRed.
  static const Color error = Color(0xFFEF4444);

  /// Informational / neutral-positive.
  /// Use for info banners, tooltips, help text.
  static const Color info = Color(0xFF60A5FA);
}

/// Theme extension carrying the app's secondary / tertiary text colors so they
/// can respond to accessibility settings.
///
/// `context.textSecondary` and `context.textTertiary` resolve through this
/// extension. The base themes register the normal values; the high contrast
/// accessibility adapter overrides them with darker / lighter values so every
/// grey text rendered through those getters becomes more readable. Without this
/// indirection the getters read [AppTheme] constants directly and high contrast
/// never reaches them.
@immutable
class AppTextColors extends ThemeExtension<AppTextColors> {
  const AppTextColors({required this.secondary, required this.tertiary});

  /// Secondary body / description text.
  final Color secondary;

  /// Tertiary / faintest grey text (timestamps, captions, hints).
  final Color tertiary;

  /// Default text colors for the dark theme.
  static const dark = AppTextColors(
    secondary: AppTheme.textSecondary,
    tertiary: AppTheme.textTertiary,
  );

  /// Default text colors for the light theme.
  static const light = AppTextColors(
    secondary: AppTheme.textSecondaryLight,
    tertiary: AppTheme.textTertiaryLight,
  );

  @override
  AppTextColors copyWith({Color? secondary, Color? tertiary}) {
    return AppTextColors(
      secondary: secondary ?? this.secondary,
      tertiary: tertiary ?? this.tertiary,
    );
  }

  @override
  AppTextColors lerp(ThemeExtension<AppTextColors>? other, double t) {
    if (other is! AppTextColors) return this;
    return AppTextColors(
      secondary: Color.lerp(secondary, other.secondary, t)!,
      tertiary: Color.lerp(tertiary, other.tertiary, t)!,
    );
  }
}

/// Semantic text style extension for consistent text styling throughout the app.
///
/// Use these instead of hardcoded TextStyle(fontSize: X) to ensure:
/// - Consistent sizing across the app
/// - Proper font family inheritance from theme
/// - Accessibility settings are respected
///
/// Usage:
/// ```dart
/// Text('Title', style: context.titleStyle)
/// Text('Body', style: context.bodyStyle)
/// Text('Caption', style: context.captionStyle)
/// ```
extension SemanticTextStyles on BuildContext {
  /// Get the current text theme
  TextTheme get _textTheme => Theme.of(this).textTheme;

  // === Title styles (for headings and prominent text) ===

  /// Large title - 18pt, semi-bold (use for screen section headers)
  TextStyle? get titleStyle => _textTheme.titleMedium;

  /// Medium title - 16pt, medium weight (use for card headers, list item titles)
  TextStyle? get titleSmallStyle => _textTheme.titleSmall;

  /// Large heading - 20pt, semi-bold (use for major section headers)
  TextStyle? get headingStyle => _textTheme.headlineMedium;

  // === Body styles (for content text) ===

  /// Primary body text - 16pt (use for main content)
  TextStyle? get bodyStyle => _textTheme.bodyLarge;

  /// Secondary body text - 14pt (use for descriptions, secondary content)
  TextStyle? get bodySecondaryStyle => _textTheme.bodyMedium;

  /// Small body text - 12pt (use for less prominent content)
  TextStyle? get bodySmallStyle => _textTheme.bodySmall;

  // === Label styles (for UI elements) ===

  /// Large label - 14pt, medium weight (use for buttons, tabs)
  TextStyle? get labelStyle => _textTheme.labelLarge;

  /// Medium label - 12pt (use for chips, badges)
  TextStyle? get labelMediumStyle => _textTheme.labelMedium;

  /// Small label - 10pt (use for captions, timestamps, counters)
  TextStyle? get captionStyle => _textTheme.labelSmall;

  // === Convenience methods with color overrides ===

  /// Title style with secondary color
  TextStyle? get titleSecondaryStyle =>
      _textTheme.titleSmall?.copyWith(color: textSecondary);

  /// Body style with secondary color
  TextStyle? get bodyMutedStyle =>
      _textTheme.bodyMedium?.copyWith(color: textSecondary);

  /// Caption style with tertiary color (most muted)
  TextStyle? get captionMutedStyle =>
      _textTheme.labelSmall?.copyWith(color: textTertiary);

  /// Body small with tertiary color
  TextStyle? get hintStyle =>
      _textTheme.bodySmall?.copyWith(color: textTertiary);
}
