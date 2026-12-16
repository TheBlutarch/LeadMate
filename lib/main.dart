import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/auth/auth_gate.dart';
import 'src/config.dart';
import 'src/theme.dart';
import 'src/ui/sheet.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (AppConfig.hasBackend) {
    await Supabase.initialize(url: AppConfig.supabaseUrl, publishableKey: AppConfig.supabaseKey);
  }
  runApp(const LeadMateApp());
}

class LeadMateApp extends StatelessWidget {
  const LeadMateApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LeadMate',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    navigatorKey: navigatorKey,
    scaffoldMessengerKey: messengerKey,
    home: const AuthGate(),
  );
}
