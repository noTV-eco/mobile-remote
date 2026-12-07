import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/sso_client.dart';
import '../models/remote_models.dart';

/// The session cookie is no longer valid (HTTP 401).
class UnauthorizedException implements Exception {
  const UnauthorizedException();
  @override
  String toString() => 'Sign in required';
}

/// Any other non-2xx answer. [message] is the server's `detail`/`error` text.
class ApiException implements Exception {
  const ApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  /// `POST /api/tv-launcher/remote/input` answers 409 when the launcher is not connected.
  bool get tvOffline => statusCode == 409 || statusCode == 503;
  bool get forbidden => statusCode == 403;
  bool get notFound => statusCode == 404;

  @override
  String toString() => message;
}

/// Result of a link sent to the TV.
class SendResult {
  const SendResult({this.tvName = '', this.kind = ''});
  final String tvName;
  final String kind;
}

// ------------------------------------------------------------------ SSE

/// One server-sent event.
class SseEvent {
  const SseEvent(this.event, this.data);
  final String event;
  final String data;
}

/// Line-based SSE parser (W3C rules: multi-line `data:`, comments, event reset after a blank line).
class SseParser {
  String _event = '';
  final List<String> _data = [];

  /// Feeds one line (without the line break); returns an event when [line] completes one.
  SseEvent? addLine(String line) {
    if (line.isEmpty) {
      if (_data.isEmpty) {
        _event = '';
        return null;
      }
      final ev = SseEvent(_event.isEmpty ? 'message' : _event, _data.join('\n'));
      _event = '';
      _data.clear();
      return ev;
    }
    if (line.startsWith(':')) return null;
    final idx = line.indexOf(':');
    final field = idx < 0 ? line : line.substring(0, idx);
    var value = idx < 0 ? '' : line.substring(idx + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'event') {
      _event = value;
    } else if (field == 'data') {
      _data.add(value);
    }
    return null;
  }
}

/// What the live connection reports to the UI.
sealed class LiveUpdate {
  const LiveUpdate();
}

/// Full snapshot (`event: state`).
class LiveState extends LiveUpdate {
  const LiveState(this.snapshot);
  final TvLiveSnapshot snapshot;
}

/// Keep-alive (`event: tick`, every 10 s): refreshes the online flag and the server clock.
class LiveTick extends LiveUpdate {
  const LiveTick({required this.online, required this.serverNowMs});
  final bool online;
  final int serverNowMs;
}

/// Connection state change (connected or reconnecting).
class LiveConnection extends LiveUpdate {
  const LiveConnection(this.connected);
  final bool connected;
}

/// A permanent failure (401/403/404); the stream ends after this.
class LiveFatal extends LiveUpdate {
  const LiveFatal(this.error);
  final Object error;
}

class RemoteApi {
  RemoteApi({required SsoClient sso, http.Client? httpClient, http.Client Function()? sseClientFactory})
    : _sso = sso, // ignore: prefer_initializing_formals
      _http = httpClient ?? http.Client(),
      _sseClientFactory = sseClientFactory ?? (httpClient == null ? http.Client.new : null);

  final SsoClient _sso;
  final http.Client _http;

  /// A fresh client per live connection so closing it aborts the socket at once.
  final http.Client Function()? _sseClientFactory;

  /// No byte for this long (the server ticks every 10 s) means the connection is dead.
  static const liveIdleTimeout = Duration(seconds: 35);

  Map<String, String> get authHeaders => _sso.authHeaders();

  Map<String, String> _jsonHeaders() =>
      _sso.authHeaders({'Content-Type': 'application/json', 'Accept': 'application/json'});

  static String errorMessage(http.Response r) {
    try {
      final d = jsonDecode(r.body);
      if (d is Map) {
        final m = d['detail'] ?? d['error'] ?? d['message'];
        if (m is String && m.isNotEmpty) return m;
      }
    } catch (_) {}
    return 'HTTP ${r.statusCode}';
  }

  Map<String, dynamic> _decode(http.Response r) {
    if (r.statusCode == 401) throw const UnauthorizedException();
    if (r.statusCode >= 400) throw ApiException(r.statusCode, errorMessage(r));
    if (r.body.isEmpty) return const {};
    final d = jsonDecode(r.body);
    return d is Map ? d.cast<String, dynamic>() : const {};
  }

  Future<Map<String, dynamic>> _get(String url) async =>
      _decode(await _http.get(Uri.parse(url), headers: _sso.authHeaders({'Accept': 'application/json'})));

  Future<Map<String, dynamic>> _post(String url, Map<String, dynamic> body) async =>
      _decode(await _http.post(Uri.parse(url), headers: _jsonHeaders(), body: jsonEncode(body)));

  // ---------------------------------------------------------------- launcher

  /// TVs of this household, online ones first.
  Future<List<TvDevice>> listDevices() async {
    final d = await _get('$kMediaOrigin/api/tv-launcher/mine');
    return (d['devices'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => TvDevice.fromJson(m.cast<String, dynamic>()))
        .where((t) => t.device.isNotEmpty)
        .toList();
  }

  /// Apps, inputs and banner art of one TV.
  Future<TvLauncherConfig> getConfig(String deviceId) async {
    final d = await _get('$kMediaOrigin/api/tv-launcher/config?device=${Uri.encodeQueryComponent(deviceId)}');
    return TvLauncherConfig.fromJson(d);
  }

  /// Fire-and-forget input to the launcher (see `tv_remote_live.clean_input` for actions).
  Future<void> sendInput(String deviceId, String action, String value) async {
    await _post('$kMediaOrigin/api/tv-launcher/remote/input', {'device': deviceId, 'action': action, 'value': value});
  }

  /// Apple Music, YouTube or noTV link: resolved by the server and played on the account's TV.
  Future<SendResult> playLink(String url) async {
    final d = await _post('$kMediaOrigin/app/api/tv/play-link', {'url': url});
    return SendResult(tvName: (d['tv'] ?? '').toString(), kind: (d['kind'] ?? '').toString());
  }

  /// Direct video stream (.m3u8 / .mp4) to noTV Video on [deviceId].
  Future<SendResult> castStream(String url, {String? deviceId, String title = ''}) async {
    final d = await _post('$kMediaOrigin/app/api/tv/cast-stream', {
      'url': url,
      if (deviceId != null && deviceId.isNotEmpty) 'deviceId': deviceId,
      if (title.isNotEmpty) 'title': title,
    });
    return SendResult(tvName: (d['tv'] ?? '').toString(), kind: 'stream');
  }

  // ---------------------------------------------------------------- Pass the Aux

  Future<AuxSession?> getAuxSession() async => AuxSession.fromResponse(await _get('$kMediaOrigin/app/api/aux/session'));

  /// Starts the party (or resumes the running one); [rotate] makes a new PIN.
  Future<AuxSession?> startAuxSession({bool rotate = false, String hostName = ''}) async => AuxSession.fromResponse(
    await _post('$kMediaOrigin/app/api/aux/session', {
      if (rotate) 'rotate': true,
      if (hostName.isNotEmpty) 'hostName': hostName,
    }),
  );

  /// pause | resume | close | extend | skip | play_next | remove | kick
  Future<AuxSession?> controlAux(String action, {String? queueItemId, String? guestId, int? ttlMinutes}) async =>
      AuxSession.fromResponse(
        await _post('$kMediaOrigin/app/api/aux/session/control', {
          'action': action,
          'queueItemId': ?queueItemId,
          'guestId': ?guestId,
          'ttlMinutes': ?ttlMinutes,
        }),
      );

  // ---------------------------------------------------------------- live state

  /// `GET /api/tv-launcher/remote/live` as a reconnecting stream. Ends after a [LiveFatal].
  Stream<LiveUpdate> subscribeLive(String deviceId, {Duration Function(int attempt)? backoff}) {
    final delay = backoff ?? (n) => Duration(milliseconds: (1000 * (1 << (n.clamp(0, 4)))).clamp(1000, 15000));
    late final StreamController<LiveUpdate> ctrl;
    var closed = false;
    http.Client? active;

    void emit(LiveUpdate u) {
      if (!closed && !ctrl.isClosed) ctrl.add(u);
    }

    Future<void> run() async {
      var attempt = 0;
      var wasConnected = false;
      while (!closed) {
        final owned = _sseClientFactory?.call();
        final client = owned ?? _http;
        active = owned;
        try {
          final req = http.Request(
            'GET',
            Uri.parse('$kMediaOrigin/api/tv-launcher/remote/live?device=${Uri.encodeQueryComponent(deviceId)}'),
          );
          req.headers.addAll(_sso.authHeaders({'Accept': 'text/event-stream', 'Cache-Control': 'no-store'}));
          final resp = await client.send(req).timeout(const Duration(seconds: 20));
          if (resp.statusCode == 401) {
            emit(const LiveFatal(UnauthorizedException()));
            break;
          }
          if (resp.statusCode == 403 || resp.statusCode == 404 || resp.statusCode == 400) {
            final body = await http.Response.fromStream(resp);
            emit(LiveFatal(ApiException(resp.statusCode, errorMessage(body))));
            break;
          }
          if (resp.statusCode != 200) throw ApiException(resp.statusCode, 'HTTP ${resp.statusCode}');
          final parser = SseParser();
          final lines = resp.stream.timeout(liveIdleTimeout).transform(utf8.decoder).transform(const LineSplitter());
          await for (final line in lines) {
            if (closed) break;
            final ev = parser.addLine(line);
            if (ev == null) continue;
            final update = _parseEvent(ev);
            if (update == null) continue;
            if (!wasConnected) {
              wasConnected = true;
              attempt = 0;
              emit(const LiveConnection(true));
            }
            emit(update);
          }
        } catch (_) {
          // Network error, idle timeout or server restart: reconnect below.
        } finally {
          owned?.close();
          active = null;
        }
        if (closed) break;
        if (wasConnected) {
          wasConnected = false;
          emit(const LiveConnection(false));
        }
        await Future<void>.delayed(delay(attempt++));
      }
      if (!ctrl.isClosed) await ctrl.close();
    }

    ctrl = StreamController<LiveUpdate>(
      onListen: run,
      onCancel: () {
        closed = true;
        active?.close();
      },
    );
    return ctrl.stream;
  }

  static LiveUpdate? _parseEvent(SseEvent ev) {
    if (ev.data.isEmpty) return null;
    try {
      final d = jsonDecode(ev.data);
      if (d is! Map) return null;
      final m = d.cast<String, dynamic>();
      if (ev.event == 'state') return LiveState(TvLiveSnapshot.fromJson(m));
      if (ev.event == 'tick') {
        final now = m['serverNow'];
        return LiveTick(online: m['online'] == true, serverNowMs: now is num ? (now * 1000).round() : 0);
      }
    } catch (_) {}
    return null;
  }
}
