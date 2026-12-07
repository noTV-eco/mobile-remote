import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:noemt_remote/api/remote_api.dart';
import 'package:noemt_remote/auth/sso_client.dart';
import 'package:noemt_remote/i18n/strings.dart';
import 'package:noemt_remote/models/remote_models.dart';
import 'package:noemt_remote/ui/remote_home.dart';

const _configJson = {
  'config': {
    'hiddenPackages': ['com.hidden.app'],
    'customLabels': {'dev.noemt.tv.music': 'Music'},
    'dockPackages': ['dev.noemt.tv.video'],
  },
  'art': {'dev.noemt.tv.music.banner': 'v2'},
  'apps': [
    {'package': 'dev.noemt.tv.launcher', 'label': 'noTV'},
    {'package': 'com.hidden.app', 'label': 'Hidden'},
    {'package': 'dev.noemt.tv.music', 'label': 'noTV Music'},
    {'package': 'dev.noemt.tv.video', 'label': 'noTV Video'},
    {'package': 'com.zeta', 'label': 'Zeta'},
  ],
  'inputs': ['HDMI 1'],
};

MockClient _backend({List<http.Request>? log}) => MockClient((req) async {
  log?.add(req);
  switch (req.url.path) {
    case '/api/tv-launcher/mine':
      return http.Response(
        jsonEncode({
          'devices': [
            {'device': 'tv1', 'name': 'Living Room', 'online': true},
          ],
        }),
        200,
      );
    case '/api/tv-launcher/config':
      return http.Response(jsonEncode(_configJson), 200);
    case '/app/api/aux/session':
      return http.Response(jsonEncode({'active': false}), 200);
    default:
      return http.Response(jsonEncode({'ok': true}), 200);
  }
});

Future<RemoteApi> _api(http.Client client) async {
  final sso = SsoClient(httpClient: client, store: MemoryCookieStore()..write('tok'));
  await sso.loadCookie();
  return RemoteApi(sso: sso, httpClient: client);
}

void main() {
  setUp(() {
    L.setLanguage('en');
    SharedPreferences.setMockInitialValues({});
  });

  test('extractYouTubeId and classifyInput route pasted text', () {
    expect(extractYouTubeId('https://www.youtube.com/watch?v=dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(extractYouTubeId('https://youtu.be/dQw4w9WgXcQ?t=10'), 'dQw4w9WgXcQ');
    expect(extractYouTubeId('dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(extractYouTubeId('hello world'), isNull);
    expect(extractYouTubeId('https://evil.example/watch?v=dQw4w9WgXcQ'), isNull);

    expect(classifyInput('hello world'), LinkKind.text);
    expect(classifyInput('https://youtu.be/dQw4w9WgXcQ'), LinkKind.youtube);
    expect(classifyInput('https://cdn.example/v/master.m3u8?token=1'), LinkKind.stream);
    expect(classifyInput('https://music.apple.com/de/album/x/1'), LinkKind.mediaLink);
    expect(cleanRemoteText('  a\nb\r\nc '), 'a b c');
  });

  test('TvLauncherConfig hides apps, applies labels, art tags and dock order', () {
    final cfg = TvLauncherConfig.fromJson(_configJson);
    expect(cfg.apps.map((a) => a.packageName), ['dev.noemt.tv.video', 'dev.noemt.tv.music', 'com.zeta']);
    final music = cfg.apps.firstWhere((a) => a.packageName == 'dev.noemt.tv.music');
    expect(music.label, 'Music');
    expect(music.bannerUrl('tv 1'), '$kMediaOrigin/api/tv-launcher/art/tv%201/dev.noemt.tv.music.webp?v=v2');
    expect(cfg.inputs.single.label, 'HDMI 1');
  });

  test('TvLiveSnapshot parses media, extrapolates position and rejects non-https artwork', () {
    final snap = TvLiveSnapshot.fromJson({
      'device': 'tv1',
      'name': 'Living Room',
      'online': true,
      'serverNow': 100.0,
      'state': {
        'foreground': {'package': 'dev.noemt.tv.music', 'label': 'noTV Music'},
        'media': {
          'title': 'Song A',
          'artist': 'Artist B',
          'playing': true,
          'durationMs': 200000,
          'positionMs': 10000,
          'positionAt': 100000,
          'artwork': 'http://insecure.example/a.jpg',
        },
      },
    });
    expect(snap.online, isTrue);
    expect(snap.nowTitle, 'Song A');
    expect(snap.nowPlaying, isTrue);
    expect(snap.media!.artwork, isEmpty);
    expect(snap.media!.positionAtServerTime(105000), 15000);
    expect(snap.media!.positionAtServerTime(10000000), 200000);
  });

  test('AuxSession.fromResponse ignores closed parties and kicked guests', () {
    expect(AuxSession.fromResponse({'active': false}), isNull);
    expect(
      AuxSession.fromResponse({
        'active': true,
        'session': {'pin': '1', 'status': 'closed'},
      }),
      isNull,
    );
    final s = AuxSession.fromResponse({
      'active': true,
      'session': {
        'pin': 'ABC123',
        'status': 'paused',
        'shortUrl': 'https://boob.ceo/aux/ABC123',
        'guests': [
          {'guestId': 'g1', 'nickname': 'Ann'},
          {'guestId': 'g2', 'nickname': 'Bob', 'kicked': true},
        ],
        'queue': [
          {'id': 'q1', 'title': 'T', 'artwork': 'https://x/{w}x{h}.jpg', 'votes': 3},
        ],
      },
    })!;
    expect(s.paused, isTrue);
    expect(s.displayUrl, 'https://boob.ceo/aux/ABC123');
    expect(s.guests.map((g) => g.nickname), ['Ann']);
    expect(s.queue.single.artwork, 'https://x/120x120.jpg');
    expect(s.queue.single.votes, 3);
  });

  test('RemoteApi posts remote input and aux control with the session cookie', () async {
    final log = <http.Request>[];
    final api = await _api(_backend(log: log));

    await api.sendInput('tv1', 'key', 'play_pause');
    final input = log.singleWhere((r) => r.url.path == '/api/tv-launcher/remote/input');
    expect(jsonDecode(input.body), {'device': 'tv1', 'action': 'key', 'value': 'play_pause'});
    expect(input.headers['Cookie'], contains('noemt_sso=tok'));

    await api.controlAux('kick', guestId: 'g1');
    final ctl = log.singleWhere((r) => r.url.path == '/app/api/aux/session/control');
    expect(jsonDecode(ctl.body), {'action': 'kick', 'guestId': 'g1'});
  });

  test('401 from the server surfaces as UnauthorizedException', () async {
    final api = await _api(MockClient((_) async => http.Response('{}', 401)));
    expect(api.listDevices(), throwsA(isA<UnauthorizedException>()));
  });

  test('EN and DE strings define exactly the same keys and placeholders', () {
    expect(L.de.keys.toSet(), L.en.keys.toSet());
    final ph = RegExp(r'\{(\w+)\}');
    for (final k in L.en.keys) {
      expect(
        ph.allMatches(L.de[k]!).map((m) => m[1]).toSet(),
        ph.allMatches(L.en[k]!).map((m) => m[1]).toSet(),
        reason: 'placeholders of "$k"',
      );
    }
  });

  testWidgets('RemoteHomeScreen adapts between phone tabs and tablet split console', (tester) async {
    final api = await _api(_backend());
    final sso = SsoClient(httpClient: _backend(), store: MemoryCookieStore());
    const session = SessionInfo(authenticated: true, email: 'me@noemt.dev');

    tester.view.physicalSize = const Size(420, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: RemoteHomeScreen(
          api: api,
          sso: sso,
          session: session,
          onSignedOut: () {},
          enableLiveStream: false,
          partyPollEvery: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Living Room'), findsWidgets);

    await tester.tap(find.text('Apps').last);
    await tester.pumpAndSettle();
    expect(find.text('Music'), findsOneWidget);
    expect(find.text('Hidden'), findsNothing);

    tester.view.physicalSize = const Size(1000, 800);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Apps (3)'), findsOneWidget);
  });
}
