import 'package:supabase_flutter/supabase_flutter.dart';

/// Web never uses the loopback flow.
Future<void> signInWithGoogleDesktop(SupabaseClient client) => throw UnsupportedError('Desktop sign-in is not available on the web.');
