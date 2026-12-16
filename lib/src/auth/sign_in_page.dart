import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../theme.dart';
import '../ui/common.dart';
import '../util/contact.dart';
import 'desktop_oauth_stub.dart' if (dart.library.io) 'desktop_oauth_io.dart';

bool get _isMobile => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
bool get _isDesktop => !kIsWeb && !_isMobile;

/// Where email links (confirm, reset password) and web OAuth return to.
String? get authRedirect {
  if (kIsWeb) return '${Uri.base.origin}${Uri.base.path}';
  if (_isMobile) return AppConfig.mobileRedirect;
  return null; // desktop: the Supabase Site URL (the web app) handles email links
}

String friendlyAuthError(Object e) {
  final s = e is AuthException ? e.message : e.toString().replaceFirst('Exception: ', '');
  if (s.contains('Invalid login credentials')) return 'Wrong email or password.';
  if (s.contains('Email not confirmed')) return 'Confirm your email first — check your inbox for the link.';
  if (s.contains('User already registered')) return 'That email already has an account. Sign in instead.';
  return s;
}

class SignInPage extends StatefulWidget {
  const SignInPage({super.key});
  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final email = TextEditingController(), password = TextEditingController(), name = TextEditingController();
  String mode = 'signin'; // signin | signup | reset
  String? error, info;
  bool busy = false;

  SupabaseClient get _sb => Supabase.instance.client;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      busy = true;
      error = null;
      info = null;
    });
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => error = friendlyAuthError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _google() => _run(() async {
    if (_isDesktop) {
      await signInWithGoogleDesktop(_sb);
    } else {
      await _sb.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: authRedirect,
        authScreenLaunchMode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
      );
    }
  });

  Future<void> _submit() => _run(() async {
    final e = email.text.trim().toLowerCase();
    if (!looksLikeEmail(e)) throw Exception('Enter your email address.');
    if (mode == 'reset') {
      await _sb.auth.resetPasswordForEmail(e, redirectTo: authRedirect);
      setState(() => info = 'If $e has an account, a reset link is on its way.');
      return;
    }
    if (password.text.length < 8) throw Exception('Passwords have at least 8 characters.');
    if (mode == 'signup') {
      final res = await _sb.auth.signUp(
        email: e,
        password: password.text,
        emailRedirectTo: authRedirect,
        data: {if (name.text.trim().isNotEmpty) 'full_name': name.text.trim()},
      );
      if (res.session == null) setState(() => info = 'Check your inbox and click the link to confirm $e, then sign in.');
      return;
    }
    await _sb.auth.signInWithPassword(email: e, password: password.text);
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Container(
              padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: LmColors.line),
                boxShadow: const [BoxShadow(color: Color(0x14182036), blurRadius: 30, offset: Offset(0, 10))],
              ),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const BrandMark(),
                    const SizedBox(height: 18),
                    Text(
                      mode == 'signup'
                          ? 'Create your account'
                          : mode == 'reset'
                          ? 'Reset your password'
                          : 'Sign in',
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Muted(
                      mode == 'signup'
                          ? 'Use the email address your admin invited.'
                          : mode == 'reset'
                          ? 'We’ll email you a link to choose a new password.'
                          : 'Your team’s follow-ups, in one calm place.',
                    ),
                    const SizedBox(height: 18),
                    if (mode == 'signin') ...[
                      OutlinedButton.icon(
                        onPressed: busy ? null : _google,
                        icon: const Text(
                          'G',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: Color(0xFF4285F4)),
                        ),
                        label: const Text('Continue with Google'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          foregroundColor: LmColors.ink,
                          side: const BorderSide(color: LmColors.inputBorder),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 14),
                        child: Row(
                          children: [
                            Expanded(child: Divider()),
                            Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Muted('or', size: 13)),
                            Expanded(child: Divider()),
                          ],
                        ),
                      ),
                    ],
                    if (mode == 'signup')
                      LmField(
                        label: 'Your name',
                        child: TextField(controller: name, autofillHints: const [AutofillHints.name]),
                      ),
                    LmField(
                      label: 'Email',
                      child: TextField(controller: email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.email]),
                    ),
                    if (mode != 'reset')
                      LmField(
                        label: 'Password',
                        child: TextField(
                          controller: password,
                          obscureText: true,
                          autofillHints: [mode == 'signup' ? AutofillHints.newPassword : AutofillHints.password],
                          onSubmitted: (_) => _submit(),
                        ),
                      ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(error!, style: const TextStyle(color: Color(0xFFB3261E), fontSize: 13)),
                      ),
                    if (info != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Notice(body: info),
                      ),
                    LmButton(
                      mode == 'signup'
                          ? 'Create account'
                          : mode == 'reset'
                          ? 'Send reset link'
                          : 'Sign in with email',
                      busy: busy,
                      onPressed: _submit,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        if (mode != 'signin') LinkAction('Back to sign in', onTap: () => setState(() => mode = 'signin')),
                        if (mode == 'signin') LinkAction('Create account', onTap: () => setState(() => mode = 'signup')),
                        if (mode == 'signin') LinkAction('Forgot password?', onTap: () => setState(() => mode = 'reset')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key});
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 27,
        height: 27,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: LmColors.brand, borderRadius: BorderRadius.circular(9)),
        child: const Text(
          'L',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
      ),
      const SizedBox(width: 9),
      const Text('LeadMate', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19, letterSpacing: -0.6)),
    ],
  );
}

/// After following a password-reset link.
class NewPasswordPage extends StatefulWidget {
  const NewPasswordPage({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<NewPasswordPage> createState() => _NewPasswordPageState();
}

class _NewPasswordPageState extends State<NewPasswordPage> {
  final c = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (c.text.length < 8) return setState(() => error = 'Use at least 8 characters.');
    setState(() => busy = true);
    try {
      await Supabase.instance.client.auth.updateUser(UserAttributes(password: c.text));
      widget.onDone();
    } catch (e) {
      setState(() => error = friendlyAuthError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const BrandMark(),
              const SizedBox(height: 18),
              const Text('Choose a new password', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              const SizedBox(height: 18),
              LmField(
                label: 'New password',
                child: TextField(controller: c, obscureText: true, autofillHints: const [AutofillHints.newPassword]),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(error!, style: const TextStyle(color: Color(0xFFB3261E))),
                ),
              LmButton('Save password', busy: busy, onPressed: _save),
            ],
          ),
        ),
      ),
    ),
  );
}
