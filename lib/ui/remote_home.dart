import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/remote_api.dart';
import '../auth/sso_client.dart';
import '../models/remote_models.dart';
import '../services/remote_notifications.dart';

class RemoteHomeScreen extends StatefulWidget {
  const RemoteHomeScreen({
    super.key,
    required this.api,
    required this.sso,
    required this.session,
    required this.onSignedOut,
    this.enableLiveStream = true,
  });

  final RemoteApi api;
  final SsoClient sso;
  final SessionInfo session;
  final VoidCallback onSignedOut;
  final bool enableLiveStream;

  @override
  State<RemoteHomeScreen> createState() => _RemoteHomeScreenState();
}

class _RemoteHomeScreenState extends State<RemoteHomeScreen> {
  List<TvDevice> _devices = const [];
  String? _selectedId;
  TvLiveSnapshot _snap = const TvLiveSnapshot();
  StreamSubscription<TvLiveSnapshot>? _sub;
  final _textCtrl = TextEditingController();
  int _phoneTab = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    RemoteNotifications.instance.onAction = (act) async {
      final dev = _selectedId;
      if (dev == null) return;
      switch (act) {
        case 'play_pause':
          await _cmd('key', 'play_pause');
        case 'mute':
          await _cmd('key', 'mute');
        case 'vol_down':
          await _cmd('key', 'volume_down');
        case 'vol_up':
          await _cmd('key', 'volume_up');
      }
    };
    _loadDevices();
  }

  Future<void> _loadDevices() async {
    setState(() => _loading = true);
    try {
      final list = await widget.api.listDevices();
      if (!mounted) return;
      setState(() {
        _devices = list;
        _selectedId = _selectedId ?? (list.isNotEmpty ? list.first.device : null);
        _loading = false;
      });
      if (_selectedId != null && widget.enableLiveStream) {
        _subscribe(_selectedId!);
      }
    } on UnauthorizedException {
      await widget.sso.logout();
      widget.onSignedOut();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _subscribe(String deviceId) {
    _sub?.cancel();
    _sub = widget.api.subscribeLive(deviceId).listen((snap) {
      if (mounted) setState(() => _snap = snap);
      RemoteNotifications.instance.showRemoteControlNotification(snap);
    });
  }

  Future<void> _cmd(String action, String value) async {
    final dev = _selectedId;
    if (dev == null) return;
    await HapticFeedback.lightImpact();
    try {
      await widget.api.sendInput(dev, action, value);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Widget _dpadAndTransport() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_snap.nowTitle.isNotEmpty)
          Card(
            child: ListTile(
              leading: Icon(_snap.nowPlaying ? Icons.play_circle : Icons.pause_circle, size: 32),
              title: Text(_snap.nowTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(_snap.nowArtist, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Text(_snap.online ? 'ONLINE' : 'OFFLINE', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          )
        else
          Card(
            child: ListTile(
              leading: Icon(Icons.tv_rounded, color: _snap.online ? Colors.green : Colors.grey),
              title: Text(_snap.name),
              subtitle: Text(_snap.online ? 'Connected & ready' : 'TV offline'),
            ),
          ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton.filledTonal(icon: const Icon(Icons.power_settings_new), onPressed: () => _cmd('key', 'power')),
            IconButton.filledTonal(icon: const Icon(Icons.arrow_back), onPressed: () => _cmd('key', 'back')),
            IconButton.filledTonal(icon: const Icon(Icons.home_outlined), onPressed: () => _cmd('key', 'home')),
            IconButton.filledTonal(icon: const Icon(Icons.menu), onPressed: () => _cmd('key', 'menu')),
          ],
        ),
        const SizedBox(height: 18),
        Center(
          child: SizedBox(
            width: 220,
            height: 220,
            child: Card(
              shape: const CircleBorder(),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(iconSize: 36, icon: const Icon(Icons.keyboard_arrow_up), onPressed: () => _cmd('key', 'up')),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(iconSize: 36, icon: const Icon(Icons.keyboard_arrow_left), onPressed: () => _cmd('key', 'left')),
                      FilledButton(
                        style: FilledButton.styleFrom(shape: const CircleBorder(), padding: const EdgeInsets.all(20)),
                        onPressed: () => _cmd('key', 'ok'),
                        child: const Text('OK'),
                      ),
                      IconButton(iconSize: 36, icon: const Icon(Icons.keyboard_arrow_right), onPressed: () => _cmd('key', 'right')),
                    ],
                  ),
                  IconButton(iconSize: 36, icon: const Icon(Icons.keyboard_arrow_down), onPressed: () => _cmd('key', 'down')),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton.outlined(icon: const Icon(Icons.volume_off), onPressed: () => _cmd('key', 'mute')),
            IconButton.outlined(icon: const Icon(Icons.volume_down), onPressed: () => _cmd('key', 'volume_down')),
            IconButton.outlined(icon: const Icon(Icons.volume_up), onPressed: () => _cmd('key', 'volume_up')),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(icon: const Icon(Icons.fast_rewind), onPressed: () => _cmd('media', 'rew')),
            FilledButton.tonal(onPressed: () => _cmd('media', 'toggle'), child: const Icon(Icons.play_arrow_rounded)),
            IconButton(icon: const Icon(Icons.fast_forward), onPressed: () => _cmd('media', 'ffwd')),
            IconButton(icon: const Icon(Icons.skip_next), onPressed: () => _cmd('media', 'next')),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _textCtrl,
                decoration: const InputDecoration(
                  hintText: 'Type text on TV or paste YouTube URL…',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (v) async {
                  final yt = extractYouTubeId(v);
                  if (yt != null) {
                    await _cmd('video', yt);
                  } else if (v.trim().isNotEmpty) {
                    await _cmd('text', v.trim());
                  }
                  _textCtrl.clear();
                },
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () async {
                final v = _textCtrl.text;
                final yt = extractYouTubeId(v);
                if (yt != null) {
                  await _cmd('video', yt);
                  await RemoteNotifications.instance.notifyStatus('Sent to TV', 'Playing YouTube video $yt');
                } else if (v.trim().isNotEmpty) {
                  await _cmd('text', v.trim());
                }
                _textCtrl.clear();
              },
              child: const Text('Send'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _appsAndInputs() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        if (_snap.inputs.isNotEmpty) ...[
          Text('TV Inputs', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _snap.inputs
                .map((inp) => ActionChip(label: Text(inp), onPressed: () => _cmd('input', inp)))
                .toList(),
          ),
          const SizedBox(height: 16),
        ],
        Text('Apps (${_snap.apps.length})', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 16 / 9.5,
          ),
          itemCount: _snap.apps.length,
          itemBuilder: (_, i) {
            final app = _snap.apps[i];
            final url = _selectedId != null ? app.bannerUrl(_selectedId!) : '';
            return Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _cmd('launch', app.packageName),
                child: Column(
                  children: [
                    Expanded(
                      child: url.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: url,
                              httpHeaders: widget.api.authHeaders,
                              fit: BoxFit.cover,
                              width: double.infinity,
                              errorWidget: (_, _, _) => const Center(child: Icon(Icons.apps)),
                            )
                          : const Center(child: Icon(Icons.apps)),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(6),
                      child: Text(app.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTablet = MediaQuery.sizeOf(context).width >= 740;
    return Scaffold(
      appBar: AppBar(
        title: _devices.isEmpty
            ? const Text('noTV Remote')
            : DropdownButton<String>(
                value: _selectedId,
                underline: const SizedBox.shrink(),
                items: _devices
                    .map((d) => DropdownMenuItem(value: d.device, child: Text('${d.name} ${d.online ? "•" : ""}')))
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _selectedId = v);
                  if (widget.enableLiveStream) _subscribe(v);
                },
              ),
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_active_outlined),
            tooltip: 'Pin control notification',
            onPressed: () => RemoteNotifications.instance.showRemoteControlNotification(_snap),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await widget.sso.logout();
              widget.onSignedOut();
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (isTablet
              ? Row(
                  children: [
                    Expanded(flex: 5, child: _dpadAndTransport()),
                    const VerticalDivider(width: 1),
                    Expanded(flex: 6, child: _appsAndInputs()),
                  ],
                )
              : (_phoneTab == 0 ? _dpadAndTransport() : _appsAndInputs())),
      bottomNavigationBar: isTablet
          ? null
          : NavigationBar(
              selectedIndex: _phoneTab,
              onDestinationSelected: (i) => setState(() => _phoneTab = i),
              destinations: const [
                NavigationDestination(icon: Icon(Icons.settings_remote_outlined), selectedIcon: Icon(Icons.settings_remote), label: 'Remote'),
                NavigationDestination(icon: Icon(Icons.apps_outlined), selectedIcon: Icon(Icons.apps), label: 'Apps & Inputs'),
              ],
            ),
    );
  }
}
