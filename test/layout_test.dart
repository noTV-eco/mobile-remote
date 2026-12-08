import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:noemt_remote/api/remote_api.dart';
import 'package:noemt_remote/auth/sso_client.dart';
import 'package:noemt_remote/i18n/strings.dart';
import 'package:noemt_remote/theme.dart';
import 'package:noemt_remote/ui/login_screen.dart';
import 'package:noemt_remote/ui/remote_home.dart';

MockClient _backend({bool online = true, int devices = 1, bool apps = true, bool configFails = false}) =>
    MockClient(_handler(online: online, devices: devices, apps: apps, configFails: configFails));

MockClientHandler _handler({bool online = true, int devices = 1, bool apps = true, bool configFails = false}) =>
    (req) async {
      switch (req.url.path) {
        case '/api/tv-launcher/mine':
          return http.Response(
            jsonEncode({
              'devices': [
                for (var i = 0; i < devices; i++)
                  {'device': 'tv$i', 'name': 'Living Room TV with a long name $i', 'online': online},
              ],
            }),
            200,
          );
        case '/api/tv-launcher/config':
          if (configFails) return http.Response(jsonEncode({'detail': 'boom'}), 500);
          return http.Response(
            jsonEncode({
              'config': {},
              'apps': apps
                  ? [
                      {'package': 'dev.noemt.tv.music', 'label': 'noTV Music'},
                      {'package': 'dev.noemt.tv.video', 'label': 'noTV Video'},
                      {'package': 'com.example.app', 'label': 'An app with a very long name indeed'},
                    ]
                  : [],
              'inputs': ['HDMI 1', 'HDMI 2'],
            }),
            200,
          );
        case '/app/api/aux/session':
          return http.Response(jsonEncode({'active': false}), 200);
        default:
          return http.Response(jsonEncode({'ok': true}), 200);
      }
    };

Future<RemoteApi> _api(http.Client client) async {
  final sso = SsoClient(httpClient: client, store: MemoryCookieStore()..write('tok'));
  await sso.loadCookie();
  return RemoteApi(sso: sso, httpClient: client);
}

Future<void> _pumpHome(
  WidgetTester tester, {
  required Size size,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  http.Client? client,
}) async {
  final c = client ?? _backend();
  final api = await _api(c);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: brightness == Brightness.light ? NoemtTheme.light() : NoemtTheme.dark(),
      home: RemoteHomeScreen(
        api: api,
        sso: SsoClient(httpClient: c, store: MemoryCookieStore()),
        session: const SessionInfo(authenticated: true, email: 'someone.with.a.long.address@noemt.dev'),
        onSignedOut: () {},
        enableLiveStream: false,
        partyPollEvery: null,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Fails with the full Flutter diagnostics (which widget overflowed, by how much).
void _expectNoLayoutError(WidgetTester tester) {
  final e = tester.takeException();
  if (e != null) fail(e is FlutterError ? e.toStringDeep() : '$e');
}

void main() {
  setUp(() {
    L.setLanguage('en');
    SharedPreferences.setMockInitialValues({});
  });

  for (final lang in ['en', 'de']) {
    testWidgets('phone at 320dp with 2x text has no overflow on any tab ($lang)', (tester) async {
      L.setLanguage(lang);
      await _pumpHome(tester, size: const Size(320, 640), textScale: 2, client: _backend(devices: 2));
      _expectNoLayoutError(tester);

      // Touchpad mode.
      await tester.tap(find.text(L.t('mode_touchpad')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('touchpad')), findsOneWidget);
      _expectNoLayoutError(tester);

      // Scroll the whole remote to lay out every row.
      await tester.drag(find.byKey(const Key('remote-panel')), const Offset(0, -2000));
      await tester.pumpAndSettle();
      _expectNoLayoutError(tester);

      await tester.tap(find.text(L.t('tab_apps')).last);
      await tester.pumpAndSettle();
      expect(find.text('noTV Music'), findsOneWidget);
      _expectNoLayoutError(tester);

      await tester.tap(find.text(L.t('tab_party')).last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('party-start')), findsOneWidget);
      _expectNoLayoutError(tester);
    });
  }

  testWidgets('tablet landscape and dark theme lay out without overflow', (tester) async {
    await _pumpHome(tester, size: const Size(1280, 800), brightness: Brightness.dark, textScale: 1.5);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const Key('remote-panel')), findsOneWidget);
    expect(find.byKey(const Key('apps-panel')), findsOneWidget);
    _expectNoLayoutError(tester);
  });

  testWidgets('phone landscape (small height) scrolls instead of overflowing', (tester) async {
    await _pumpHome(tester, size: const Size(700, 340));
    _expectNoLayoutError(tester);
  });

  testWidgets('an offline TV shows the offline explanation', (tester) async {
    await _pumpHome(tester, size: const Size(400, 800), client: _backend(online: false));
    expect(find.byKey(const ValueKey('status-offline')), findsOneWidget);
    expect(find.text(L.t('offline_title')), findsOneWidget);
  });

  testWidgets('apps: empty state offers a refresh', (tester) async {
    await _pumpHome(tester, size: const Size(400, 800), client: _backend(apps: false));
    await tester.tap(find.text('Apps').last);
    await tester.pumpAndSettle();
    expect(find.text(L.t('no_apps_title')), findsOneWidget);
  });

  testWidgets('apps: load error offers a retry', (tester) async {
    await _pumpHome(tester, size: const Size(400, 800), client: _backend(configFails: true));
    await tester.tap(find.text('Apps').last);
    await tester.pumpAndSettle();
    expect(find.text(L.t('apps_error_title')), findsOneWidget);
    expect(find.text(L.t('retry')), findsOneWidget);
  });

  testWidgets('no TVs: friendly empty state with refresh', (tester) async {
    await _pumpHome(tester, size: const Size(400, 800), client: _backend(devices: 0));
    expect(find.text(L.t('no_tvs_title')), findsOneWidget);
    expect(find.byKey(const Key('reload-devices')), findsOneWidget);
  });

  testWidgets('system back on the Apps tab returns to the remote', (tester) async {
    await _pumpHome(tester, size: const Size(400, 800));
    await tester.tap(find.text('Apps').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('apps-panel')), findsOneWidget);

    final popped = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(popped, isTrue);
    expect(find.byKey(const Key('remote-panel')), findsOneWidget);
  });

  testWidgets('remote keys post to the API', (tester) async {
    final log = <String>[];
    final inner = _handler();
    final client = MockClient((req) async {
      if (req.url.path == '/api/tv-launcher/remote/input') log.add(req.body);
      return inner(req);
    });
    await _pumpHome(tester, size: const Size(400, 900), client: client);
    await tester.tap(find.text(L.t('mode_dpad')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dpad-ok')));
    await tester.tap(find.byKey(const Key('key-home')));
    await tester.pumpAndSettle();
    expect(log.map((b) => (jsonDecode(b) as Map)['value']), ['ok', 'home']);
  });

  testWidgets('active party fits 320dp with 2x text and kicking a guest asks first', (tester) async {
    L.setLanguage('de');
    final controls = <String>[];
    final base = _handler();
    final client = MockClient((req) async {
      if (req.url.path == '/app/api/aux/session/control') {
        controls.add((jsonDecode(req.body) as Map)['action'] as String);
      }
      if (req.url.path.startsWith('/app/api/aux/session')) {
        return http.Response(
          jsonEncode({
            'active': true,
            'session': {
              'pin': 'ABC123',
              'status': 'paused',
              'shortUrl': 'https://example.test/aux/ABC123',
              'expiresAt': 1900000000,
              'guests': [
                {'guestId': 'g1', 'nickname': 'Annabelle-Marie'},
              ],
              'queue': [
                {'id': 'q1', 'title': 'A very long song title that keeps going', 'artist': 'Someone', 'votes': 2},
              ],
            },
          }),
          200,
        );
      }
      return base(req);
    });
    await _pumpHome(tester, size: const Size(320, 640), textScale: 2, client: client);
    await tester.tap(find.text(L.t('tab_party')).last);
    await tester.pumpAndSettle();
    _expectNoLayoutError(tester);
    expect(find.byKey(const Key('party-pin')), findsOneWidget);

    final guests = find.text('${L.t('party_guest_list')} (1)');
    await tester.ensureVisible(guests);
    await tester.pumpAndSettle();
    await tester.tap(guests);
    await tester.pumpAndSettle();
    final kick = find.byTooltip(L.t('party_kick'));
    await tester.ensureVisible(kick);
    await tester.pumpAndSettle();
    await tester.tap(kick);
    await tester.pumpAndSettle();
    expect(find.text(L.t('party_kick_confirm', {'name': 'Annabelle-Marie'})), findsOneWidget);
    await tester.tap(find.text(L.t('cancel')));
    await tester.pumpAndSettle();
    expect(controls, isEmpty);
    _expectNoLayoutError(tester);
  });

  group('LoginScreen', () {
    Future<void> pumpLogin(WidgetTester tester, http.Client client, {double textScale = 1, String? notice}) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: NoemtTheme.light(),
          home: LoginScreen(
            sso: SsoClient(httpClient: client, store: MemoryCookieStore()),
            onSignedIn: (_) {},
            notice: notice,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('fits a small phone with 2x text and shows the notice', (tester) async {
      await pumpLogin(tester, _backend(), textScale: 2, notice: L.t('err_signed_out'));
      _expectNoLayoutError(tester);
      expect(find.text(L.t('err_signed_out')), findsOneWidget);
    });

    testWidgets('empty form asks for credentials, wrong password gets a friendly error', (tester) async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return http.Response(jsonEncode({'error': 'invalid_credentials'}), 401);
      });
      await pumpLogin(tester, client);
      await tester.tap(find.byKey(const Key('login-submit')));
      await tester.pumpAndSettle();
      expect(find.text(L.t('err_fill_credentials')), findsOneWidget);
      expect(calls, 0);

      await tester.enterText(find.byKey(const Key('login-email')), 'me@noemt.dev');
      await tester.enterText(find.byKey(const Key('login-password')), 'nope');
      await tester.tap(find.byKey(const Key('login-submit')));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text(L.t('err_wrong_credentials')), findsOneWidget);
    });

    testWidgets('submit is disabled while signing in (no double submit)', (tester) async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        await Future<void>.delayed(const Duration(seconds: 1));
        return http.Response('{}', 500);
      });
      await pumpLogin(tester, client);
      await tester.enterText(find.byKey(const Key('login-email')), 'me@noemt.dev');
      await tester.enterText(find.byKey(const Key('login-password')), 'pw');
      await tester.tap(find.byKey(const Key('login-submit')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('login-submit')));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text(L.t('err_server')), findsOneWidget);
    });
  });

  test('every L.t() key used in lib/ exists in English and German', () {
    final used = <String>{};
    final re = RegExp(r"L\.t\(\s*'([a-z0-9_]+)'");
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      used.addAll(re.allMatches(f.readAsStringSync()).map((m) => m[1]!));
    }
    expect(used, isNotEmpty);
    expect(used.where((k) => !L.en.containsKey(k)), isEmpty, reason: 'missing in en');
    expect(used.where((k) => !L.de.containsKey(k)), isEmpty, reason: 'missing in de');
  });
}
