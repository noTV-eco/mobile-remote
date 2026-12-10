import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noemt_m3e/noemt_m3e.dart';

import '../api/remote_api.dart';
import '../i18n/strings.dart';
import '../theme.dart';

/// One place for haptic feedback so every press feels the same.
abstract final class Haptics {
  /// Normal key: arrows, back, home, volume, chips.
  static void tap() => unawaited(HapticFeedback.lightImpact());

  /// Hold-to-repeat steps and touchpad swipe steps.
  static void tick() => unawaited(HapticFeedback.selectionClick());

  /// OK / select / launch.
  static void confirm() => unawaited(HapticFeedback.mediumImpact());

  /// Power and other heavy actions.
  static void strong() => unawaited(HapticFeedback.heavyImpact());
}

/// A short, human error text for any failure from the API layer.
String friendlyError(Object e) {
  if (e is ApiException) {
    if (e.tvOffline) return L.t('err_tv_offline');
    if (e.forbidden) return L.t('access_denied');
    if (e.statusCode >= 500) return L.t('err_server');
    return e.message;
  }
  return L.t('err_network');
}

/// The app logo (glyph on transparent background).
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 72});
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/brand/app_icon.png',
    width: size,
    height: size,
    excludeFromSemantics: true,
    filterQuality: FilterQuality.medium,
  );
}

enum StatusTone { neutral, warning, error }

/// Full-width empty / error / offline state: icon, title, explanation and an optional action.
class StatusView extends StatelessWidget {
  const StatusView({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.tone = StatusTone.neutral,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final StatusTone tone;

  /// Less vertical padding (inside a panel rather than a whole screen).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (bg, fg) = switch (tone) {
      StatusTone.neutral => (cs.secondaryContainer, cs.onSecondaryContainer),
      StatusTone.warning => (cs.tertiaryContainer, cs.onTertiaryContainer),
      StatusTone.error => (cs.errorContainer, cs.onErrorContainer),
    };
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: Space.xl, vertical: compact ? Space.xl : Space.xxl * 1.5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              M3eShapeAvatar(
                spec: M3eShapeSpec.cookie9,
                size: 80,
                background: bg,
                child: Icon(icon, size: 34, color: fg),
              ),
              const SizedBox(height: Space.lg),
              Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
              if (message != null) ...[
                const SizedBox(height: Space.sm),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
              if (action != null) ...[const SizedBox(height: Space.xl), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// Small title above a group of content.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.xs, Space.sm, Space.xs, Space.sm),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Square artwork with a rounded corner and a calm placeholder while loading or when missing.
class ArtworkBox extends StatelessWidget {
  const ArtworkBox({
    super.key,
    required this.url,
    this.size = 56,
    this.icon = Icons.music_note_rounded,
    this.radius = Radii.sm,
  });

  final String url;
  final double size;
  final IconData icon;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.primaryContainer, cs.tertiaryContainer],
        ),
      ),
      child: Center(child: Icon(icon, size: size * 0.45, color: cs.onPrimaryContainer)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: url.isEmpty
            ? placeholder
            : CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                fadeInDuration: const Duration(milliseconds: 220),
                placeholder: (_, _) => placeholder,
                errorWidget: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

enum LinkState { live, connecting, offline }

/// Calm connection indicator: a dot and a short label that cross-fade between states.
class ConnectionPill extends StatelessWidget {
  const ConnectionPill({super.key, required this.state, this.showLabel = true});
  final LinkState state;

  /// Dot only (narrow app bars); the label stays available to screen readers.
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final sc = StatusColors.of(context);
    final theme = Theme.of(context);
    final (color, label) = switch (state) {
      LinkState.live => (sc.online, L.t('conn_live')),
      LinkState.connecting => (sc.pending, L.t('conn_connecting')),
      LinkState.offline => (sc.offline, L.t('conn_offline')),
    };
    return Semantics(
      liveRegion: true,
      label: label,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        padding: EdgeInsets.symmetric(horizontal: showLabel ? Space.sm : Space.xs + 1, vertical: showLabel ? Space.xxs : Space.xs + 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: const BorderRadius.all(Radius.circular(99)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            if (showLabel) ...[
              const SizedBox(width: Space.xs + 2),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(
                  label,
                  key: ValueKey(label),
                  maxLines: 1,
                  style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
