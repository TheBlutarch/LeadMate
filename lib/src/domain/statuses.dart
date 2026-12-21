/// Lead statuses (leads.status), same as the prototype.
const allStatuses = ['new', 'follow-up', 'demo', 'paid', 'no-response', 'not-interested', 'cant-afford', 'do-not-call'];

String statusLabel(String s) => switch (s) {
  'new' || 'active' => 'Active lead',
  'demo' => 'Demo',
  'paid' => 'Paying',
  'follow-up' => 'Follow up',
  'not-interested' => 'Not interested',
  'no-response' => 'No response',
  'do-not-call' => 'Do not call',
  'cant-afford' => 'Can’t afford',
  _ => 'Active lead',
};

/// Outreach has stopped: these never get new follow-ups.
bool isClosedStatus(String s) => s == 'not-interested' || s == 'do-not-call' || s == 'cant-afford';

/// Still being sold to.
bool isOpenStatus(String s) => !isClosedStatus(s) && s != 'paid';

/// People-list filters (chips).
const peopleFilters = <(String, String)>[
  ('active', 'Active leads'),
  ('mine', 'Assigned to me'),
  ('demo', 'Demo'),
  ('paid', 'Paying'),
  ('follow-up', 'Follow up'),
  ('not-interested', 'Not interested'),
  ('no-response', 'No response'),
  ('do-not-call', 'Do not call'),
  ('cant-afford', 'Can’t afford'),
  ('all', 'All'),
];

String taskTypeLabel(String type, {bool reengage = false}) => switch (type) {
  'call' => 'Call',
  'text' => reengage ? 'Re-engage text' : 'Text',
  'reply_check' => 'Reply check',
  'general' => 'To-do',
  'deliver_demo' => 'Demo',
  'ai_review' => 'AI prep',
  'whatsapp_reply' => 'WhatsApp reply',
  _ => type,
};
