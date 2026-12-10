import 'package:material_ui/material_ui.dart';
import 'package:noemt_m3e/noemt_m3e.dart';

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
  static const double sm = M3eShape.small;
  static const double md = M3eShape.large;
  static const double lg = M3eShape.largeIncreased;
  static const double xl = M3eShape.extraLarge;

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

  static AccountTheme get _fallback => AccountTheme.fallback.copyWith(seed: accent);
  static final Map<ThemeData, ThemeData> _withStatus = Map.identity();

  /// Material 3 Expressive themes for the account theme (fallback: the remote accent).
  static ThemeData light([AccountTheme? t]) => _build(t ?? _fallback, Brightness.light);
  static ThemeData dark([AccountTheme? t]) => _build(t ?? _fallback, Brightness.dark);

  static ThemeData _build(AccountTheme t, Brightness b) {
    final base = NoemtM3e.theme(t, b);
    final hit = _withStatus[base];
    if (hit != null) return hit;
    if (_withStatus.length > 16) _withStatus.clear();
    return _withStatus[base] = base.copyWith(
      extensions: [b == Brightness.dark ? statusDark : statusLight],
    );
  }
}
