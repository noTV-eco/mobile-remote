import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/remote_api.dart';
import '../auth/sso_client.dart';
import '../i18n/strings.dart';
import '../models/remote_models.dart';
import '../services/remote_notifications.dart';
import 'party_panel.dart';
import 'remote_pad.dart';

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
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // Stop the live stream in the background (the TV reports faster while remotes watch).
      _sub?.cancel();
      _sub = null;
      _liveConnected = false;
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

  void _subscribe(String deviceId) {
    _sub?.cancel();
    _sub = null;
    _liveConnected = false;
    _liveError = null;
    if (!widget.enableLiveStream) return;
    _sub = widget.api.subscribeLive(deviceId).listen((u) {
      if (!mounted || deviceId != _selectedId) return;
      switch (u) {
        case LiveState(:final snapshot):
          setState(() {
            _snap = snapshot;
            _liveConnected = true;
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
          setState(() => _liveConnected = connected);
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
    unawaited(HapticFeedback.selectionClick());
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
      showDragHandle: true,
      builder: (_) => _KeyboardSheet(send: _send, submit: _submitText, enabled: _selectedId != null),
    );
  }

  // ---------------------------------------------------------------- UI

  Widget? _statusBanner() {
    final cs = Theme.of(context).colorScheme;
    Widget banner(IconData icon, String title, [String? hint, Color? color]) => Card(
      key: const Key('status-banner'),
      color: (color ?? cs.secondaryContainer),
      child: ListTile(
        leading: Icon(icon),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: hint != null ? Text(hint) : null,
      ),
    );
    if (_liveError != null) return banner(Icons.block_rounded, _liveError!, null, cs.errorContainer);
    if (widget.enableLiveStream && _sub != null && !_liveConnected) {
      return banner(Icons.sync_rounded, _snap == null ? L.t('connecting') : L.t('reconnecting'));
    }
    if ((_snap != null || !widget.enableLiveStream) && !_online) {
      return banner(Icons.tv_off_rounded, L.t('offline_title'), L.t('offline_hint'), cs.tertiaryContainer);
    }
    return null;
  }

  Widget _remotePanel() {
    final enabled = _selectedId != null;
    final banner = _statusBanner();
    final media = _snap?.media;
    return ListView(
      key: const Key('remote-panel'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?banner,
                if (media != null)
                  _NowPlayingCard(media: media, clockOffsetMs: _clockOffsetMs, send: _send)
                else
                  Card(
                    child: ListTile(
                      leading: Icon(Icons.tv_rounded, color: _online ? Colors.green : Theme.of(context).disabledColor),
                      title: Text(_snap?.name ?? _device?.name ?? L.t('app_title')),
                      subtitle: Text(
                        !_online
                            ? L.t('tv_offline')
                            : (_snap != null && !_snap!.home && _snap!.foregroundLabel.isNotEmpty
                                  ? L.t('now_in_app', {'app': _snap!.foregroundLabel})
                                  : L.t('ready')),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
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
                const SizedBox(height: 16),
                Center(
                  child: SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                        value: false,
                        icon: const Icon(Icons.gamepad_outlined),
                        label: Text(L.t('mode_dpad')),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: const Icon(Icons.touch_app_outlined),
                        label: Text(L.t('mode_touchpad')),
                      ),
                    ],
                    selected: {_touchpad},
                    onSelectionChanged: (s) {
                      setState(() => _touchpad = s.first);
                      RemotePrefs.setString(RemotePrefs.padModeKey, _touchpad ? 'touch' : 'dpad');
                    },
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: LayoutBuilder(
                    builder: (_, c) {
                      final size = c.maxWidth.clamp(200.0, 280.0);
                      return _touchpad
                          ? SizedBox(
                              width: c.maxWidth,
                              child: Touchpad(send: _send, enabled: enabled, height: size),
                            )
                          : DPad(send: _send, enabled: enabled, size: size);
                    },
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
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
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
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
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.search_rounded, size: 18),
                      label: Text(L.t('search')),
                      onPressed: enabled ? () => _send('key', 'search') : null,
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.settings_rounded, size: 18),
                      label: Text(L.t('settings')),
                      onPressed: enabled ? () => _send('key', 'settings') : null,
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
    final theme = Theme.of(context);
    final cfg = _config;
    final dev = _selectedId;
    final fg = _snap?.foregroundPackage ?? '';
    final children = <Widget>[];
    if (cfg == null && _configLoading) {
      children.add(
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    } else if (cfg == null && _configError != null) {
      children.addAll([
        const SizedBox(height: 24),
        const Icon(Icons.error_outline, size: 40),
        const SizedBox(height: 8),
        Text(_configError!, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        Center(
          child: FilledButton.tonal(onPressed: dev == null ? null : () => _loadConfig(dev), child: Text(L.t('retry'))),
        ),
      ]);
    } else {
      final apps = cfg?.apps ?? const <TvAppItem>[];
      final inputs = cfg?.inputs ?? const <TvInput>[];
      if (inputs.isNotEmpty) {
        children.addAll([
          Text(L.t('inputs'), style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: inputs
                .map(
                  (inp) => ActionChip(
                    avatar: Icon(
                      Icons.settings_input_hdmi_rounded,
                      size: 18,
                      color: inp.connected ? Colors.green : null,
                    ),
                    label: Text(inp.label),
                    onPressed: dev == null
                        ? null
                        : () async {
                            if (await _send('input', inp.id)) _toast(L.t('switching_input', {'input': inp.label}));
                          },
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 16),
        ]);
      }
      children.addAll([
        Text(L.t('apps_count', {'count': apps.length}), style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
      ]);
      if (apps.isEmpty) {
        children.add(Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(L.t('no_apps'))));
      } else {
        children.add(
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 16 / 11,
            ),
            itemCount: apps.length,
            itemBuilder: (_, i) => _AppTile(
              app: apps[i],
              deviceId: dev ?? '',
              headers: widget.api.authHeaders,
              running: apps[i].packageName == fg,
              onTap: dev == null
                  ? null
                  : () async {
                      if (await _send('launch', apps[i].packageName)) _toast(L.t('launching', {'app': apps[i].label}));
                    },
            ),
          ),
        );
      }
    }
    return RefreshIndicator(
      onRefresh: () async {
        if (dev != null) await _loadConfig(dev, quiet: true);
      },
      child: ListView(key: const Key('apps-panel'), padding: const EdgeInsets.all(14), children: children),
    );
  }

  Widget _partyPanel() => PartyPanel(
    api: widget.api,
    onUnauthorized: _expire,
    hostName: widget.session.displayName ?? '',
    pollEvery: widget.partyPollEvery,
  );

  Widget _noDevices() {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 40),
        Icon(
          _devicesError != null ? Icons.cloud_off_rounded : Icons.tv_rounded,
          size: 56,
          color: theme.colorScheme.primary,
        ),
        const SizedBox(height: 12),
        Text(
          _devicesError ?? L.t('no_tvs_title'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (_devicesError == null) ...[
          const SizedBox(height: 8),
          Text(L.t('no_tvs_hint'), textAlign: TextAlign.center),
        ],
        const SizedBox(height: 18),
        Center(
          child: FilledButton.icon(
            key: const Key('reload-devices'),
            onPressed: _loadDevices,
            icon: const Icon(Icons.refresh),
            label: Text(_devicesError != null ? L.t('retry') : L.t('refresh')),
          ),
        ),
      ],
    );
  }

  Widget _title() {
    final d = _device;
    Widget label(TvDevice dev) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.circle,
          size: 10,
          color: (dev.device == _selectedId ? _online : dev.online) ? Colors.green : Colors.grey,
        ),
        const SizedBox(width: 8),
        Flexible(child: Text(dev.name, overflow: TextOverflow.ellipsis)),
      ],
    );
    if (d == null) return Text(L.t('app_title'));
    if (_devices.length < 2) return label(d);
    return PopupMenuButton<String>(
      tooltip: L.t('choose_tv'),
      initialValue: _selectedId,
      onSelected: (v) {
        if (v != _selectedId) _select(v);
      },
      itemBuilder: (_) => _devices
          .map(
            (dev) => PopupMenuItem(
              value: dev.device,
              child: Row(
                children: [
                  Expanded(child: label(dev)),
                  Text(dev.online ? L.t('tv_online') : L.t('tv_offline'), style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
          )
          .toList(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: label(d)),
          const Icon(Icons.arrow_drop_down),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTablet = MediaQuery.sizeOf(context).width >= kTabletBreakpoint;
    final hasDevice = _selectedId != null;
    Widget body;
    if (_loadingDevices && _devices.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (!hasDevice && !(isTablet ? _sideTab == 1 : _phoneTab == 2)) {
      body = RefreshIndicator(onRefresh: _loadDevices, child: _noDevices());
    } else if (isTablet) {
      body = Row(
        children: [
          SizedBox(
            width: (MediaQuery.sizeOf(context).width * 0.45).clamp(360.0, 520.0),
            child: hasDevice ? _remotePanel() : _noDevices(),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                  child: SegmentedButton<int>(
                    segments: [
                      ButtonSegment(value: 0, icon: const Icon(Icons.apps_rounded), label: Text(L.t('tab_apps'))),
                      ButtonSegment(
                        value: 1,
                        icon: const Icon(Icons.celebration_rounded),
                        label: Text(L.t('tab_party')),
                      ),
                    ],
                    selected: {_sideTab},
                    onSelectionChanged: (s) => setState(() => _sideTab = s.first),
                  ),
                ),
                Expanded(child: _sideTab == 0 ? (hasDevice ? _appsPanel() : _noDevices()) : _partyPanel()),
              ],
            ),
          ),
        ],
      );
    } else {
      body = switch (_phoneTab) {
        0 => _remotePanel(),
        1 => _appsPanel(),
        _ => _partyPanel(),
      };
    }

    return Scaffold(
      appBar: AppBar(
        title: _title(),
        actions: [
          IconButton(
            key: const Key('pin-notification'),
            icon: Icon(_pinned ? Icons.notifications_active_rounded : Icons.notifications_none_rounded),
            tooltip: _pinned ? L.t('notif_unpin') : L.t('notif_pin'),
            onPressed: hasDevice ? _togglePin : null,
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'refresh') {
                _loadDevices();
                final dev = _selectedId;
                if (dev != null) _loadConfig(dev, quiet: true);
              } else if (v == 'signout') {
                _signOut();
              }
            },
            itemBuilder: (_) => [
              if ((widget.session.email ?? '').isNotEmpty)
                PopupMenuItem<String>(
                  enabled: false,
                  child: Text(L.t('signed_in_as', {'email': widget.session.email})),
                ),
              PopupMenuItem(
                value: 'refresh',
                child: ListTile(leading: const Icon(Icons.refresh), title: Text(L.t('refresh'))),
              ),
              PopupMenuItem(
                value: 'signout',
                child: ListTile(leading: const Icon(Icons.logout), title: Text(L.t('sign_out'))),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(child: body),
      bottomNavigationBar: isTablet
          ? null
          : NavigationBar(
              selectedIndex: _phoneTab,
              onDestinationSelected: (i) => setState(() => _phoneTab = i),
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
    );
  }
}

/// Artwork, title and a live progress bar (drag to seek when the app allows it).
class _NowPlayingCard extends StatefulWidget {
  const _NowPlayingCard({required this.media, required this.clockOffsetMs, required this.send});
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
    final pos = m.positionAtServerTime(DateTime.now().millisecondsSinceEpoch + widget.clockOffsetMs);
    final dur = m.durationMs;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: m.artwork.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: m.artwork,
                          width: 56,
                          height: 56,
                          fit: BoxFit.cover,
                          errorWidget: (_, _, _) =>
                              const SizedBox(width: 56, height: 56, child: Icon(Icons.music_note)),
                        )
                      : SizedBox(
                          width: 56,
                          height: 56,
                          child: Icon(m.playing ? Icons.play_circle : Icons.pause_circle, size: 36),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (m.artist.isNotEmpty)
                        Text(m.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
              ],
            ),
            if (dur > 0)
              Row(
                children: [
                  Text(_fmt((_drag ?? pos.toDouble()).round()), style: theme.textTheme.labelSmall),
                  Expanded(
                    child: Slider(
                      value: (_drag ?? pos.toDouble()).clamp(0, dur.toDouble()),
                      max: dur.toDouble(),
                      onChanged: m.canSeek ? (v) => setState(() => _drag = v) : null,
                      onChangeEnd: m.canSeek
                          ? (v) {
                              setState(() => _drag = null);
                              widget.send('media', 'seek:${v.round()}');
                            }
                          : null,
                    ),
                  ),
                  Text(_fmt(dur), style: theme.textTheme.labelSmall),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _AppTile extends StatelessWidget {
  const _AppTile({required this.app, required this.deviceId, required this.headers, required this.running, this.onTap});
  final TvAppItem app;
  final String deviceId;
  final Map<String, String> headers;
  final bool running;
  final VoidCallback? onTap;

  Widget _fallback(BuildContext context) {
    final icon = app.iconDataUrl;
    if (icon != null) {
      try {
        final bytes = base64Decode(icon.substring(icon.indexOf(',') + 1));
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
          ),
        );
      } catch (_) {}
    }
    return Center(child: Icon(Icons.apps_rounded, size: 32, color: Theme.of(context).colorScheme.onSurfaceVariant));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: running ? cs.primary : cs.outlineVariant, width: running ? 2 : 1),
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          children: [
            Expanded(
              child: app.bannerTag.isNotEmpty && deviceId.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: app.bannerUrl(deviceId),
                      httpHeaders: headers,
                      fit: BoxFit.cover,
                      width: double.infinity,
                      errorWidget: (c, _, _) => _fallback(c),
                    )
                  : _fallback(context),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                children: [
                  if (running) ...[
                    Icon(Icons.play_arrow_rounded, size: 14, color: cs.primary),
                    const SizedBox(width: 2),
                  ],
                  Expanded(
                    child: Text(
                      app.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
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
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(L.t('keyboard_title'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          TextField(
            key: const Key('keyboard-field'),
            controller: _ctrl,
            autofocus: true,
            enabled: widget.enabled,
            maxLength: 500,
            textInputAction: TextInputAction.send,
            decoration: InputDecoration(
              hintText: L.t('keyboard_hint'),
              border: const OutlineInputBorder(),
              suffixIcon: _busy
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : IconButton(
                      key: const Key('keyboard-send'),
                      tooltip: L.t('send'),
                      icon: const Icon(Icons.send_rounded),
                      onPressed: _go,
                    ),
            ),
            onSubmitted: (_) => _go(),
          ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: widget.enabled ? () => widget.send('key', 'del') : null,
                  icon: const Icon(Icons.backspace_outlined),
                  label: Text(L.t('backspace')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: widget.enabled ? () => widget.send('key', 'enter') : null,
                  icon: const Icon(Icons.keyboard_return_rounded),
                  label: Text(L.t('enter')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
