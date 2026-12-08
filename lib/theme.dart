import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Spacing scale (logical pixels). Use these instead of one-off numbers.
abstract final class Space {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Corner radii.
abstract final class Radii {
  static const double sm = 8;
  static const double md = 14;
  static const double lg = 20;
  static const double xl = 28;

  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlAll = BorderRadius.all(Radius.circular(xl));
}

/// Status colors the Material color scheme has no slot for (online / live).
@immutable
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({required this.online, required this.onOnline, required this.pending, required this.offline});

  /// TV online, party live, HDMI connected.
  final Color online;
  final Color onOnline;

  /// Connecting / reconnecting.
  final Color pending;

  /// TV off, unknown.
  final Color offline;

  static StatusColors of(BuildContext context) =>
      Theme.of(context).extension<StatusColors>() ?? NoemtTheme.statusLight;

  @override
  StatusColors copyWith({Color? online, Color? onOnline, Color? pending, Color? offline}) => StatusColors(
    online: online ?? this.online,
    onOnline: onOnline ?? this.onOnline,
    pending: pending ?? this.pending,
    offline: offline ?? this.offline,
  );

  @override
  StatusColors lerp(StatusColors? other, double t) {
    if (other == null) return this;
    return StatusColors(
      online: Color.lerp(online, other.online, t)!,
      onOnline: Color.lerp(onOnline, other.onOnline, t)!,
      pending: Color.lerp(pending, other.pending, t)!,
      offline: Color.lerp(offline, other.offline, t)!,
    );
  }
}

class NoemtTheme {
  static const Color bgDark = Color(0xFF0E1015);
  static const Color panelDark = Color(0xFF161920);
  static const Color lineDark = Color(0xFF272B35);
  static const Color accent = Color(0xFFFF3B55);

  static const Color bgLight = Color(0xFFF4F5F7);
  static const Color panelLight = Color(0xFFFFFFFF);
  static const Color lineLight = Color(0xFFE1E3E8);

  static const statusLight = StatusColors(
    online: Color(0xFF1E8E3E),
    onOnline: Colors.white,
    pending: Color(0xFFB06D00),
    offline: Color(0xFF80868B),
  );
  static const statusDark = StatusColors(
    online: Color(0xFF5BD27A),
    onOnline: Color(0xFF00210B),
    pending: Color(0xFFFFB74D),
    offline: Color(0xFF9AA0A6),
  );

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness b) {
    final dark = b == Brightness.dark;
    final bg = dark ? bgDark : bgLight;
    final panel = dark ? panelDark : panelLight;
    final line = dark ? lineDark : lineLight;
    final cs = ColorScheme.fromSeed(seedColor: accent, brightness: b, surface: panel).copyWith(outlineVariant: line);
    final base = ThemeData(useMaterial3: true, brightness: b, colorScheme: cs);
    final text = base.textTheme.copyWith(
      headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: base.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.2),
    );
    const buttonShape = RoundedRectangleBorder(borderRadius: Radii.mdAll);
    const buttonMin = Size(64, 48);
    final overlay = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: b,
      systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    );

    return base.copyWith(
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      textTheme: text,
      extensions: [dark ? statusDark : statusLight],
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: false,
        systemOverlayStyle: overlay,
        titleTextStyle: text.titleLarge?.copyWith(color: cs.onSurface),
      ),
      cardTheme: CardThemeData(
        color: panel,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: Space.xs),
        shape: RoundedRectangleBorder(borderRadius: Radii.mdAll, side: BorderSide(color: line)),
      ),
      dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: buttonMin, shape: buttonShape),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: buttonMin,
          shape: buttonShape,
          side: BorderSide(color: cs.outline.withValues(alpha: 0.5)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(minimumSize: buttonMin, shape: buttonShape),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bg,
        border: const OutlineInputBorder(borderRadius: Radii.mdAll),
        enabledBorder: OutlineInputBorder(borderRadius: Radii.mdAll, borderSide: BorderSide(color: line)),
        focusedBorder: OutlineInputBorder(
          borderRadius: Radii.mdAll,
          borderSide: BorderSide(color: cs.primary, width: 2),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: const RoundedRectangleBorder(borderRadius: Radii.smAll),
        side: BorderSide(color: line),
        backgroundColor: panel,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          minimumSize: const Size(0, 48),
          side: BorderSide(color: line),
          selectedBackgroundColor: cs.secondaryContainer,
          selectedForegroundColor: cs.onSecondaryContainer,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: panel,
        surfaceTintColor: Colors.transparent,
        indicatorColor: cs.secondaryContainer,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: Radii.mdAll),
      ),
      dialogTheme: const DialogThemeData(shape: RoundedRectangleBorder(borderRadius: Radii.xlAll)),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: panel,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl))),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: panel,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: Radii.mdAll, side: BorderSide(color: line)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: cs.primary, linearTrackColor: line),
    );
  }
}
