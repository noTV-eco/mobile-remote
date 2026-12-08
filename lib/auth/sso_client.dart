import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../i18n/strings.dart';
import '../models/remote_models.dart';

abstract class CookieStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureCookieStore implements CookieStore {
  SecureCookieStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();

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

  /// 'en' or 'de', from the account.
  final String? language;
}

/// The server could not answer the session check (offline, 5xx). The stored cookie is kept.
class SessionCheckException implements Exception {
  const SessionCheckException(this.cause);
  final Object cause;
  @override
  String toString() => 'Session check failed: $cause';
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

/// Sign-in against account.noemt.dev. The `noemt_sso` cookie is stored in the keychain and sent as a
/// `Cookie` header to media.noemt.dev (the services read it there, no Origin header is sent).
class SsoClient {
  SsoClient({http.Client? httpClient, CookieStore? store})
    : _http = httpClient ?? http.Client(),
      _store = store ?? SecureCookieStore();

  static const cookieName = 'noemt_sso';

  /// Set by `/sso/login` when the account has 2FA; must be sent back to `/sso/2fa`.
  static const pendingCookieName = 'noemt_2fa_pending';

  static const _timeout = Duration(seconds: 20);

  final http.Client _http;
  final CookieStore _store;
  String? _cookie;
  String? _pending2fa;

  String? get cookie => _cookie;
  bool get hasCookie => _cookie != null && _cookie!.isNotEmpty;

  Future<String?> loadCookie() async {
    try {
      _cookie = await _store.read();
    } catch (_) {
      _cookie = null;
    }
    return _cookie;
  }

  Map<String, String> authHeaders([Map<String, String>? extra]) {
    final h = <String, String>{...?extra};
    if (hasCookie) h['Cookie'] = '$cookieName=$_cookie';
    return h;
  }

  /// Value of cookie [name] from (possibly folded) `Set-Cookie` headers; '' means it was cleared.
  static String? cookieFrom(http.BaseResponse resp, String name) {
    final raw = resp.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return null;
    final m = RegExp('(?:^|[,;]\\s*)${RegExp.escape(name)}=([^;,\\s]*)').firstMatch(raw);
    return m?.group(1);
  }

  Future<void> _persistCookie() async {
    if (hasCookie) await _store.write(_cookie!);
  }

  /// Checks the stored cookie. Returns unauthenticated only when the server says so; throws
  /// [SessionCheckException] when it cannot be asked (so a flaky network does not sign the user out).
  Future<SessionInfo> checkSession({bool reload = true}) async {
    if (reload) await loadCookie();
    if (!hasCookie) return const SessionInfo(authenticated: false);
    final http.Response r;
    try {
      r = await _http
          .get(Uri.parse('$kMediaOrigin/app/api/session'), headers: authHeaders({'Accept': 'application/json'}))
          .timeout(_timeout);
    } catch (e) {
      throw SessionCheckException(e);
    }
    if (r.statusCode != 200) throw SessionCheckException('HTTP ${r.statusCode}');
    final Map<String, dynamic> d;
    try {
      d = (jsonDecode(r.body) as Map).cast<String, dynamic>();
    } catch (e) {
      throw SessionCheckException(e);
    }
    return SessionInfo(
      authenticated: d['authenticated'] == true,
      email: d['email']?.toString(),
      displayName: d['displayName']?.toString(),
      language: d['language']?.toString(),
    );
  }

  Future<SessionInfo?> _sessionAfterLogin() async {
    try {
      final s = await checkSession(reload: false);
      return s.authenticated ? s : null;
    } on SessionCheckException {
      return null;
    }
  }

  Future<LoginResult> login(String email, String password) async {
    final http.Response r;
    try {
      r = await _http
          .post(
            Uri.parse('$kAccountOrigin/sso/login'),
            headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({'email': email.trim(), 'password': password}),
          )
          .timeout(_timeout);
    } catch (_) {
      return LoginError(L.t('err_network'));
    }
    Map<String, dynamic> body = {};
    try {
      body = (jsonDecode(r.body) as Map).cast<String, dynamic>();
    } catch (_) {}
    if (r.statusCode >= 400) {
      if (r.statusCode == 401) return LoginError(L.t('err_wrong_credentials'));
      if (r.statusCode == 429) return LoginError(L.t('err_too_many_attempts'));
      if (r.statusCode >= 500) return LoginError(L.t('err_server'));
      return LoginError((body['error'] ?? L.t('err_sign_in_failed', {'status': r.statusCode})).toString());
    }
    if (body['requires2fa'] == true) {
      _pending2fa = cookieFrom(r, pendingCookieName);
      if (_pending2fa == null || _pending2fa!.isEmpty) return LoginError(L.t('err_2fa_expired'));
      return const LoginNeeds2fa();
    }
    final c = cookieFrom(r, cookieName);
    if (c == null || c.isEmpty) return LoginError(L.t('err_no_session'));
    _cookie = c;
    await _persistCookie();
    final session = await _sessionAfterLogin();
    return session != null ? LoginSuccess(session) : LoginError(L.t('err_no_session'));
  }

  /// Second step: `/sso/2fa` is a form post that answers with a redirect (error in `?error=`).
  Future<LoginResult> verify2fa(String code) async {
    final pending = _pending2fa;
    if (pending == null || pending.isEmpty) return LoginError(L.t('err_2fa_expired'));
    final req = http.Request('POST', Uri.parse('$kAccountOrigin/sso/2fa'))
      ..followRedirects = false
      ..headers.addAll({'Cookie': '$pendingCookieName=$pending', 'Content-Type': 'application/x-www-form-urlencoded'})
      ..bodyFields = {'code': code.trim()};
    final http.Response resp;
    try {
      resp = await http.Response.fromStream(await _http.send(req).timeout(_timeout));
    } catch (_) {
      return LoginError(L.t('err_network'));
    }
    final loc = resp.headers['location'] ?? '';
    final c = cookieFrom(resp, cookieName);
    if (c != null && c.isNotEmpty) {
      _cookie = c;
      _pending2fa = null;
      await _persistCookie();
      final session = await _sessionAfterLogin();
      return session != null ? LoginSuccess(session) : LoginError(L.t('err_no_session'));
    }
    if (loc.contains('/sso/login')) {
      // Challenge expired or used up: the user has to start over.
      _pending2fa = null;
      return LoginError(L.t('err_2fa_expired'));
    }
    if (loc.contains('error=')) {
      try {
        return LoginError(Uri.decodeQueryComponent(loc.split('error=').last.split('&').first));
      } catch (_) {}
    }
    return LoginError(L.t('err_2fa_failed'));
  }

  bool get awaiting2fa => _pending2fa != null;

  void cancel2fa() => _pending2fa = null;

  Future<LoginResult> loginWithCookie(String value) async {
    var v = value.trim();
    if (v.startsWith('$cookieName=')) v = v.substring(cookieName.length + 1);
    v = v.split(';').first.trim();
    if (v.isEmpty) return LoginError(L.t('err_invalid_cookie'));
    _cookie = v;
    try {
      final session = await checkSession(reload: false);
      if (session.authenticated) {
        await _persistCookie();
        return LoginSuccess(session);
      }
    } on SessionCheckException {
      _cookie = null;
      return LoginError(L.t('err_network'));
    }
    _cookie = null;
    return LoginError(L.t('err_invalid_cookie'));
  }

  /// Signs out on the server (revokes the session) unless [revoke] is false, then forgets the cookie.
  Future<void> logout({bool revoke = true}) async {
    if (revoke && hasCookie) {
      try {
        await _http
            .post(
              Uri.parse('$kMediaOrigin/app/api/logout'),
              headers: authHeaders({'Content-Type': 'application/json'}),
              body: '{}',
            )
            .timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    _cookie = null;
    _pending2fa = null;
    try {
      await _store.clear();
    } catch (_) {}
  }
}
