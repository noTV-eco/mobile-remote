import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

/// Sends one remote key (`action`, `value`) to the TV.
typedef RemoteSend = Future<bool> Function(String action, String value);

/// Delay before a held key starts repeating, and the repeat interval.
const Duration kHoldRepeatDelay = Duration(milliseconds: 420);
const Duration kHoldRepeatEvery = Duration(milliseconds: 130);

/// How strongly a key press is felt.
enum KeyFeel { light, confirm, strong }

/// Round key that fires once on press and repeats while held (arrows, volume).
class HoldRepeatButton extends StatefulWidget {
  const HoldRepeatButton({
    super.key,
    required this.onFire,
    required this.icon,
    required this.label,
    this.size = 56,
    this.iconSize = 26,
    this.repeat = true,
    this.filled = false,
    this.flat = false,
    this.enabled = true,
    this.feel = KeyFeel.light,
    this.child,
  });

  final VoidCallback onFire;
  final IconData icon;
  final String label;
  final double size;
  final double iconSize;
  final bool repeat;

  /// Primary colored (play/pause, OK).
  final bool filled;

  /// No resting background, only a pressed highlight (arrows on the D-pad ring).
  final bool flat;
  final bool enabled;
  final KeyFeel feel;

  /// Replaces the icon (e.g. the "OK" text).
  final Widget? child;

  @override
  State<HoldRepeatButton> createState() => _HoldRepeatButtonState();
}

class _HoldRepeatButtonState extends State<HoldRepeatButton> {
  Timer? _timer;
  bool _pressed = false;

  void _feel() => switch (widget.feel) {
    KeyFeel.light => Haptics.tap(),
    KeyFeel.confirm => Haptics.confirm(),
    KeyFeel.strong => Haptics.strong(),
  };

  void _start() {
    if (!widget.enabled) return;
    _cancelTimer();
    setState(() => _pressed = true);
    _feel();
    widget.onFire();
    if (!widget.repeat) return;
    _timer = Timer(kHoldRepeatDelay, () {
      _timer = Timer.periodic(kHoldRepeatEvery, (_) {
        Haptics.tick();
        widget.onFire();
      });
    });
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _stop() {
    _cancelTimer();
    if (_pressed && mounted) setState(() => _pressed = false);
  }

  @override
  void didUpdateWidget(covariant HoldRepeatButton old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) _stop();
  }

  @override
  void dispose() {
    _cancelTimer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final Color bg, fg;
    if (widget.filled) {
      bg = _pressed ? Color.alphaBlend(cs.onPrimary.withValues(alpha: 0.16), cs.primary) : cs.primary;
      fg = cs.onPrimary;
    } else if (widget.flat) {
      bg = _pressed ? cs.primary.withValues(alpha: 0.16) : cs.primary.withValues(alpha: 0);
      fg = _pressed ? cs.primary : cs.onSurfaceVariant;
    } else {
      bg = _pressed ? Color.alphaBlend(cs.primary.withValues(alpha: 0.14), cs.secondaryContainer) : cs.secondaryContainer;
      fg = cs.onSecondaryContainer;
    }
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.label,
      onTap: widget.enabled
          ? () {
              _feel();
              widget.onFire();
            }
          : null,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        // A long-press tooltip would win the gesture arena after 500 ms and cancel hold-to-repeat.
        triggerMode: widget.repeat ? TooltipTriggerMode.manual : TooltipTriggerMode.longPress,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: widget.enabled ? 1 : 0.38,
          child: AnimatedScale(
            scale: _pressed ? 0.9 : 1,
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: bg,
                shape: BoxShape.circle,
                boxShadow: widget.filled && !_pressed
                    ? [BoxShadow(color: cs.primary.withValues(alpha: 0.28), blurRadius: 14, offset: const Offset(0, 4))]
                    : null,
              ),
              child: Material(
                type: MaterialType.transparency,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTapDown: (_) => _start(),
                  onTapUp: (_) => _stop(),
                  onTapCancel: _stop,
                  // Firing happens on tap-down; onTap only keeps the ink and the gesture arena consistent.
                  onTap: widget.enabled ? () {} : null,
                  child: Center(
                    child: IconTheme(
                      data: IconThemeData(color: fg, size: widget.iconSize),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(color: fg),
                        child: widget.child ?? Icon(widget.icon),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Power needs a second tap within 3 s, so a stray touch does not switch the TV off.
class PowerButton extends StatefulWidget {
  const PowerButton({super.key, required this.onPower, this.enabled = true, this.size = 56});
  final VoidCallback onPower;
  final bool enabled;
  final double size;

  @override
  State<PowerButton> createState() => _PowerButtonState();
}

class _PowerButtonState extends State<PowerButton> {
  static const _armWindow = Duration(seconds: 3);
  bool _armed = false;
  bool _pressed = false;
  Timer? _reset;

  void _tap() {
    if (!widget.enabled) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (_armed) {
      _reset?.cancel();
      setState(() => _armed = false);
      messenger?.hideCurrentSnackBar();
      Haptics.strong();
      widget.onPower();
      return;
    }
    Haptics.confirm();
    setState(() => _armed = true);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        key: const Key('power-confirm-hint'),
        content: Text(L.t('power_confirm')),
        duration: _armWindow,
      ),
    );
    _reset?.cancel();
    _reset = Timer(_armWindow, () {
      if (mounted) setState(() => _armed = false);
    });
  }

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = _armed ? L.t('power_confirm') : L.t('power');
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: widget.enabled,
        label: label,
        excludeSemantics: true,
        onTap: widget.enabled ? _tap : null,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: widget.enabled ? 1 : 0.38,
          child: AnimatedScale(
            scale: _pressed ? 0.9 : 1,
            duration: const Duration(milliseconds: 90),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: _armed ? cs.error : cs.errorContainer,
                shape: BoxShape.circle,
                boxShadow: _armed
                    ? [BoxShadow(color: cs.error.withValues(alpha: 0.45), blurRadius: 18, spreadRadius: 3)]
                    : null,
              ),
              child: Material(
                type: MaterialType.transparency,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const Key('power-button'),
                  customBorder: const CircleBorder(),
                  onTapDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
                  onTapUp: (_) => setState(() => _pressed = false),
                  onTapCancel: () => setState(() => _pressed = false),
                  onTap: widget.enabled ? _tap : null,
                  child: Icon(
                    Icons.power_settings_new_rounded,
                    color: _armed ? cs.onError : cs.onErrorContainer,
                    size: 26,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Classic round D-pad with hold-to-repeat arrows and a big OK in the middle.
class DPad extends StatelessWidget {
  const DPad({super.key, required this.send, this.enabled = true, this.size = 260});
  final RemoteSend send;
  final bool enabled;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget arrow(String key, IconData icon, String label) => HoldRepeatButton(
      key: Key('dpad-$key'),
      onFire: () => send('key', key),
      icon: icon,
      label: label,
      flat: true,
      size: size * 0.27,
      iconSize: size * 0.16,
      enabled: enabled,
    );
    const edge = 0.9;
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: cs.surfaceContainerHigh,
          border: Border.all(color: cs.outlineVariant),
          boxShadow: [BoxShadow(color: cs.shadow.withValues(alpha: 0.08), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(
              alignment: const Alignment(0, -edge),
              child: arrow('up', Icons.keyboard_arrow_up_rounded, L.t('up')),
            ),
            Align(
              alignment: const Alignment(0, edge),
              child: arrow('down', Icons.keyboard_arrow_down_rounded, L.t('down')),
            ),
            Align(
              alignment: const Alignment(-edge, 0),
              child: arrow('left', Icons.keyboard_arrow_left_rounded, L.t('left')),
            ),
            Align(
              alignment: const Alignment(edge, 0),
              child: arrow('right', Icons.keyboard_arrow_right_rounded, L.t('right')),
            ),
            HoldRepeatButton(
              key: const Key('dpad-ok'),
              onFire: () => send('key', 'ok'),
              icon: Icons.circle,
              label: L.t('ok'),
              filled: true,
              repeat: false,
              feel: KeyFeel.confirm,
              size: size * 0.38,
              enabled: enabled,
              child: Text(
                L.t('ok'),
                textScaler: TextScaler.noScaling,
                style: TextStyle(fontSize: size * 0.085, fontWeight: FontWeight.w800, letterSpacing: 1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Converts a drag into discrete arrow steps (one key per [step] logical pixels on the main axis).
class SwipeStepper {
  SwipeStepper({this.step = 48});
  final double step;
  double _dx = 0, _dy = 0;

  void reset() => _dx = _dy = 0;

  /// Returns the keys to send for this drag delta.
  List<String> add(double dx, double dy) {
    _dx += dx;
    _dy += dy;
    final out = <String>[];
    while (_dx.abs() >= step || _dy.abs() >= step) {
      if (_dx.abs() >= _dy.abs()) {
        out.add(_dx > 0 ? 'right' : 'left');
        _dx -= _dx.sign * step;
        _dy = 0;
      } else {
        out.add(_dy > 0 ? 'down' : 'up');
        _dy -= _dy.sign * step;
        _dx = 0;
      }
    }
    return out;
  }
}

/// Claims the pointer on touch-down so a surrounding scroll view never steals touchpad swipes.
class _EagerPanRecognizer extends PanGestureRecognizer {
  _EagerPanRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }

  @override
  String get debugDescription => 'eager pan';
}

/// Touch surface: swipe moves the focus, tap is OK, long-press is Back.
class Touchpad extends StatefulWidget {
  const Touchpad({super.key, required this.send, this.enabled = true, this.height = 260});
  final RemoteSend send;
  final bool enabled;
  final double height;

  /// Movement under this many pixels still counts as a tap / long-press.
  static const double tapSlop = 14;
  static const Duration longPressAfter = Duration(milliseconds: 480);

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> {
  final _stepper = SwipeStepper();
  String? _flash;
  Offset? _touch;
  double _travel = 0;
  bool _longFired = false;
  Timer? _longTimer;
  Timer? _flashTimer;

  void _fire(String key, {KeyFeel feel = KeyFeel.light}) {
    switch (feel) {
      case KeyFeel.light:
        Haptics.tick();
      case KeyFeel.confirm:
        Haptics.confirm();
      case KeyFeel.strong:
        Haptics.strong();
    }
    widget.send('key', key);
    _flashTimer?.cancel();
    setState(() => _flash = key);
    _flashTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  void _onStart(DragStartDetails d) {
    _stepper.reset();
    _travel = 0;
    _longFired = false;
    _longTimer?.cancel();
    _longTimer = Timer(Touchpad.longPressAfter, () {
      if (!mounted || _travel >= Touchpad.tapSlop) return;
      _longFired = true;
      _fire('back', feel: KeyFeel.strong);
    });
    setState(() => _touch = d.localPosition);
  }

  void _onUpdate(DragUpdateDetails d) {
    _travel += d.delta.distance;
    if (_travel >= Touchpad.tapSlop) _longTimer?.cancel();
    if (!_longFired) {
      for (final k in _stepper.add(d.delta.dx, d.delta.dy)) {
        _fire(k);
      }
    }
    setState(() => _touch = d.localPosition);
  }

  void _onEnd() {
    _longTimer?.cancel();
    if (!_longFired && _travel < Touchpad.tapSlop) _fire('ok', feel: KeyFeel.confirm);
    setState(() => _touch = null);
  }

  void _onCancel() {
    _longTimer?.cancel();
    setState(() => _touch = null);
  }

  @override
  void didUpdateWidget(covariant Touchpad old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) {
      _longTimer?.cancel();
      _touch = null;
    }
  }

  @override
  void dispose() {
    _longTimer?.cancel();
    _flashTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final touching = _touch != null;
    final flashIcon = switch (_flash) {
      'up' => Icons.keyboard_arrow_up_rounded,
      'down' => Icons.keyboard_arrow_down_rounded,
      'left' => Icons.keyboard_arrow_left_rounded,
      'right' => Icons.keyboard_arrow_right_rounded,
      'back' => Icons.arrow_back_rounded,
      'ok' => Icons.radio_button_checked_rounded,
      _ => null,
    };
    void key(String k) => _fire(k);
    final enabled = widget.enabled;
    return Semantics(
      label: L.t('mode_touchpad'),
      hint: L.t('touchpad_hint'),
      enabled: enabled,
      onTap: enabled ? () => key('ok') : null,
      onLongPress: enabled ? () => key('back') : null,
      onScrollUp: enabled ? () => key('up') : null,
      onScrollDown: enabled ? () => key('down') : null,
      onScrollLeft: enabled ? () => key('left') : null,
      onScrollRight: enabled ? () => key('right') : null,
      excludeSemantics: true,
      child: RawGestureDetector(
        key: const Key('touchpad'),
        behavior: HitTestBehavior.opaque,
        gestures: {
          if (enabled)
            _EagerPanRecognizer: GestureRecognizerFactoryWithHandlers<_EagerPanRecognizer>(
              () => _EagerPanRecognizer(debugOwner: this),
              (r) => r
                ..onStart = _onStart
                ..onUpdate = _onUpdate
                ..onEnd = ((_) { _onEnd(); })
                ..onCancel = _onCancel,
            ),
        },
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: enabled ? 1 : 0.38,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: widget.height,
            decoration: BoxDecoration(
              color: touching
                  ? Color.alphaBlend(cs.primary.withValues(alpha: 0.05), cs.surfaceContainerHigh)
                  : cs.surfaceContainerHigh,
              borderRadius: Radii.xlAll,
              border: Border.all(color: touching ? cs.primary.withValues(alpha: 0.5) : cs.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                // Resting hint, fades away while a finger is on the pad.
                Positioned.fill(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: touching || _flash != null ? 0 : 1,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(Space.xl),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.touch_app_rounded, size: 40, color: cs.onSurfaceVariant),
                            const SizedBox(height: Space.sm),
                            Text(
                              L.t('touchpad_hint'),
                              textAlign: TextAlign.center,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // Last key sent, as a big glyph in the middle.
                Positioned.fill(
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: ScaleTransition(scale: Tween(begin: 0.7, end: 1.0).animate(a), child: child),
                      ),
                      child: flashIcon == null
                          ? const SizedBox.shrink()
                          : Icon(flashIcon, key: ValueKey(_flash), size: 64, color: cs.primary.withValues(alpha: 0.8)),
                    ),
                  ),
                ),
                // Finger position.
                if (_touch != null)
                  Positioned(
                    left: _touch!.dx - 28,
                    top: _touch!.dy - 28,
                    child: IgnorePointer(
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: cs.primary.withValues(alpha: 0.16),
                          border: Border.all(color: cs.primary.withValues(alpha: 0.4), width: 2),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
