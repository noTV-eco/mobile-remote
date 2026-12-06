import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/sso_client.dart';
import '../models/remote_models.dart';

class UnauthorizedException implements Exception {
  const UnauthorizedException();
}

class RemoteApi {
  RemoteApi({required SsoClient sso, http.Client? httpClient})
      : this._(sso, httpClient ?? http.Client());

  RemoteApi._(this._sso, this._http);

  final SsoClient _sso;
  final http.Client _http;

  Map<String, String> get authHeaders => _sso.authHeaders();

  Future<List<TvDevice>> listDevices() async {
    final r = await _http.get(Uri.parse('$kMediaOrigin/api/tv-launcher/mine'), headers: _sso.authHeaders());
    if (r.statusCode == 401) throw const UnauthorizedException();
    if (r.statusCode >= 400) throw Exception('HTTP ${r.statusCode}: ${r.body}');
    final d = jsonDecode(r.body) as Map<String, dynamic>;
    return (d['devices'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(TvDevice.fromJson)
        .toList();
  }

  Future<void> sendInput(String deviceId, String action, String value) async {
    final r = await _http.post(
      Uri.parse('$kMediaOrigin/api/tv-launcher/remote/input'),
      headers: _sso.authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({'device': deviceId, 'action': action, 'value': value}),
    );
    if (r.statusCode == 401) throw const UnauthorizedException();
    if (r.statusCode >= 400) {
      String msg = 'HTTP ${r.statusCode}';
      try {
        msg = ((jsonDecode(r.body) as Map)['detail'] ?? msg).toString();
      } catch (_) {}
      throw Exception(msg);
    }
  }

  Stream<TvLiveSnapshot> subscribeLive(String deviceId) {
    final ctrl = StreamController<TvLiveSnapshot>();
    bool closed = false;
    ctrl.onCancel = () => closed = true;

    () async {
      while (!closed) {
        try {
          final req = http.Request(
            'GET',
            Uri.parse('$kMediaOrigin/api/tv-launcher/remote/live?device=${Uri.encodeQueryComponent(deviceId)}'),
          );
          req.headers.addAll(_sso.authHeaders({'Accept': 'text/event-stream'}));
          final resp = await _http.send(req);
          if (resp.statusCode != 200) {
            await Future<void>.delayed(const Duration(seconds: 3));
            continue;
          }
          String eventName = 'message';
          await for (final line in resp.stream.transform(utf8.decoder).transform(const LineSplitter())) {
            if (closed) break;
            if (line.startsWith('event:')) {
              eventName = line.substring(6).trim();
            } else if (line.startsWith('data:')) {
              final data = line.substring(5).trim();
              if (eventName == 'state' && data.isNotEmpty) {
                final decoded = jsonDecode(data) as Map<String, dynamic>;
                ctrl.add(TvLiveSnapshot.fromJson(decoded));
              }
            }
          }
        } catch (_) {}
        if (!closed) await Future<void>.delayed(const Duration(seconds: 2));
      }
      await ctrl.close();
    }();

    return ctrl.stream;
  }
}
