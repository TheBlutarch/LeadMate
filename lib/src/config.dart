/// Build-time configuration, passed with `--dart-define-from-file=env.json`
/// (see env.example.json). Nothing secret lives here: the publishable/anon key
/// is designed to ship in apps; row level security protects the data.
class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

  /// Run without a backend on sample data (no sign-in, nothing is saved).
  static const demo = bool.fromEnvironment('DEMO');

  /// Deep link used by Android/iOS to return from Google sign-in.
  /// Must be in Supabase → Authentication → URL Configuration → Redirect URLs.
  static const mobileRedirect = 'com.medcortico.leadmate://login-callback';

  /// Loopback ports for Google sign-in on Windows/macOS/Linux. The first free
  /// one is used; add `http://127.0.0.1:<port>/auth-callback` for each to the
  /// Supabase redirect URLs.
  static const desktopPorts = [53682, 53683, 53684];

  static bool get hasBackend => !demo && supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
}
