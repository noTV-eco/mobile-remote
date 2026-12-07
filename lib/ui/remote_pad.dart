import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../i18n/strings.dart';

/// Sends one remote key (`action`, `value`) to the TV.
typedef RemoteSend = Future<bool> Function(String action, String value);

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
    this.enabled = true,
  });

  final VoidCallback onFire;
  final IconData icon;
  final String label;
  final double size;
  final double iconSize;
  final bool repeat;
  final bool filled;
  final bool enabled;

  @override
  State<HoldRepeatButton> createState() => _HoldRepeatButtonState();
}

class _HoldRepeatButtonState extends State<HoldRepeatButton> {
  Timer? _timer;

  void _start() {
    if (!widget.enabled) return;
    widget.onFire();
    _stop();
    if (!widget.repeat) return;
    _timer = Timer(const Duration(milliseconds: 420), () {
      _timer = Timer.periodic(const Duration(milliseconds: 140), (_) => widget.onFire());
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.filled ? cs.primary : cs.secondaryContainer;
    final fg = widget.filled ? cs.onPrimary : cs.onSecondaryContainer;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.label,
      onTap: widget.enabled ? widget.onFire : null,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.label,
        child: Opacity(
          opacity: widget.enabled ? 1 : 0.4,
          child: Material(
            color: bg,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTapDown: (_) => _start(),
              onTapUp: (_) => _stop(),
              onTapCancel: _stop,
              onTap: widget.enabled ? () {} : null,
              child: SizedBox(
                width: widget.size,
                height: widget.size,
                child: Icon(widget.icon, size: widget.iconSize, color: fg),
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
  bool _armed = false;
  Timer? _reset;

  void _tap() {
    if (!widget.enabled) return;
    if (_armed) {
      _reset?.cancel();
      setState(() => _armed = false);
      widget.onPower();
      return;
    }
    setState(() => _armed = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 3), () {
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
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: widget.enabled ? _tap : null,
        child: Opacity(
          opacity: widget.enabled ? 1 : 0.4,
          child: Material(
            color: _armed ? cs.error : cs.errorContainer,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('power-button'),
              onTap: widget.enabled ? _tap : null,
              child: SizedBox(
                width: widget.size,
                height: widget.size,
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
      size: size * 0.24,
      iconSize: size * 0.15,
      enabled: enabled,
    );
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, color: cs.surfaceContainerHighest),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(alignment: const Alignment(0, -0.88), child: arrow('up', Icons.keyboard_arrow_up_rounded, L.t('up'))),
            Align(
              alignment: const Alignment(0, 0.88),
              child: arrow('down', Icons.keyboard_arrow_down_rounded, L.t('down')),
            ),
            Align(
              alignment: const Alignment(-0.88, 0),
              child: arrow('left', Icons.keyboard_arrow_left_rounded, L.t('left')),
            ),
            Align(
              alignment: const Alignment(0.88, 0),
              child: arrow('right', Icons.keyboard_arrow_right_rounded, L.t('right')),
            ),
            Semantics(
              button: true,
              label: L.t('ok'),
              child: SizedBox(
                width: size * 0.36,
                height: size * 0.36,
                child: FilledButton(
                  key: const Key('dpad-ok'),
                  style: FilledButton.styleFrom(shape: const CircleBorder(), padding: EdgeInsets.zero),
                  onPressed: enabled ? () => send('key', 'ok') : null,
                  child: Text(L.t('ok'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                ),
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

/// Touch surface: swipe moves the focus, tap is OK, long-press is Back.
class Touchpad extends StatefulWidget {
  const Touchpad({super.key, required this.send, this.enabled = true, this.height = 260});
  final RemoteSend send;
  final bool enabled;
  final double height;

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> {
  final _stepper = SwipeStepper();
  String? _flash;

  void _fire(String key) {
    widget.send('key', key);
    setState(() => _flash = key);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      label: L.t('mode_touchpad'),
      hint: L.t('touchpad_hint'),
      child: GestureDetector(
        key: const Key('touchpad'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? () => _fire('ok') : null,
        onLongPress: widget.enabled ? () => _fire('back') : null,
        onPanStart: widget.enabled ? (_) => _stepper.reset() : null,
        onPanUpdate: widget.enabled ? (d) => _stepper.add(d.delta.dx, d.delta.dy).forEach(_fire) : null,
        onPanEnd: widget.enabled ? (_) => setState(() => _flash = null) : null,
        child: Container(
          height: widget.height,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: cs.outlineVariant),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                switch (_flash) {
                  'up' => Icons.keyboard_arrow_up_rounded,
                  'down' => Icons.keyboard_arrow_down_rounded,
                  'left' => Icons.keyboard_arrow_left_rounded,
                  'right' => Icons.keyboard_arrow_right_rounded,
                  'back' => Icons.arrow_back_rounded,
                  _ => Icons.touch_app_rounded,
                },
                size: 40,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: 10),
              Text(
                L.t('touchpad_hint'),
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
