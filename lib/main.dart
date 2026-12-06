import 'package:material_ui/material_ui.dart';

import 'api/remote_api.dart';
import 'auth/sso_client.dart';
import 'services/remote_notifications.dart';
import 'theme.dart';
import 'ui/login_screen.dart';
import 'ui/remote_home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RemoteNotifications.instance.init();
  runApp(const NoemtRemoteApp());
}

class NoemtRemoteApp extends StatefulWidget {
  const NoemtRemoteApp({super.key, this.sso});
  final SsoClient? sso;

  @override
  State<NoemtRemoteApp> createState() => _NoemtRemoteAppState();
}

class _NoemtRemoteAppState extends State<NoemtRemoteApp> {
  late final SsoClient _sso = widget.sso ?? SsoClient();
  late final RemoteApi _api = RemoteApi(sso: _sso);
  SessionInfo? _session;
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      final s = await _sso.checkSession();
      if (mounted) {
        setState(() {
          _session = s.authenticated ? s : null;
          _checking = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'noTV Remote',
      theme: NoemtTheme.light(),
      darkTheme: NoemtTheme.dark(),
      themeMode: ThemeMode.system,
      home: _checking
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : (_session == null
              ? LoginScreen(sso: _sso, onSignedIn: (s) => setState(() => _session = s))
              : RemoteHomeScreen(
                  api: _api,
                  sso: _sso,
                  session: _session!,
                  onSignedOut: () => setState(() => _session = null),
                )),
    );
  }
}
