import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noemt_m3e/noemt_m3e.dart';

import '../api/remote_api.dart';
import '../auth/sso_client.dart';
import '../i18n/strings.dart';
import '../models/remote_models.dart';
import '../services/remote_notifications.dart';
import '../theme.dart';
import 'party_panel.dart';
import 'remote_pad.dart';
import 'widgets.dart';

/// Width from which the remote and the apps/party panel sit side by side.
const double kTabletBreakpoint = 720;

class RemoteHomeScreen extends StatefulWidget {
  const RemoteHomeScreen({
    super.key,
    required this.api,
    required this.sso,
    required this.session,
    required this.onSignedOut,
    this.onSessionExpired,
    this.enableLiveStream = true,
    this.partyPollEvery = const Duration(seconds: 8),
  });

  final RemoteApi api;
  final SsoClient sso;
  final SessionInfo session;
  final VoidCallback onSignedOut;

  /// The server rejected the cookie (401). Defaults to [onSignedOut].
  final VoidCallback? onSessionExpired;
  final bool enableLiveStream;
  final Duration? partyPollEvery;

  @override
  State<RemoteHomeScreen> createState() => _RemoteHomeScreenState();
}

class _RemoteHomeScreenState extends State<RemoteHomeScreen> with WidgetsBindingObserver {
  List<TvDevice> _devices = const [];
  String? _selectedId;
  bool _loadingDevices = true;
  String? _devicesError;

  TvLiveSnapshot? _snap;
  bool _liveConnected = false;

  /// True once the live link has been down for a moment; keeps the UI calm on short blips.
  bool _linkTrouble = false;
  Timer? _linkTroubleTimer;
  String? _liveError;
  int _clockOffsetMs = 0; // server clock - local clock
  StreamSubscription<LiveUpdate>? _sub;

  TvLauncherConfig? _config;
  bool _configLoading = false;
  String? _configError;

  int _phoneTab = 0;
  int _sideTab = 0;
  bool _touchpad = false;
  bool _pinned = false;
  bool _expired = false;
  final Set<String> _inFlight = {};

  TvDevice? get _device {
    for (final d in _devices) {
      if (d.device == _selectedId) return d;
    }
    return null;
  }

  bool get _online => _snap?.online ?? _device?.online ?? false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RemoteNotifications.instance.onAction = (id) => sendNotificationAction(id, api: widget.api, deviceId: _selectedId);
    _restorePrefs();
    _loadDevices();
  }

  Future<void> _restorePrefs() async {
    final pinned = await RemotePrefs.getBool(RemotePrefs.pinnedKey);
    final pad = await RemotePrefs.getString(RemotePrefs.padModeKey);
    if (!mounted) return;
    setState(() {
      _pinned = pinned;
      _touchpad = pad == 'touch';
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (RemoteNotifications.instance.onAction != null) RemoteNotifications.instance.onAction = null;
    _sub?.cancel();
    _linkTroubleTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // Stop the live stream in the background (the TV reports faster while remotes watch).
      _sub?.cancel();
      _sub = null;
      _liveConnected = false;
      _linkTroubleTimer?.cancel();
    } else if (state == AppLifecycleState.resumed && _selectedId != null && _sub == null && !_expired) {
      _subscribe(_selectedId!);
      _loadConfig(_selectedId!, quiet: true);
    }
  }

  // ---------------------------------------------------------------- data

  void _expire() {
    if (_expired) return;
    _expired = true;
    _sub?.cancel();
    widget.sso.logout(revoke: false).whenComplete(() => (widget.onSessionExpired ?? widget.onSignedOut)());
  }

  Future<void> _loadDevices() async {
    setState(() {
      _loadingDevices = true;
      _devicesError = null;
    });
    try {
      final list = await widget.api.listDevices();
      final saved = await RemotePrefs.getString(RemotePrefs.deviceKey);
      if (!mounted) return;
      String? pick = _selectedId;
      if (pick == null || !list.any((d) => d.device == pick)) {
        pick = list.any((d) => d.device == saved) ? saved : (list.isNotEmpty ? list.first.device : null);
      }
      final changed = pick != _selectedId;
      setState(() {
        _devices = list;
        _loadingDevices = false;
      });
      if (pick != null && (changed || _sub == null)) {
        _select(pick);
      } else if (pick == null) {
        setState(() => _selectedId = null);
      }
    } on UnauthorizedException {
      _expire();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingDevices = false;
          _devicesError = L.t('load_failed');
        });
      }
    }
  }

  void _select(String deviceId) {
    final changed = deviceId != _selectedId;
    setState(() {
      _selectedId = deviceId;
      if (changed) {
        _snap = null;
        _config = null;
      }
    });
    RemotePrefs.setString(RemotePrefs.deviceKey, deviceId);
    _subscribe(deviceId);
    _loadConfig(deviceId);
  }

  Future<void> _loadConfig(String deviceId, {bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _configLoading = true;
        _configError = null;
      });
    }
    try {
      final cfg = await widget.api.getConfig(deviceId);
      if (!mounted || deviceId != _selectedId) return;
      setState(() {
        _config = cfg;
        _configLoading = false;
        _configError = null;
      });
    } on UnauthorizedException {
      _expire();
    } on ApiException catch (e) {
      if (mounted && deviceId == _selectedId) {
        setState(() {
          _configLoading = false;
          _configError = e.forbidden ? L.t('access_denied') : (e.notFound ? L.t('tv_unknown') : e.message);
        });
      }
    } catch (_) {
      if (mounted && deviceId == _selectedId) {
        setState(() {
          _configLoading = false;
          _configError = L.t('err_network');
        });
      }
    }
  }

  /// Shows "connecting" only if the link stays down for a moment (no banner flicker on blips).
  void _setLinkUp(bool up) {
    _liveConnected = up;
    _linkTroubleTimer?.cancel();
    if (up) {
      _linkTrouble = false;
      return;
    }
    _linkTroubleTimer = Timer(Duration(milliseconds: _snap == null ? 700 : 2500), () {
      if (mounted && !_liveConnected) setState(() => _linkTrouble = true);
    });
  }

  void _subscribe(String deviceId) {
    _sub?.cancel();
    _sub = null;
    _setLinkUp(false);
    _liveError = null;
    if (!widget.enableLiveStream) {
      _linkTroubleTimer?.cancel();
      return;
    }
    _sub = widget.api.subscribeLive(deviceId).listen((u) {
      if (!mounted || deviceId != _selectedId) return;
      switch (u) {
        case LiveState(:final snapshot):
          setState(() {
            _snap = snapshot;
            _setLinkUp(true);
            if (snapshot.serverNowMs > 0) _clockOffsetMs = snapshot.serverNowMs - DateTime.now().millisecondsSinceEpoch;
          });
          if (_pinned) RemoteNotifications.instance.showRemoteControlNotification(snapshot);
        case LiveTick(:final online, :final serverNowMs):
          final wasOnline = _snap?.online;
          setState(() {
            _snap = _snap?.copyWith(online: online, serverNowMs: serverNowMs);
            if (serverNowMs > 0) _clockOffsetMs = serverNowMs - DateTime.now().millisecondsSinceEpoch;
          });
          if (_pinned && _snap != null && wasOnline != online) {
            RemoteNotifications.instance.showRemoteControlNotification(_snap!);
          }
        case LiveConnection(:final connected):
          setState(() => _setLinkUp(connected));
        case LiveFatal(:final error):
          if (error is UnauthorizedException) {
            _expire();
          } else if (error is ApiException) {
            setState(
              () => _liveError = error.forbidden
                  ? L.t('access_denied')
                  : (error.notFound ? L.t('tv_unknown') : error.message),
            );
          }
      }
    });
  }

  // ---------------------------------------------------------------- commands

  void _toast(String msg) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
  }

  /// Sends one remote input. Keys may repeat; everything else is ignored while the same request runs.
  Future<bool> _send(String action, String value) async {
    final dev = _selectedId;
    if (dev == null) return false;
    final guardKey = action == 'key' ? null : '$action:$value';
    if (guardKey != null && !_inFlight.add(guardKey)) return false;
    try {
      await widget.api.sendInput(dev, action, value);
      return true;
    } on UnauthorizedException {
      _expire();
    } on ApiException catch (e) {
      if (!mounted) return false;
      if (e.tvOffline) {
        setState(() => _snap = _snap?.copyWith(online: false));
        _toast(L.t('err_tv_offline'));
      } else {
        _toast(L.t('err_command', {'msg': e.message}));
      }
    } catch (_) {
      if (mounted) _toast(L.t('err_network'));
    } finally {
      if (guardKey != null) _inFlight.remove(guardKey);
    }
    return false;
  }

  /// Text field / pasted link from the keyboard sheet.
  Future<bool> _submitText(String raw) async {
    final v = cleanRemoteText(raw);
    if (v.isEmpty) return false;
    switch (classifyInput(v)) {
      case LinkKind.youtube:
        final ok = await _send('video', extractYouTubeId(v)!);
        if (ok) _toast(L.t('sent_video'));
        return ok;
      case LinkKind.stream:
        return _sendLink(() => widget.api.castStream(v, deviceId: _selectedId), L.t('sent_stream'));
      case LinkKind.mediaLink:
        return _sendLink(() => widget.api.playLink(v), L.t('sent_link'));
      case LinkKind.text:
        if (v.length > kMaxTextLength) {
          _toast(L.t('err_text_too_long', {'max': kMaxTextLength}));
          return false;
        }
        final ok = await _send('text', v);
        if (ok) _toast(L.t('sent_text'));
        return ok;
    }
  }

  Future<bool> _sendLink(Future<SendResult> Function() op, String done) async {
    if (!_inFlight.add('link')) return false;
    try {
      await op();
      _toast(done);
      return true;
    } on UnauthorizedException {
      _expire();
    } on ApiException catch (e) {
      _toast(e.tvOffline ? L.t('err_tv_offline') : L.t('err_command', {'msg': e.message}));
    } catch (_) {
      _toast(L.t('err_network'));
    } finally {
      _inFlight.remove('link');
    }
    return false;
  }

  Future<void> _togglePin() async {
    if (_pinned) {
      setState(() => _pinned = false);
      await RemotePrefs.setBool(RemotePrefs.pinnedKey, false);
      await RemoteNotifications.instance.cancelRemoteControlNotification();
      return;
    }
    final granted = await RemoteNotifications.instance.requestPermission();
    if (!mounted) return;
    if (!granted) {
      _toast(L.t('notif_denied'));
      return;
    }
    setState(() => _pinned = true);
    await RemotePrefs.setBool(RemotePrefs.pinnedKey, true);
    final d = _device;
    await RemoteNotifications.instance.showRemoteControlNotification(
      _snap ?? TvLiveSnapshot(device: d?.device ?? '', name: d?.name ?? L.t('app_title'), online: d?.online ?? false),
    );
  }

  Future<void> _signOut() async {
    await RemoteNotifications.instance.cancelRemoteControlNotification();
    await widget.sso.logout();
    widget.onSignedOut();
  }

  void _openKeyboard() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _KeyboardSheet(send: _send, submit: _submitText, enabled: _selectedId != null),
    );
  }

  // ---------------------------------------------------------------- UI

  LinkState get _linkState {
    final waiting = widget.enableLiveStream && _sub != null && !_liveConnected;
    if (waiting && (_linkTrouble || _snap == null)) return LinkState.connecting;
    return _online ? LinkState.live : LinkState.offline;
  }

  Widget? _statusBanner() {
    final cs = Theme.of(context).colorScheme;
    Widget banner(
      String id,
      IconData icon,
      String title, {
      String? hint,
      Color? bg,
      Color? fg,
      Widget? action,
      bool busy = false,
    }) {
      final fore = fg ?? cs.onSecondaryContainer;
      return Card(
        key: ValueKey('status-$id'),
        color: bg ?? cs.secondaryContainer,
        shape: const RoundedRectangleBorder(borderRadius: Radii.mdAll),
        child: Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.sm, Space.md),
            child: Row(
              children: [
                busy
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5, color: fore),
                      )
                    : Icon(icon, color: fore),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: TextStyle(fontWeight: FontWeight.w600, color: fore)),
                      if (hint != null) ...[
                        const SizedBox(height: Space.xxs),
                        Text(hint, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fore)),
                      ],
                    ],
                  ),
                ),
                ?action,
              ],
            ),
          ),
        ),
      );
    }

    final dev = _selectedId;
    if (_liveError != null) {
      return banner(
        'error',
        Icons.block_rounded,
        _liveError!,
        bg: cs.errorContainer,
        fg: cs.onErrorContainer,
        action: dev == null
            ? null
            : TextButton(
                onPressed: () => setState(() => _subscribe(dev)),
                style: TextButton.styleFrom(foregroundColor: cs.onErrorContainer),
                child: Text(L.t('retry')),
              ),
      );
    }
    if (_linkState == LinkState.connecting) {
      return banner(
        'connecting',
        Icons.sync_rounded,
        _snap == null ? L.t('connecting') : L.t('reconnecting'),
        busy: true,
        action: dev == null || _snap == null
            ? null
            : TextButton(onPressed: () => setState(() => _subscribe(dev)), child: Text(L.t('reconnect'))),
      );
    }
    if ((_snap != null || !widget.enableLiveStream) && !_online) {
      return banner(
        'offline',
        Icons.tv_off_rounded,
        L.t('offline_title'),
        hint: L.t('offline_hint'),
        bg: cs.tertiaryContainer,
        fg: cs.onTertiaryContainer,
      );
    }
    return null;
  }

  Widget _deviceCard() {
    final theme = Theme.of(context);
    final sc = StatusColors.of(context);
    final color = _online ? sc.online : sc.offline;
    return Card(
      key: const Key('device-card'),
      child: Padding(
        padding: const EdgeInsets.all(Space.md),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: Radii.smAll),
              child: Icon(_online ? Icons.tv_rounded : Icons.tv_off_rounded, color: color),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _snap?.name ?? _device?.name ?? L.t('app_title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: Space.xxs),
                  Text(
                    !_online
                        ? L.t('tv_offline')
                        : (_snap != null && !_snap!.home && _snap!.foregroundLabel.isNotEmpty
                              ? L.t('now_in_app', {'app': _snap!.foregroundLabel})
                              : L.t('ready')),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _remotePanel() {
    final enabled = _selectedId != null;
    final banner = _statusBanner();
    final media = _snap?.media;
    const motion = Duration(milliseconds: 250);
    return ListView(
      key: const Key('remote-panel'),
      padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, Space.xl),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimatedSize(
                  duration: motion,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: AnimatedSwitcher(
                    duration: motion,
                    child: banner ?? const SizedBox(key: ValueKey('no-banner'), width: double.infinity),
                  ),
                ),
                AnimatedSwitcher(
                  duration: motion,
                  child: media != null
                      ? _NowPlayingCard(
                          key: const ValueKey('now-playing'),
                          media: media,
                          clockOffsetMs: _clockOffsetMs,
                          send: _send,
                        )
                      : _deviceCard(),
                ),
                const SizedBox(height: Space.lg),
                Wrap(
                  alignment: WrapAlignment.spaceEvenly,
                  runSpacing: Space.md,
                  spacing: Space.md,
                  children: [
                    PowerButton(enabled: enabled, onPower: () => _send('key', 'power')),
                    HoldRepeatButton(
                      key: const Key('key-back'),
                      enabled: enabled,
                      repeat: false,
                      icon: Icons.arrow_back_rounded,
                      label: L.t('back'),
                      onFire: () => _send('key', 'back'),
                    ),
                    HoldRepeatButton(
                      key: const Key('key-home'),
                      enabled: enabled,
                      repeat: false,
                      icon: Icons.home_rounded,
                      label: L.t('home'),
                      onFire: () => _send('key', 'home'),
                    ),
                    HoldRepeatButton(
                      key: const Key('key-menu'),
                      enabled: enabled,
                      repeat: false,
                      icon: Icons.menu_rounded,
                      label: L.t('menu'),
                      onFire: () => _send('key', 'menu'),
                    ),
                  ],
                ),
                const SizedBox(height: Space.lg),
                Center(
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: false,
                        icon: const Icon(Icons.gamepad_outlined),
                        label: Text(L.t('mode_dpad'), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: const Icon(Icons.touch_app_outlined),
                        label: Text(L.t('mode_touchpad'), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                    selected: {_touchpad},
                    onSelectionChanged: (s) {
                      Haptics.tick();
                      setState(() => _touchpad = s.first);
                      RemotePrefs.setString(RemotePrefs.padModeKey, _touchpad ? 'touch' : 'dpad');
                    },
                  ),
                ),
                const SizedBox(height: Space.lg),
                LayoutBuilder(
                  builder: (_, c) {
                    final size = c.maxWidth.clamp(200.0, 280.0);
                    return AnimatedSwitcher(
                      duration: motion,
                      child: _touchpad
                          ? SizedBox(
                              key: const ValueKey('pad-touch'),
                              width: c.maxWidth,
                              child: Touchpad(send: _send, enabled: enabled, height: size),
                            )
                          : Center(
                              key: const ValueKey('pad-dpad'),
                              child: DPad(send: _send, enabled: enabled, size: size),
                            ),
                    );
                  },
                ),
                const SizedBox(height: Space.xl),
                Wrap(
                  alignment: WrapAlignment.spaceEvenly,
                  runSpacing: Space.md,
                  spacing: Space.md,
                  children: [
                    HoldRepeatButton(
                      key: const Key('key-mute'),
                      enabled: enabled,
                      repeat: false,
                      icon: Icons.volume_off_rounded,
                      label: L.t('mute'),
                      onFire: () => _send('key', 'mute'),
                    ),
                    HoldRepeatButton(
                      key: const Key('key-volume_down'),
                      enabled: enabled,
                      icon: Icons.volume_down_rounded,
                      label: L.t('volume_down'),
                      onFire: () => _send('key', 'volume_down'),
                    ),
                    HoldRepeatButton(
                      key: const Key('key-volume_up'),
                      enabled: enabled,
                      icon: Icons.volume_up_rounded,
                      label: L.t('volume_up'),
                      onFire: () => _send('key', 'volume_up'),
                    ),
                    HoldRepeatButton(
                      key: const Key('key-keyboard'),
                      enabled: enabled,
                      repeat: false,
                      icon: Icons.keyboard_rounded,
                      label: L.t('keyboard'),
                      onFire: _openKeyboard,
                    ),
                  ],
                ),
                const SizedBox(height: Space.md),
                Wrap(
                  alignment: WrapAlignment.spaceEvenly,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: Space.md,
                  spacing: Space.sm,
                  children: [
                    HoldRepeatButton(
                      enabled: enabled,
                      size: 48,
                      iconSize: 22,
                      icon: Icons.fast_rewind_rounded,
                      label: L.t('rewind'),
                      onFire: () => _send('media', 'rew'),
                    ),
                    HoldRepeatButton(
                      enabled: enabled,
                      size: 48,
                      iconSize: 22,
                      repeat: false,
                      icon: Icons.skip_previous_rounded,
                      label: L.t('previous'),
                      onFire: () => _send('media', 'prev'),
                    ),
                    HoldRepeatButton(
                      key: const Key('key-play_pause'),
                      enabled: enabled,
                      filled: true,
                      repeat: false,
                      feel: KeyFeel.confirm,
                      size: 60,
                      iconSize: 30,
                      icon: (media?.playing ?? false) ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      label: L.t('play_pause'),
                      onFire: () => _send('media', 'toggle'),
                    ),
                    HoldRepeatButton(
                      enabled: enabled,
                      size: 48,
                      iconSize: 22,
                      repeat: false,
                      icon: Icons.skip_next_rounded,
                      label: L.t('next'),
                      onFire: () => _send('media', 'next'),
                    ),
                    HoldRepeatButton(
                      enabled: enabled,
                      size: 48,
                      iconSize: 22,
                      icon: Icons.fast_forward_rounded,
                      label: L.t('fast_forward'),
                      onFire: () => _send('media', 'ffwd'),
                    ),
                  ],
                ),
                const SizedBox(height: Space.lg),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: Space.sm,
                  runSpacing: Space.sm,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.search_rounded, size: 18),
                      label: Text(L.t('search')),
                      onPressed: enabled
                          ? () {
                              Haptics.tap();
                              _send('key', 'search');
                            }
                          : null,
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.settings_rounded, size: 18),
                      label: Text(L.t('settings')),
                      onPressed: enabled
                          ? () {
                              Haptics.tap();
                              _send('key', 'settings');
                            }
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _appsPanel() {
    final cfg = _config;
    final dev = _selectedId;
    final fg = _snap?.foregroundPackage ?? '';
    const grid = SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 200,
      mainAxisSpacing: Space.md,
      crossAxisSpacing: Space.md,
      childAspectRatio: 16 / 12,
    );
    final children = <Widget>[];
    if (cfg == null && (_configLoading || (dev != null && _configError == null))) {
      children.add(
        GridView.builder(
          key: const Key('apps-loading'),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: grid,
          itemCount: 6,
          itemBuilder: (_, _) => const _SkeletonTile(),
        ),
      );
    } else if (cfg == null && _configError != null) {
      children.add(
        StatusView(
          icon: Icons.error_outline_rounded,
          tone: StatusTone.error,
          compact: true,
          title: L.t('apps_error_title'),
          message: _configError,
          action: FilledButton.tonalIcon(
            onPressed: dev == null ? null : () => _loadConfig(dev),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(L.t('retry')),
          ),
        ),
      );
    } else {
      final apps = cfg?.apps ?? const <TvAppItem>[];
      final inputs = cfg?.inputs ?? const <TvInput>[];
      final sc = StatusColors.of(context);
      if (inputs.isNotEmpty) {
        children.addAll([
          SectionHeader(L.t('inputs')),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: inputs
                .map(
                  (inp) => ActionChip(
                    avatar: Icon(
                      Icons.settings_input_hdmi_rounded,
                      size: 18,
                      color: inp.connected ? sc.online : null,
                    ),
                    label: Text(inp.label),
                    onPressed: dev == null
                        ? null
                        : () async {
                            Haptics.confirm();
                            if (await _send('input', inp.id)) _toast(L.t('switching_input', {'input': inp.label}));
                          },
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: Space.lg),
        ]);
      }
      if (apps.isEmpty) {
        children.add(
          StatusView(
            icon: Icons.apps_rounded,
            compact: true,
            title: L.t('no_apps_title'),
            message: L.t('no_apps'),
            action: OutlinedButton.icon(
              onPressed: dev == null ? null : () => _loadConfig(dev),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(L.t('refresh')),
            ),
          ),
        );
      } else {
        children.addAll([
          SectionHeader(L.t('apps_count', {'count': apps.length})),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: grid,
            itemCount: apps.length,
            itemBuilder: (_, i) => _AppTile(
              app: apps[i],
              deviceId: dev ?? '',
              headers: widget.api.authHeaders,
              running: apps[i].packageName == fg,
              onTap: dev == null
                  ? null
                  : () async {
                      Haptics.confirm();
                      if (await _send('launch', apps[i].packageName)) _toast(L.t('launching', {'app': apps[i].label}));
                    },
            ),
          ),
        ]);
      }
    }
    return RefreshIndicator(
      onRefresh: () async {
        if (dev != null) await _loadConfig(dev, quiet: true);
      },
      child: ListView(
        key: const Key('apps-panel'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, Space.xl),
        children: children,
      ),
    );
  }

  Widget _partyPanel() => PartyPanel(
    api: widget.api,
    onUnauthorized: _expire,
    hostName: widget.session.displayName ?? '',
    pollEvery: widget.partyPollEvery,
  );

  Widget _noDevices() {
    final failed = _devicesError != null;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        StatusView(
          icon: failed ? Icons.cloud_off_rounded : Icons.tv_rounded,
          tone: failed ? StatusTone.error : StatusTone.neutral,
          title: _devicesError ?? L.t('no_tvs_title'),
          message: failed ? L.t('err_network') : L.t('no_tvs_hint'),
          action: FilledButton.icon(
            key: const Key('reload-devices'),
            onPressed: _loadDevices,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(failed ? L.t('retry') : L.t('refresh')),
          ),
        ),
      ],
    );
  }

  Widget _title() {
    final d = _device;
    final sc = StatusColors.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 380;
    if (d == null) return Text(L.t('app_title'));
    final name = Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis);
    final pill = ConnectionPill(state: _linkState, showLabel: !narrow);
    if (_devices.length < 2) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: name),
          const SizedBox(width: Space.sm),
          pill,
        ],
      );
    }
    return PopupMenuButton<String>(
      tooltip: L.t('choose_tv'),
      initialValue: _selectedId,
      onSelected: (v) {
        if (v != _selectedId) {
          Haptics.tick();
          _select(v);
        }
      },
      itemBuilder: (_) => _devices.map((dev) {
        final online = dev.device == _selectedId ? _online : dev.online;
        return PopupMenuItem(
          value: dev.device,
          child: Row(
            children: [
              Icon(Icons.circle, size: 10, color: online ? sc.online : sc.offline),
              const SizedBox(width: Space.md),
              Expanded(child: Text(dev.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: Space.sm),
              Text(
                online ? L.t('tv_online') : L.t('tv_offline'),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        );
      }).toList(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: name),
          const Icon(Icons.arrow_drop_down_rounded),
          const SizedBox(width: Space.xs),
          pill,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isTablet = width >= kTabletBreakpoint;
    final hasDevice = _selectedId != null;
    const motion = Duration(milliseconds: 200);
    Widget body;
    if (_loadingDevices && _devices.isEmpty) {
      body = Center(child: CircularProgressIndicator(semanticsLabel: L.t('loading')));
    } else if (!hasDevice && !(isTablet ? _sideTab == 1 : _phoneTab == 2)) {
      body = RefreshIndicator(onRefresh: _loadDevices, child: _noDevices());
    } else if (isTablet) {
      body = Row(
        children: [
          SizedBox(
            width: (width * 0.45).clamp(360.0, 520.0),
            child: hasDevice ? _remotePanel() : _noDevices(),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.xs),
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: 0, icon: const Icon(Icons.apps_rounded), label: Text(L.t('tab_apps'))),
                      ButtonSegment(
                        value: 1,
                        icon: const Icon(Icons.celebration_rounded),
                        label: Text(L.t('tab_party')),
                      ),
                    ],
                    selected: {_sideTab},
                    onSelectionChanged: (s) {
                      Haptics.tick();
                      setState(() => _sideTab = s.first);
                    },
                  ),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: motion,
                    child: KeyedSubtree(
                      key: ValueKey('side-$_sideTab'),
                      child: _sideTab == 0 ? (hasDevice ? _appsPanel() : _noDevices()) : _partyPanel(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    } else {
      body = AnimatedSwitcher(
        duration: motion,
        child: KeyedSubtree(
          key: ValueKey('tab-$_phoneTab'),
          child: switch (_phoneTab) {
            0 => _remotePanel(),
            1 => _appsPanel(),
            _ => _partyPanel(),
          },
        ),
      );
    }

    return PopScope(
      // On a phone, Back from Apps / Party returns to the remote before leaving the app.
      canPop: isTablet || _phoneTab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _phoneTab != 0) setState(() => _phoneTab = 0);
      },
      child: Scaffold(
        appBar: AppBar(
          title: _title(),
          actions: [
            IconButton(
              key: const Key('pin-notification'),
              icon: AnimatedSwitcher(
                duration: motion,
                child: Icon(
                  _pinned ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
                  key: ValueKey(_pinned),
                ),
              ),
              isSelected: _pinned,
              tooltip: _pinned ? L.t('notif_unpin') : L.t('notif_pin'),
              onPressed: hasDevice ? _togglePin : null,
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (v) {
                if (v == 'refresh') {
                  _loadDevices();
                  final dev = _selectedId;
                  if (dev != null) _loadConfig(dev, quiet: true);
                } else if (v == 'appearance') {
                  showAppearanceSheet(context);
                } else if (v == 'signout') {
                  _signOut();
                }
              },
              itemBuilder: (_) => [
                if ((widget.session.email ?? '').isNotEmpty)
                  PopupMenuItem<String>(
                    enabled: false,
                    child: ListTile(
                      leading: const Icon(Icons.account_circle_outlined),
                      title: Text(
                        L.t('signed_in_as', {'email': widget.session.email}),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                PopupMenuItem(
                  value: 'refresh',
                  child: ListTile(leading: const Icon(Icons.refresh_rounded), title: Text(L.t('refresh'))),
                ),
                PopupMenuItem(
                  value: 'appearance',
                  child: ListTile(
                    leading: const Icon(Icons.palette_outlined),
                    title: Text(M3eStrings.of(context).tr('appearance')),
                  ),
                ),
                PopupMenuItem(
                  value: 'signout',
                  child: ListTile(leading: const Icon(Icons.logout_rounded), title: Text(L.t('sign_out'))),
                ),
              ],
            ),
          ],
        ),
        body: SafeArea(top: false, bottom: isTablet, child: body),
        bottomNavigationBar: isTablet
            ? null
            : NavigationBar(
                selectedIndex: _phoneTab,
                onDestinationSelected: (i) {
                  if (i != _phoneTab) Haptics.tick();
                  setState(() => _phoneTab = i);
                },
                destinations: [
                  NavigationDestination(
                    icon: const Icon(Icons.settings_remote_outlined),
                    selectedIcon: const Icon(Icons.settings_remote),
                    label: L.t('tab_remote'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.apps_outlined),
                    selectedIcon: const Icon(Icons.apps),
                    label: L.t('tab_apps'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.celebration_outlined),
                    selectedIcon: const Icon(Icons.celebration),
                    label: L.t('tab_party'),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Artwork, title and a live progress bar (drag to seek when the app allows it).
class _NowPlayingCard extends StatefulWidget {
  const _NowPlayingCard({super.key, required this.media, required this.clockOffsetMs, required this.send});
  final TvMedia media;
  final int clockOffsetMs;
  final RemoteSend send;

  @override
  State<_NowPlayingCard> createState() => _NowPlayingCardState();
}

class _NowPlayingCardState extends State<_NowPlayingCard> {
  Timer? _tick;
  double? _drag;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant _NowPlayingCard old) {
    super.didUpdateWidget(old);
    _syncTicker();
  }

  void _syncTicker() {
    final want = widget.media.playing && widget.media.durationMs > 0;
    if (want && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!want) {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  static String _fmt(int ms) {
    final s = (ms / 1000).floor();
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
    return '${h > 0 ? '$h:' : ''}$mm:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.media;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final pos = m.positionAtServerTime(DateTime.now().millisecondsSinceEpoch + widget.clockOffsetMs);
    final dur = m.durationMs;
    final shown = (_drag ?? pos.toDouble()).clamp(0.0, dur > 0 ? dur.toDouble() : 0.0);
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      color: cs.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.xs),
        child: Column(
          children: [
            Row(
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: ArtworkBox(key: ValueKey(m.artwork), url: m.artwork, size: 64),
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    layoutBuilder: (current, previous) =>
                        Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                    child: Column(
                      key: ValueKey('${m.title}|${m.artist}'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          L.t('now_playing').toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const SizedBox(height: Space.xxs),
                        Text(
                          m.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        if (m.artist.isNotEmpty)
                          Text(
                            m.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: Space.xs),
                Icon(
                  m.playing ? Icons.graphic_eq_rounded : Icons.pause_rounded,
                  color: m.playing ? cs.primary : cs.onSurfaceVariant,
                ),
              ],
            ),
            if (dur > 0) ...[
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  thumbShape: RoundSliderThumbShape(enabledThumbRadius: m.canSeek ? 7 : 0),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
                ),
                child: Slider(
                  value: shown,
                  max: dur.toDouble(),
                  semanticFormatterCallback: (v) => '${L.t('playback_position')} ${_fmt(v.round())} / ${_fmt(dur)}',
                  onChanged: m.canSeek ? (v) => setState(() => _drag = v) : null,
                  onChangeEnd: m.canSeek
                      ? (v) {
                          Haptics.tap();
                          setState(() => _drag = null);
                          widget.send('media', 'seek:${v.round()}');
                        }
                      : null,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.sm),
                child: Row(
                  children: [
                    Text(_fmt(shown.round()), style: timeStyle),
                    const Spacer(),
                    Text(_fmt(dur), style: timeStyle),
                  ],
                ),
              ),
            ] else
              const SizedBox(height: Space.sm),
          ],
        ),
      ),
    );
  }
}

/// Grey placeholder tile while the app list loads.
class _SkeletonTile extends StatefulWidget {
  const _SkeletonTile();

  @override
  State<_SkeletonTile> createState() => _SkeletonTileState();
}

class _SkeletonTileState extends State<_SkeletonTile> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FadeTransition(
      opacity: Tween(begin: 0.45, end: 1.0).animate(_c),
      child: DecoratedBox(
        decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: Radii.mdAll),
      ),
    );
  }
}

class _AppTile extends StatefulWidget {
  const _AppTile({required this.app, required this.deviceId, required this.headers, required this.running, this.onTap});
  final TvAppItem app;
  final String deviceId;
  final Map<String, String> headers;
  final bool running;
  final VoidCallback? onTap;

  @override
  State<_AppTile> createState() => _AppTileState();
}

class _AppTileState extends State<_AppTile> {
  bool _pressed = false;

  Widget _fallback(BuildContext context) {
    final icon = widget.app.iconDataUrl;
    if (icon != null) {
      try {
        final bytes = base64Decode(icon.substring(icon.indexOf(',') + 1));
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
          ),
        );
      } catch (_) {}
    }
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Text(
        widget.app.label.isEmpty ? '?' : widget.app.label.characters.first.toUpperCase(),
        style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700),
      ),
    );
  }

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final running = widget.running;
    return Semantics(
      button: true,
      selected: running,
      label: running ? '${app.label}, ${L.t('running')}' : app.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1,
        duration: const Duration(milliseconds: 100),
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: Radii.mdAll,
            side: BorderSide(color: running ? cs.primary : cs.outlineVariant, width: running ? 2 : 1),
          ),
          child: InkWell(
            onTap: widget.onTap,
            onHighlightChanged: _setPressed,
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: cs.surfaceContainerHighest),
                      app.bannerTag.isNotEmpty && widget.deviceId.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: app.bannerUrl(widget.deviceId),
                              httpHeaders: widget.headers,
                              fit: BoxFit.cover,
                              fadeInDuration: const Duration(milliseconds: 200),
                              placeholder: (c, _) => _fallback(c),
                              errorWidget: (c, _, _) => _fallback(c),
                            )
                          : _fallback(context),
                      if (running)
                        Positioned(
                          top: Space.sm,
                          left: Space.sm,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.xxs),
                            decoration: BoxDecoration(color: cs.primary, borderRadius: Radii.smAll),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.play_arrow_rounded, size: 14, color: cs.onPrimary),
                                const SizedBox(width: Space.xxs),
                                Text(
                                  L.t('running'),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: cs.onPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.sm + 2, vertical: Space.sm),
                  child: Text(
                    app.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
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

/// Keyboard sheet: text for the focused TV field, Delete/Enter keys, or a pasted link.
class _KeyboardSheet extends StatefulWidget {
  const _KeyboardSheet({required this.send, required this.submit, required this.enabled});
  final RemoteSend send;
  final Future<bool> Function(String) submit;
  final bool enabled;

  @override
  State<_KeyboardSheet> createState() => _KeyboardSheetState();
}

class _KeyboardSheetState extends State<_KeyboardSheet> {
  final _ctrl = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy || _ctrl.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final ok = await widget.submit(_ctrl.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) _ctrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    void key(String k) {
      Haptics.tap();
      widget.send('key', k);
    }

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.keyboard_rounded, color: theme.colorScheme.primary),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(L.t('keyboard_title'), style: theme.textTheme.titleMedium),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Space.md),
              TextField(
                key: const Key('keyboard-field'),
                controller: _ctrl,
                autofocus: true,
                enabled: widget.enabled,
                maxLength: 500,
                minLines: 1,
                maxLines: 3,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.send,
                decoration: InputDecoration(
                  hintText: L.t('keyboard_hint'),
                  suffixIcon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    child: _busy
                        ? const Padding(
                            key: ValueKey('busy'),
                            padding: EdgeInsets.all(Space.md + 2),
                            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                          )
                        : IconButton(
                            key: const Key('keyboard-send'),
                            tooltip: L.t('send'),
                            color: theme.colorScheme.primary,
                            icon: const Icon(Icons.send_rounded),
                            onPressed: widget.enabled ? _go : null,
                          ),
                  ),
                ),
                onSubmitted: (_) => _go(),
              ),
              const SizedBox(height: Space.xs),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('keyboard-del'),
                      onPressed: widget.enabled ? () => key('del') : null,
                      icon: const Icon(Icons.backspace_outlined),
                      label: Text(L.t('backspace'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('keyboard-enter'),
                      onPressed: widget.enabled ? () => key('enter') : null,
                      icon: const Icon(Icons.keyboard_return_rounded),
                      label: Text(L.t('enter'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
