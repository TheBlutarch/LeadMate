import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../data/memory_repository.dart';
import '../data/repository.dart';
import '../data/supabase_repository.dart';
import '../models.dart';
import '../state/workspace.dart';
import '../theme.dart';
import '../ui/common.dart';
import '../ui/home_shell.dart';
import '../ui/sheet.dart';
import '../util/dates.dart';
import 'sign_in_page.dart';

/// Signed out → sign-in page. Signed in → claim_membership(): a member row
/// opens the workspace; no row (not invited) → "no access".
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  StreamSubscription<AuthState>? _sub;
  Workspace? ws;
  String? _userId;
  bool claiming = false, noAccess = false, recovering = false;
  String? claimError;

  @override
  void initState() {
    super.initState();
    if (!AppConfig.hasBackend) {
      final repo = MemoryRepository.demo(today: ymd(DateTime.now()));
      ws = Workspace(repo: repo, me: repo.me, toast: showToast)..load();
      return;
    }
    final auth = Supabase.instance.client.auth;
    _sub = auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.passwordRecovery) setState(() => recovering = true);
      _onSession(s.session);
    });
    _onSession(auth.currentSession);
  }

  @override
  void dispose() {
    _sub?.cancel();
    ws?.dispose();
    super.dispose();
  }

  Future<void> _onSession(Session? session) async {
    final uid = session?.user.id;
    if (uid == _userId) return;
    _userId = uid;
    ws?.dispose();
    setState(() {
      ws = null;
      noAccess = false;
      claimError = null;
    });
    if (uid != null) await _claim();
  }

  Future<void> _claim() async {
    setState(() {
      claiming = true;
      claimError = null;
    });
    final client = Supabase.instance.client;
    final Repository repo = SupabaseRepository(client);
    try {
      final Member? me = await repo.claimMembership();
      if (!mounted || client.auth.currentUser?.id != _userId) return;
      if (me == null) {
        setState(() => noAccess = true);
      } else {
        setState(() => ws = Workspace(repo: repo, me: me, toast: showToast)..load());
      }
    } catch (e) {
      if (mounted) setState(() => claimError = describeError(e));
    } finally {
      if (mounted) setState(() => claiming = false);
    }
  }

  Future<void> _signOut() => Supabase.instance.client.auth.signOut();

  @override
  Widget build(BuildContext context) {
    if (recovering && AppConfig.hasBackend) return NewPasswordPage(onDone: () => setState(() => recovering = false));
    final w = ws;
    if (w != null) {
      return WorkspaceScope(
        workspace: w,
        child: AppConfig.hasBackend
            ? const HomeShell()
            : const Banner(message: 'DEMO', location: BannerLocation.topEnd, color: LmColors.brand, child: HomeShell()),
      );
    }
    if (!AppConfig.hasBackend) return const SizedBox.shrink();
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return const SignInPage();
    if (claiming) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return _NoAccess(
      email: user.email ?? '',
      error: claimError,
      unverified: user.emailConfirmedAt == null,
      noAccess: noAccess,
      onRetry: _claim,
      onSignOut: _signOut,
    );
  }
}

class _NoAccess extends StatelessWidget {
  const _NoAccess({required this.email, required this.error, required this.unverified, required this.noAccess, required this.onRetry, required this.onSignOut});
  final String email;
  final String? error;
  final bool unverified, noAccess;
  final VoidCallback onRetry, onSignOut;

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
              Text(
                error != null ? 'Could not check your access' : 'You’re not on a team yet',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Muted(
                error ??
                    (unverified
                        ? 'Confirm $email first (check your inbox), then try again.'
                        : 'You’re signed in as $email, but nobody has invited this address. Ask your LeadMate admin to invite it, then tap Try again.'),
              ),
              const SizedBox(height: 18),
              LmButton('Try again', onPressed: onRetry),
              const SizedBox(height: 9),
              LmButton.secondary('Sign out', onPressed: onSignOut),
            ],
          ),
        ),
      ),
    ),
  );
}
