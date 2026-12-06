import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:noemt_remote/api/remote_api.dart';
import 'package:noemt_remote/auth/sso_client.dart';
import 'package:noemt_remote/models/remote_models.dart';
import 'package:noemt_remote/ui/remote_home.dart';

void main() {
  test('extractYouTubeId and TvLiveSnapshot parsing', () {
    expect(extractYouTubeId('https://www.youtube.com/watch?v=dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(extractYouTubeId('https://youtu.be/dQw4w9WgXcQ?t=10'), 'dQw4w9WgXcQ');
    expect(extractYouTubeId('dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(extractYouTubeId('hello world'), isNull);

    final snap = TvLiveSnapshot.fromJson({
      'device': 'living-room',
      'name': 'Living Room TV',
      'online': true,
      'state': {
        'nowPlaying': {'title': 'Song A', 'artist': 'Artist B', 'playing': true},
        'apps': [
          {'package': 'dev.noemt.tv.music', 'label': 'noTV Music'}
        ],
        'art': {'dev.noemt.tv.music.banner': 'v2'},
      },
    });
    expect(snap.online, isTrue);
    expect(snap.apps.single.bannerUrl('living-room'), contains('/api/tv-launcher/art/living-room/dev.noemt.tv.music.webp?v=v2'));
  });

  test('RemoteApi posts remote input commands cleanly', () async {
    Map<String, dynamic>? sent;
    final mockClient = MockClient((req) async {
      if (req.method == 'POST' && req.url.path == '/api/tv-launcher/remote/input') {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
      }
      return http.Response(jsonEncode({'ok': true}), 200);
    });
    final sso = SsoClient(httpClient: mockClient, store: MemoryCookieStore()..write('tok'));
    await sso.loadCookie();
    final api = RemoteApi(sso: sso, httpClient: mockClient);

    await api.sendInput('tv1', 'key', 'play_pause');
    expect(sent, {'device': 'tv1', 'action': 'key', 'value': 'play_pause'});
  });

  testWidgets('RemoteHomeScreen adapts between Phone NavigationBar and Tablet split console', (tester) async {
    final mockClient = MockClient((req) async => http.Response(jsonEncode({'devices': []}), 200));
    final sso = SsoClient(httpClient: mockClient, store: MemoryCookieStore());
    final api = RemoteApi(sso: sso, httpClient: mockClient);
    const session = SessionInfo(authenticated: true, email: 'me@noemt.dev');

    tester.view.physicalSize = const Size(420, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(
      home: RemoteHomeScreen(api: api, sso: sso, session: session, onSignedOut: () {}, enableLiveStream: false),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);

    tester.view.physicalSize = const Size(1000, 800);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.textContaining('Apps ('), findsOneWidget);
  });
}
