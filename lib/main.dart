import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api/remote_api.dart';
import 'auth/sso_client.dart';
import 'i18n/strings.dart';
import 'services/remote_notifications.dart';
import 'theme.dart';
import 'ui/login_screen.dart';
import 'ui/remote_home.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw behind the status and navigation bars; screens pad themselves with SafeArea.
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  // Last account language first (so notification buttons match), else the device language.
  final saved = await RemotePrefs.getString(RemotePrefs.languageKey);
  saved != null ? L.setLanguage(saved) : L.useDeviceLanguage();
  await RemoteNotifications.instance.init();
  runApp(const NoemtRemoteApp());
}

class NoemtRemoteApp extends StatefulWidget {
  const NoemtRemoteApp({super.key, this.sso, this.api, this.enableLiveStream = true});
  final SsoClient? sso;
  final RemoteApi? api;
  final bool enableLiveStream;

  @override
  State<NoemtRemoteApp> createState() => _NoemtRemoteAppState();
}

enum _Boot { checking, unreachable, ready }

class _NoemtRemoteAppState extends State<NoemtRemoteApp> {
  late final SsoClient _sso = widget.sso ?? SsoClient();
  late final RemoteApi _api = widget.api ?? RemoteApi(sso: _sso);
  SessionInfo? _session;
  _Boot _boot = _Boot.checking;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() => _boot = _Boot.checking);
    try {
      final s = await _sso.checkSession();
      if (!mounted) return;
      if (s.authenticated) {
        _applyLanguage(s.language);
      } else if (_sso.hasCookie) {
        await _sso.logout(revoke: false);
      }
      setState(() {
        _session = s.authenticated ? s : null;
        _boot = _Boot.ready;
      });
    } on SessionCheckException {
      // Keep the cookie: offline is not signed out.
      if (mounted) setState(() => _boot = _Boot.unreachable);
    }
  }

  void _applyLanguage(String? lang) {
    L.setLanguage(lang);
    RemotePrefs.setString(RemotePrefs.languageKey, L.language);
  }

  void _signedIn(SessionInfo s) {
    _applyLanguage(s.language);
    setState(() {
      _session = s;
      _notice = null;
    });
  }

  void _signedOut({bool expired = false}) {
    RemoteNotifications.instance.cancelRemoteControlNotification();
    RemotePrefs.setBool(RemotePrefs.pinnedKey, false);
    setState(() {
      _session = null;
      _notice = expired ? L.t('err_signed_out') : null;
    });
  }

  Widget _home() {
    switch (_boot) {
      case _Boot.checking:
        return Scaffold(
          key: const Key('boot-checking'),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const BrandLogo(size: 96),
                const SizedBox(height: Space.xl),
                SizedBox(
                  width: 120,
                  child: LinearProgressIndicator(
                    borderRadius: const BorderRadius.all(Radius.circular(2)),
                    semanticsLabel: L.t('loading'),
                  ),
                ),
              ],
            ),
          ),
        );
      case _Boot.unreachable:
        return Scaffold(
          key: const Key('boot-unreachable'),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                child: StatusView(
                  icon: Icons.cloud_off_rounded,
                  tone: StatusTone.warning,
                  title: L.t('server_unreachable'),
                  message: L.t('server_unreachable_hint'),
                  action: FilledButton.icon(
                    onPressed: _check,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(L.t('retry')),
                  ),
                ),
              ),
            ),
          ),
        );
      case _Boot.ready:
        final s = _session;
        if (s == null) return LoginScreen(sso: _sso, onSignedIn: _signedIn, notice: _notice);
        return RemoteHomeScreen(
          key: ValueKey(s.email),
          api: _api,
          sso: _sso,
          session: s,
          onSignedOut: () => _signedOut(),
          onSessionExpired: () => _signedOut(expired: true),
          enableLiveStream: widget.enableLiveStream,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: L.t('app_title'),
      debugShowCheckedModeBanner: false,
      theme: NoemtTheme.light(),
      darkTheme: NoemtTheme.dark(),
      themeMode: ThemeMode.system,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: _home(),
      ),
    );
  }
}
