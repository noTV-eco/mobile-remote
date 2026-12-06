import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../models/remote_models.dart';

abstract class CookieStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureCookieStore implements CookieStore {
  SecureCookieStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'noemt_sso_cookie';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryCookieStore implements CookieStore {
  String? _val;
  @override
  Future<String?> read() async => _val;
  @override
  Future<void> write(String value) async => _val = value;
  @override
  Future<void> clear() async => _val = null;
}

class SessionInfo {
  const SessionInfo({required this.authenticated, this.email, this.displayName, this.language});
  final bool authenticated;
  final String? email;
  final String? displayName;
  final String? language;
}

sealed class LoginResult {
  const LoginResult();
}

class LoginSuccess extends LoginResult {
  const LoginSuccess(this.session);
  final SessionInfo session;
}

class LoginNeeds2fa extends LoginResult {
  const LoginNeeds2fa();
}

class LoginError extends LoginResult {
  const LoginError(this.message);
  final String message;
}

class SsoClient {
  SsoClient({http.Client? httpClient, CookieStore? store})
      : _http = httpClient ?? http.Client(),
        _store = store ?? SecureCookieStore();

  final http.Client _http;
  final CookieStore _store;
  String? _cookie;

  String? get cookie => _cookie;

  Future<String?> loadCookie() async {
    _cookie = await _store.read();
    return _cookie;
  }

  Map<String, String> authHeaders([Map<String, String>? extra]) {
    final h = <String, String>{...?extra};
    if (_cookie != null && _cookie!.isNotEmpty) {
      h['Cookie'] = 'noemt_sso=$_cookie';
      h['X-SSO-Cookie'] = _cookie!;
    }
    return h;
  }

  void _captureCookies(http.BaseResponse resp) {
    final raw = resp.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    final m = RegExp(r'(?:^|,\s*)noemt_sso=([^;,\s]+)').firstMatch(raw);
    if (m != null) _cookie = m.group(1);
  }

  Future<void> _persistCookie() async {
    if (_cookie != null && _cookie!.isNotEmpty) await _store.write(_cookie!);
  }

  Future<SessionInfo> checkSession() async {
    await loadCookie();
    if (_cookie == null || _cookie!.isEmpty) return const SessionInfo(authenticated: false);
    final r = await _http.get(Uri.parse('$kMediaOrigin/app/api/session'), headers: authHeaders());
    if (r.statusCode != 200) return const SessionInfo(authenticated: false);
    final d = jsonDecode(r.body) as Map<String, dynamic>;
    return SessionInfo(
      authenticated: d['authenticated'] == true,
      email: d['email']?.toString(),
      displayName: d['displayName']?.toString(),
      language: d['language']?.toString(),
    );
  }

  Future<LoginResult> login(String email, String password) async {
    final r = await _http.post(
      Uri.parse('$kAccountOrigin/sso/login'),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'email': email.trim(), 'password': password}),
    );
    _captureCookies(r);
    await _persistCookie();
    Map<String, dynamic> body = {};
    try {
      body = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {}
    if (r.statusCode >= 400) return LoginError((body['error'] ?? 'Sign in failed (${r.statusCode})').toString());
    if (body['requires2fa'] == true) return const LoginNeeds2fa();
    final session = await checkSession();
    return session.authenticated ? LoginSuccess(session) : LoginError((body['error'] ?? 'No session cookie returned').toString());
  }

  Future<LoginResult> verify2fa(String code) async {
    final req = http.Request('POST', Uri.parse('$kAccountOrigin/sso/2fa'))
      ..followRedirects = false
      ..headers.addAll(authHeaders({'Content-Type': 'application/x-www-form-urlencoded'}))
      ..bodyFields = {'code': code.trim()};
    final streamed = await _http.send(req);
    final resp = await http.Response.fromStream(streamed);
    _captureCookies(resp);
    await _persistCookie();
    final loc = resp.headers['location'] ?? '';
    if (loc.contains('error=')) return LoginError(Uri.decodeComponent(loc.split('error=').last.split('&').first));
    final session = await checkSession();
    return session.authenticated ? LoginSuccess(session) : const LoginError('2FA verification failed');
  }

  Future<LoginResult> loginWithCookie(String value) async {
    _cookie = value.trim();
    await _persistCookie();
    final session = await checkSession();
    if (session.authenticated) return LoginSuccess(session);
    await logout();
    return const LoginError('Invalid or expired session cookie');
  }

  Future<void> logout() async {
    if (_cookie != null && _cookie!.isNotEmpty) {
      try {
        await _http.post(Uri.parse('$kMediaOrigin/app/api/logout'), headers: authHeaders(), body: '{}');
      } catch (_) {}
    }
    _cookie = null;
    await _store.clear();
  }
}
