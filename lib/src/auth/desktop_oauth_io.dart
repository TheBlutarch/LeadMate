import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';

/// Google sign-in on Windows/macOS/Linux: open the browser, receive the PKCE
/// code on a one-off local web server, exchange it for a session.
Future<void> signInWithGoogleDesktop(SupabaseClient client) async {
  HttpServer? server;
  for (final port in AppConfig.desktopPorts) {
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      break;
    } catch (_) {}
  }
  if (server == null) {
    throw Exception('Could not open a local port for sign-in (${AppConfig.desktopPorts.join(', ')} are busy).');
  }
  final redirect = 'http://127.0.0.1:${server.port}/auth-callback';
  try {
    final res = await client.auth.getOAuthSignInUrl(provider: OAuthProvider.google, redirectTo: redirect);
    if (!await launchUrl(Uri.parse(res.url), mode: LaunchMode.externalApplication)) {
      throw Exception('Could not open the browser for sign-in.');
    }
    await for (final req in server.timeout(const Duration(minutes: 5))) {
      if (req.uri.path != '/auth-callback') {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        continue;
      }
      final code = req.uri.queryParameters['code'];
      final error = req.uri.queryParameters['error_description'] ?? req.uri.queryParameters['error'];
      req.response.headers.contentType = ContentType.html;
      req.response.write(
        '<!doctype html><meta charset="utf-8"><title>LeadMate</title>'
        '<body style="font-family:system-ui;display:grid;place-items:center;height:90vh;color:#182036">'
        '<div style="text-align:center"><h2>${code != null ? 'You’re signed in' : 'Sign-in did not finish'}</h2>'
        '<p style="color:#758097">You can close this tab and return to LeadMate.</p></div>',
      );
      await req.response.close();
      if (code == null) throw Exception(error ?? 'Sign-in was cancelled.');
      await client.auth.exchangeCodeForSession(code);
      return;
    }
  } on TimeoutException {
    throw Exception('Sign-in timed out. Try again.');
  } finally {
    await server.close(force: true);
  }
}
