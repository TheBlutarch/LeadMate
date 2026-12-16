import '../models.dart';

/// Text templates by situation (organizations.templates overrides these).
const defaultTemplates = <String, String>{
  'checkin': 'Hi {name}, just checking in — were you able to give it a thought? Happy to get on a call again if you have any questions.',
  'tried_calling': 'Hi {name}, I tried calling you just now about {product}. Let me know a good time to call back, or reply here if that is easier.',
  'recap': 'Thanks for your time today, {name}. Quick recap: we discussed {product}. Happy to answer any questions — just reply here.',
  'demo_reminder': 'Hi {name}, a quick reminder about your {product} demo on {when}. Looking forward to it!',
  'payment': 'Hi {name}, sharing the payment details for {product} as discussed: [payment link]. Let me know once it is done or if you have any questions.',
  'renewal': 'Hi {name}, your {product} plan is coming up for renewal. Would you like to continue? Happy to answer any questions.',
  'nudge': 'Hi {name}, just following up on my last message. Would you still like to explore {product}? A quick yes or no works.',
  'reengage': 'Hi {name}, it has been a while since we spoke about {product}. Things may have changed on your side — would a quick chat be worth it now?',
};

const templateLabels = <String, String>{
  'checkin': 'Check-in after a call',
  'tried_calling': 'Missed call',
  'recap': 'Call recap',
  'demo_reminder': 'Demo reminder',
  'payment': 'Payment link',
  'renewal': 'Renewal reminder',
  'nudge': 'No-reply nudge',
  'reengage': 'Re-engage',
};

String templateText(String key, Map<String, dynamic> custom) {
  final c = custom[key];
  if (c is String && c.trim().isNotEmpty) return c;
  return defaultTemplates[key] ?? defaultTemplates['checkin']!;
}

String fillTemplate(String key, Lead? l, Map<String, dynamic> custom, [Map<String, dynamic> vars = const {}]) {
  final v = {
    'name': l != null && l.isNamed ? l.name : 'there',
    'product': (vars['product'] as String?)?.isNotEmpty == true ? vars['product'] : (l?.services ?? l?.interest ?? 'Online OPD'),
    'when': vars['when'] ?? '',
  };
  return templateText(key, custom).replaceAllMapped(RegExp(r'\{(name|product|when)\}'), (m) => '${v[m[1]]}');
}

String taskMessage(Task t, Lead? l, Map<String, dynamic> custom) {
  final ai = t.ai?['exact_message'];
  if (ai is String && ai.trim().isNotEmpty) return ai;
  return fillTemplate(t.template ?? 'checkin', l, custom, t.vars);
}
