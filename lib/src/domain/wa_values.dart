/// Typed values for WhatsApp templates: the "Advanced" `key=value` editor and
/// the checks the app can make before the database does (docs §5.3, §5.6).
/// The database re-checks everything (validate_whatsapp_values, 22023).
library;

import '../models.dart';

const autoSuffixError = 'Values can’t end in _auto. Whether a variable is filled automatically depends only on its name in the approved template.';

bool endsInAuto(String? v) => (v ?? '').trim().toLowerCase().endsWith('_auto');

/// Manual slots only, one `key=value` line each, in slot order.
String advancedText(WaTemplate t, Map<String, String?> values) => [for (final s in t.manualSlots) '${s.key}=${values[s.key] ?? ''}'].join('\n');

/// Parses the Advanced editor. Returns the values (empty → null) or the errors.
/// Every manual slot must be listed exactly once; auto slots and unknown keys are refused.
({Map<String, String?> values, List<String> errors}) parseAdvanced(WaTemplate t, String text) {
  final values = <String, String?>{};
  final errors = <String>[];
  final seen = <String>{};
  final manual = {for (final s in t.manualSlots) s.key};
  final auto = {for (final s in t.autoSlots) s.key};
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) {
      errors.add('Line ${i + 1}: write it as name=value');
      continue;
    }
    final key = line.substring(0, eq).trim();
    final value = line.substring(eq + 1).trim();
    if (auto.contains(key)) {
      errors.add('$key is filled automatically and has no default');
    } else if (!manual.contains(key)) {
      errors.add('${t.name} has no variable $key');
    } else if (!seen.add(key)) {
      errors.add('$key is listed twice');
    } else if (endsInAuto(value)) {
      errors.add(autoSuffixError);
    } else {
      values[key] = value.isEmpty ? null : value;
    }
  }
  for (final k in manual.difference(seen)) {
    errors.add('Missing $k');
  }
  return (values: values, errors: errors);
}

/// Checks typed values before sending (campaign, first message): every manual
/// slot needs a value, none may end in _auto, media needs an https link.
List<String> checkValues(WaTemplate t, Map<String, String?> values) {
  final errors = <String>[];
  for (final s in t.manualSlots) {
    final v = (values[s.key] ?? '').trim();
    if (v.isEmpty) {
      errors.add('Enter a value for ${s.label}');
    } else if (endsInAuto(v)) {
      errors.add(autoSuffixError);
    } else if (s.isMedia && !v.toLowerCase().startsWith('https://')) {
      errors.add('${s.label} must be a link starting with https://');
    }
  }
  return errors.toSet().toList();
}

/// Starting values for a send: the admin defaults of the template's manual slots,
/// keeping anything already typed for a slot that still exists.
Map<String, String> startingValues(WaTemplate t, [Map<String, String>? typed]) => {
  for (final s in t.manualSlots) s.key: (typed?[s.key] ?? '').isNotEmpty ? typed![s.key]! : (t.defaults[s.key] ?? ''),
};

/// Status chip text and tone (green / amber / red) for a template (docs §5.3).
({String label, String tone}) templateStatus(WaTemplate t) {
  if (t.removedAt != null) return (label: 'Deleted in WhatsApp', tone: 'red');
  if (!t.supported) return (label: 'Not supported${t.unsupportedReason != null ? ': ${t.unsupportedReason}' : ''}', tone: 'red');
  final reason = t.statusReason != null ? ' — ${t.statusReason}' : '';
  return switch (t.status) {
    'APPROVED' when t.flaggedDisableDate != null => (label: 'Flagged: WhatsApp may disable it on ${t.flaggedDisableDate}', tone: 'amber'),
    'APPROVED' => (label: 'Approved', tone: 'green'),
    'PAUSED' => (label: 'Paused$reason', tone: 'amber'),
    'PENDING' => (label: 'Pending review', tone: 'amber'),
    'IN_APPEAL' => (label: 'In appeal', tone: 'amber'),
    _ => (label: '${t.status.isEmpty ? 'Unknown' : t.status[0] + t.status.substring(1).toLowerCase().replaceAll('_', ' ')}$reason', tone: 'red'),
  };
}

String categoryLabel(String? c) => c == null || c.isEmpty ? '' : c[0].toUpperCase() + c.substring(1).toLowerCase();
