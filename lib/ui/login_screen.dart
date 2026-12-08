import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/sso_client.dart';
import '../i18n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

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
          // Lets the password manager offer to save the credentials.
          TextInput.finishAutofillContext();
          Haptics.confirm();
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

  void _cookieLogin() {
    if (_cookie.text.trim().isEmpty) return;
    _run(() => widget.sso.loginWithCookie(_cookie.text));
  }

  void _cancel2fa() {
    widget.sso.cancel2fa();
    setState(() {
      _needs2fa = false;
      _error = null;
    });
  }

  Widget _credentialsForm() {
    return Column(
      key: const ValueKey('credentials'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('login-email'),
          controller: _email,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.email, AutofillHints.username],
          decoration: InputDecoration(labelText: L.t('email'), prefixIcon: const Icon(Icons.alternate_email_rounded)),
        ),
        const SizedBox(height: Space.md),
        TextField(
          key: const Key('login-password'),
          controller: _password,
          enabled: !_busy,
          obscureText: !_showPassword,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.password],
          decoration: InputDecoration(
            labelText: L.t('password'),
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              tooltip: _showPassword ? L.t('hide_password') : L.t('show_password'),
              icon: Icon(_showPassword ? Icons.visibility_off_rounded : Icons.visibility_rounded),
              onPressed: () => setState(() => _showPassword = !_showPassword),
            ),
          ),
          onSubmitted: (_) => _submit(),
        ),
      ],
    );
  }

  Widget _twoFaForm(ThemeData theme) {
    return Column(
      key: const ValueKey('2fa'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.verified_user_outlined, color: theme.colorScheme.primary),
            const SizedBox(width: Space.sm),
            Expanded(child: Text(L.t('two_fa_title'), style: theme.textTheme.titleMedium)),
          ],
        ),
        const SizedBox(height: Space.md),
        TextField(
          key: const Key('login-2fa'),
          controller: _totp,
          enabled: !_busy,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.oneTimeCode],
          style: theme.textTheme.titleMedium?.copyWith(letterSpacing: 2),
          decoration: InputDecoration(labelText: L.t('two_fa_code'), prefixIcon: const Icon(Icons.pin_outlined)),
          onSubmitted: (_) => _submit(),
        ),
      ],
    );
  }

  Widget _message(ThemeData theme, String text, {required bool error}) {
    final cs = theme.colorScheme;
    final bg = error ? cs.errorContainer : cs.tertiaryContainer;
    final fg = error ? cs.onErrorContainer : cs.onTertiaryContainer;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(color: bg, borderRadius: Radii.smAll),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(error ? Icons.error_outline_rounded : Icons.info_outline_rounded, size: 20, color: fg),
            const SizedBox(width: Space.sm),
            Expanded(
              child: Text(
                text,
                key: error ? const Key('login-error') : null,
                style: theme.textTheme.bodyMedium?.copyWith(color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const motion = Duration(milliseconds: 220);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) => SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.xl),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: (viewport.maxHeight - Space.xl * 2).clamp(0, double.infinity)),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: AutofillGroup(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Center(child: BrandLogo(size: 88)),
                        const SizedBox(height: Space.lg),
                        Semantics(
                          header: true,
                          child: Text(
                            L.t('app_title'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall,
                          ),
                        ),
                        const SizedBox(height: Space.sm),
                        AnimatedSwitcher(
                          duration: motion,
                          child: Text(
                            _needs2fa ? L.t('two_fa_hint') : L.t('sign_in_subtitle'),
                            key: ValueKey(_needs2fa),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                        const SizedBox(height: Space.xl),
                        Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(Space.xl),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                AnimatedSize(
                                  duration: motion,
                                  curve: Curves.easeOutCubic,
                                  alignment: Alignment.topCenter,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      if (_error != null) ...[
                                        _message(theme, _error!, error: true),
                                        const SizedBox(height: Space.lg),
                                      ] else if (widget.notice != null) ...[
                                        _message(theme, widget.notice!, error: false),
                                        const SizedBox(height: Space.lg),
                                      ],
                                    ],
                                  ),
                                ),
                                AnimatedSwitcher(
                                  duration: motion,
                                  child: _needs2fa ? _twoFaForm(theme) : _credentialsForm(),
                                ),
                                const SizedBox(height: Space.lg),
                                FilledButton(
                                  key: const Key('login-submit'),
                                  onPressed: _busy ? null : _submit,
                                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                                  child: AnimatedSwitcher(
                                    duration: motion,
                                    child: _busy
                                        ? SizedBox(
                                            key: const ValueKey('busy'),
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.5,
                                              semanticsLabel: L.t('loading'),
                                              color: cs.onSurface.withValues(alpha: 0.6),
                                            ),
                                          )
                                        : Text(
                                            _needs2fa ? L.t('verify') : L.t('sign_in'),
                                            key: ValueKey(_needs2fa),
                                          ),
                                  ),
                                ),
                                if (_needs2fa) ...[
                                  const SizedBox(height: Space.xs),
                                  TextButton(onPressed: _busy ? null : _cancel2fa, child: Text(L.t('cancel'))),
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (!_needs2fa) ...[
                          const SizedBox(height: Space.md),
                          TextButton.icon(
                            onPressed: _busy ? null : () => setState(() => _showCookie = !_showCookie),
                            icon: Icon(_showCookie ? Icons.expand_less_rounded : Icons.cookie_outlined, size: 20),
                            label: Text(_showCookie ? L.t('hide_cookie') : L.t('use_cookie')),
                          ),
                          AnimatedSize(
                            duration: motion,
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.topCenter,
                            child: !_showCookie
                                ? const SizedBox(width: double.infinity)
                                : Padding(
                                    padding: const EdgeInsets.only(top: Space.sm),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        TextField(
                                          key: const Key('login-cookie'),
                                          controller: _cookie,
                                          enabled: !_busy,
                                          autocorrect: false,
                                          enableSuggestions: false,
                                          decoration: InputDecoration(labelText: L.t('cookie_label')),
                                          onSubmitted: (_) => _cookieLogin(),
                                        ),
                                        const SizedBox(height: Space.sm),
                                        OutlinedButton(
                                          onPressed: _busy ? null : _cookieLogin,
                                          child: Text(L.t('connect')),
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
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
