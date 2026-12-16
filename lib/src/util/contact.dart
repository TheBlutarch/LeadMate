/// Contact helpers, same rules as the prototype and the database's
/// normalize_phone(): "+…" kept, "00…" international, 11 digits with a
/// leading 0 drop it, 10 digits get the default country code.
library;

final _phoneLike = RegExp(r'^\+?[\d\s()-]{7,}$');

bool looksLikePhone(String s) => _phoneLike.hasMatch(s.trim());
bool looksLikeInstagram(String s) => s.trim().startsWith('@');
bool looksLikeEmail(String s) => s.contains('@') && !s.trim().startsWith('@');

/// Digits with country code (no '+'), or '' when there is no usable number.
String phoneDigits(String? raw, {String countryCode = '91'}) {
  final r = (raw ?? '').trim();
  if (r.isEmpty) return '';
  var plus = r.startsWith('+');
  var d = r.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('00')) {
    d = d.substring(2);
    plus = true;
  }
  if (d.isEmpty) return '';
  if (plus) return d;
  if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
  final cc = countryCode.replaceAll(RegExp(r'\D'), '');
  return d.length == 10 && cc.isNotEmpty ? cc + d : d;
}

/// What we store in leads.phone: `+<digits>`.
String? normalizePhone(String? raw, {String countryCode = '91'}) {
  final d = phoneDigits(raw, countryCode: countryCode);
  return d.isEmpty ? null : '+$d';
}

/// "instagram.com/abc/" or "@abc" → "@abc".
String? normalizeInstagram(String? raw) {
  var s = (raw ?? '').trim();
  if (s.isEmpty) return null;
  final m = RegExp(r'instagram\.com/([A-Za-z0-9._]+)', caseSensitive: false).firstMatch(s);
  if (m != null) s = m.group(1)!;
  s = s.replaceFirst(RegExp(r'^@+'), '');
  return s.isEmpty ? null : '@$s';
}

String igHandle(String? s) => (s ?? '').trim().replaceFirst(RegExp(r'^@'), '');

/// Same person? Phones by digits (with country code), handles without "@",
/// emails case-insensitively.
String contactKey(String kind, String? v, {String countryCode = '91'}) {
  final s = (v ?? '').trim().toLowerCase();
  if (s.isEmpty) return '';
  return switch (kind) {
    'phone' => phoneDigits(s, countryCode: countryCode),
    'instagram' => s.replaceFirst(RegExp(r'^@'), ''),
    _ => s,
  };
}

String initials(String? name) {
  final w = (name ?? '?')
      .replaceFirst(RegExp(r'^(dr|mr|mrs|ms)\.?\s+', caseSensitive: false), '')
      .trim()
      .split(RegExp(r'\s+'))
      .where((x) => x.isNotEmpty)
      .toList();
  if (w.isEmpty) return '?';
  return ((w.first[0]) + (w.length > 1 ? w.last[0] : '')).toUpperCase();
}

String firstName(String? fullName) {
  final s = (fullName ?? '').trim();
  return s.isEmpty ? '' : s.split(RegExp(r'\s+')).first;
}
