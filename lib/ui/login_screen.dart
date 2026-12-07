import 'package:material_ui/material_ui.dart';

import '../auth/sso_client.dart';
import '../i18n/strings.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.sso, required this.onSignedIn, this.notice});

  final SsoClient sso;
  final void Function(SessionInfo session) onSignedIn;

  /// Shown above the form, e.g. "your session expired".
  final String? notice;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _totp = TextEditingController();
  final _cookie = TextEditingController();
  bool _needs2fa = false;
  bool _showCookie = false;
  bool _showPassword = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _totp.dispose();
    _cookie.dispose();
    super.dispose();
  }

  Future<void> _run(Future<LoginResult> Function() step) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await step();
      if (!mounted) return;
      switch (res) {
        case LoginSuccess(:final session):
          widget.onSignedIn(session);
        case LoginNeeds2fa():
          setState(() {
            _needs2fa = true;
            _totp.clear();
          });
        case LoginError(:final message):
          setState(() {
            _error = message;
            // An expired challenge sends the user back to email + password.
            if (_needs2fa && !widget.sso.awaiting2fa) _needs2fa = false;
          });
      }
    } catch (_) {
      if (mounted) setState(() => _error = L.t('err_network'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submit() {
    if (_needs2fa) {
      if (_totp.text.trim().isEmpty) return;
      _run(() => widget.sso.verify2fa(_totp.text));
      return;
    }
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = L.t('err_fill_credentials'));
      return;
    }
    _run(() => widget.sso.login(_email.text, _password.text));
  }

  void _cancel2fa() {
    widget.sso.cancel2fa();
    setState(() {
      _needs2fa = false;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: AutofillGroup(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.settings_remote_rounded, color: theme.colorScheme.primary, size: 30),
                            const SizedBox(width: 10),
                            Text(
                              L.t('app_title'),
                              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _needs2fa ? L.t('two_fa_hint') : L.t('sign_in_subtitle'),
                          style: theme.textTheme.bodyMedium,
                        ),
                        if (widget.notice != null && _error == null) ...[
                          const SizedBox(height: 12),
                          Text(widget.notice!, style: TextStyle(color: theme.colorScheme.tertiary)),
                        ],
                        const SizedBox(height: 18),
                        if (!_needs2fa) ...[
                          TextField(
                            key: const Key('login-email'),
                            controller: _email,
                            enabled: !_busy,
                            keyboardType: TextInputType.emailAddress,
                            autocorrect: false,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email, AutofillHints.username],
                            decoration: InputDecoration(labelText: L.t('email'), border: const OutlineInputBorder()),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            key: const Key('login-password'),
                            controller: _password,
                            enabled: !_busy,
                            obscureText: !_showPassword,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.password],
                            decoration: InputDecoration(
                              labelText: L.t('password'),
                              border: const OutlineInputBorder(),
                              suffixIcon: IconButton(
                                tooltip: _showPassword ? L.t('hide_password') : L.t('show_password'),
                                icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
                                onPressed: () => setState(() => _showPassword = !_showPassword),
                              ),
                            ),
                            onSubmitted: (_) => _submit(),
                          ),
                        ] else ...[
                          Text(L.t('two_fa_title'), style: theme.textTheme.titleMedium),
                          const SizedBox(height: 10),
                          TextField(
                            key: const Key('login-2fa'),
                            controller: _totp,
                            enabled: !_busy,
                            autofocus: true,
                            keyboardType: TextInputType.text,
                            autofillHints: const [AutofillHints.oneTimeCode],
                            decoration: InputDecoration(
                              labelText: L.t('two_fa_code'),
                              border: const OutlineInputBorder(),
                            ),
                            onSubmitted: (_) => _submit(),
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            key: const Key('login-error'),
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ],
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _busy ? null : _submit,
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          child: _busy
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                              : Text(_needs2fa ? L.t('verify') : L.t('sign_in')),
                        ),
                        if (_needs2fa)
                          TextButton(onPressed: _busy ? null : _cancel2fa, child: Text(L.t('cancel')))
                        else ...[
                          const SizedBox(height: 4),
                          TextButton(
                            onPressed: () => setState(() => _showCookie = !_showCookie),
                            child: Text(L.t('use_cookie')),
                          ),
                          if (_showCookie) ...[
                            TextField(
                              controller: _cookie,
                              enabled: !_busy,
                              autocorrect: false,
                              decoration: InputDecoration(
                                labelText: L.t('cookie_label'),
                                border: const OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed: _busy ? null : () => _run(() => widget.sso.loginWithCookie(_cookie.text)),
                              child: Text(L.t('connect')),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
