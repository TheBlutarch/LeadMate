import 'package:flutter/material.dart';

/// Colours and shapes from the approved prototype (style.css).
class LmColors {
  static const ink = Color(0xFF182036);
  static const muted = Color(0xFF758097);
  static const bg = Color(0xFFF7F7FB);
  static const card = Colors.white;
  static const line = Color(0xFFE9EAF1);
  static const brand = Color(0xFF6155E8);
  static const brandDark = Color(0xFF4438BD);
  static const label = Color(0xFF5C6478);
  static const inputBorder = Color(0xFFDEDFEA);
  static const secondaryBg = Color(0xFFF0EFF8);
  static const secondaryFg = Color(0xFF4C4783);
  static const activeTabBg = Color(0xFFE5E3FC);
  static const activeTabFg = Color(0xFF4D43C2);
  static const optionFg = Color(0xFF4F5770);
  static const optionSelBg = Color(0xFFE8E6FC);
  static const optionSelBorder = Color(0xFF9C95ED);
  static const optionSelFg = Color(0xFF453BB4);
  static const noticeBg = Color(0xFFFFF7E9);
  static const noticeFg = Color(0xFF8B5E21);
  static const aiNoteBg = Color(0xFFF3F2FF);
  static const aiNoteFg = Color(0xFF3D3591);
  static const avatarBg = Color(0xFFECEBFA);
  static const avatarFg = Color(0xFF5046BD);
  static const overdue = Color(0xFFE0A040);
  static const overdueFg = Color(0xFFB0721F);
  static const toast = Color(0xFF222842);
  static const danger = Color(0xFFC23E4F);
  static const dangerBg = Color(0xFFFFF0F1);
  static const subtleCard = Color(0xFFF0EFF9);
  static const pill = Color(0xFFEEEFF7);
  static const empty = Color(0xFFD8DAE5);
  static const navIdle = Color(0xFF8D94A7);
  static const checkBorder = Color(0xFFC8CBDA);
}

/// Status badge colours.
({Color bg, Color fg}) statusColors(String status) => switch (status) {
  'new' => (bg: const Color(0xFFE8E6FC), fg: const Color(0xFF4D43C2)),
  'follow-up' => (bg: const Color(0xFFFFF0DD), fg: const Color(0xFF9B651D)),
  'demo' => (bg: const Color(0xFFE2F0FF), fg: const Color(0xFF2A62A8)),
  'paid' => (bg: const Color(0xFFE3F8ED), fg: const Color(0xFF23754E)),
  'no-response' => (bg: const Color(0xFFF2F2F6), fg: const Color(0xFF6C7286)),
  _ => (bg: const Color(0xFFFFF0F1), fg: const Color(0xFFB2404F)),
};

ThemeData buildTheme({String? fontFamily}) {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: fontFamily,
    colorScheme: ColorScheme.fromSeed(seedColor: LmColors.brand, primary: LmColors.brand, surface: Colors.white),
    scaffoldBackgroundColor: LmColors.bg,
    visualDensity: VisualDensity.standard,
  );
  OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(11),
    borderSide: BorderSide(color: c, width: w),
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: LmColors.ink, displayColor: LmColors.ink),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.all(12),
      hintStyle: const TextStyle(color: LmColors.muted, fontSize: 15),
      border: border(LmColors.inputBorder),
      enabledBorder: border(LmColors.inputBorder),
      focusedBorder: border(LmColors.brand, 2),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: LmColors.toast,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    dividerColor: LmColors.line,
  );
}
