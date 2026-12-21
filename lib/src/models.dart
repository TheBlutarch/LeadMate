/// Rows of the LeadMate Supabase schema (baseline 01–08 + 09_production_rewrite).
/// Classes are mutable on purpose: the workflow engine edits working copies and
/// the transaction diffs them against the originals to build the changeset.
library;

import 'util/dates.dart';

Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
DateTime? _ts(Object? v) => DateTime.tryParse(v?.toString() ?? '')?.toLocal();
String? _str(Object? v) {
  final s = v?.toString();
  return (s == null || s.isEmpty) ? null : s;
}

num? _num(Object? v) => v is num ? v : (v == null ? null : num.tryParse(v.toString()));
int? _int(Object? v) => _num(v)?.toInt();
String? _date(Object? v) => v?.toString().substring(0, 10);

// ----------------------------------------------------------------------------- leads

class Lead {
  Lead({
    required this.id,
    required this.organizationId,
    required this.assignedTo,
    required this.createdBy,
    required this.name,
    this.contact,
    this.phone,
    this.instagram,
    this.email,
    this.interest,
    this.memory,
    this.status = 'new',
    this.specialty,
    this.location,
    this.source = 'manual',
    this.formData,
    Map<String, dynamic>? profile,
    Map<String, dynamic>? productInterests,
    this.nextActionDate,
    this.nextActionTime,
    this.demoStatus,
    this.demoStage,
    this.demoDate,
    this.demoNote,
    this.isClient = false,
    this.services,
    this.oneTimeAmount,
    this.monthlyAmount,
    this.monthsPaid,
    this.planMonths,
    this.statusChangedAt,
    this.convertedAt,
    this.createdAt,
    this.updatedAt,
    this.lastInteractionAt,
    this.lastMessageSentAt,
    this.totalMessagesSent = 0,
    this.totalMessagesFailed = 0,
  }) : profile = profile ?? {},
       productInterests = productInterests ?? {};

  String id, organizationId, assignedTo, createdBy, name;
  String? contact, phone, instagram, email, interest, memory;
  String status;
  String? specialty, location;
  String source;
  Map<String, dynamic>? formData;
  Map<String, dynamic> profile; // latest call answers: {duration, followers}
  Map<String, dynamic> productInterests;
  String? nextActionDate, nextActionTime;
  String? demoStatus; // active | feedback_due | feedback_done | paid | not-interested
  String? demoStage; // requested | delivered | approved | production
  String? demoDate, demoNote;
  bool isClient;
  String? services;
  num? oneTimeAmount, monthlyAmount;
  int? monthsPaid, planMonths;
  // server-maintained
  DateTime? statusChangedAt, convertedAt, createdAt, updatedAt, lastInteractionAt, lastMessageSentAt;
  int totalMessagesSent, totalMessagesFailed;

  bool get fromWebsiteForm => source == 'opnforms';
  bool get hasBilling => oneTimeAmount != null || monthlyAmount != null;
  bool get isNamed => name.trim().isNotEmpty && name != 'Unnamed lead' && name != 'Unnamed';

  factory Lead.fromJson(Map<String, dynamic> j) => Lead(
    id: j['id'],
    organizationId: j['organization_id'],
    assignedTo: j['assigned_to'],
    createdBy: j['created_by'],
    name: (j['name'] ?? 'Unnamed lead').toString(),
    contact: _str(j['contact']),
    phone: _str(j['phone']),
    instagram: _str(j['instagram']),
    email: _str(j['email']),
    interest: _str(j['interest']),
    memory: _str(j['memory']),
    status: (j['status'] ?? 'new').toString(),
    specialty: _str(j['specialty']),
    location: _str(j['location']),
    source: (j['source'] ?? 'manual').toString(),
    formData: j['form_data'] == null ? null : _map(j['form_data']),
    profile: _map(j['profile']),
    productInterests: _map(j['product_interests']),
    nextActionDate: _date(j['next_action_date']),
    nextActionTime: hhmm(j['next_action_time']),
    demoStatus: _str(j['demo_status']),
    demoStage: _str(j['demo_stage']),
    demoDate: _date(j['demo_date']),
    demoNote: _str(j['demo_note']),
    isClient: j['is_client'] == true,
    services: _str(j['services']),
    oneTimeAmount: _num(j['one_time_amount']),
    monthlyAmount: _num(j['monthly_amount']),
    monthsPaid: _int(j['months_paid']),
    planMonths: _int(j['plan_months']),
    statusChangedAt: _ts(j['status_changed_at']),
    convertedAt: _ts(j['converted_at']),
    createdAt: _ts(j['created_at']),
    updatedAt: _ts(j['updated_at']),
    lastInteractionAt: _ts(j['last_interaction_at']),
    lastMessageSentAt: _ts(j['last_message_sent_at']),
    totalMessagesSent: _int(j['total_messages_sent']) ?? 0,
    totalMessagesFailed: _int(j['total_messages_failed']) ?? 0,
  );

  /// Columns the app writes (apply_changeset whitelist).
  Map<String, dynamic> toRow() => {
    'id': id,
    'assigned_to': assignedTo,
    'name': name,
    'phone': phone,
    'instagram': instagram,
    'email': email,
    'interest': interest,
    'memory': memory,
    'status': status,
    'specialty': specialty,
    'location': location,
    'source': source,
    'form_data': formData,
    'profile': profile,
    'product_interests': productInterests,
    'next_action_date': nextActionDate,
    'next_action_time': nextActionTime,
    'demo_status': demoStatus,
    'demo_stage': demoStage,
    'demo_date': demoDate,
    'demo_note': demoNote,
    'is_client': isClient,
    'services': services,
    'one_time_amount': oneTimeAmount,
    'monthly_amount': monthlyAmount,
    'months_paid': monthsPaid,
    'plan_months': planMonths,
  };

  Map<String, dynamic> toJson() => {
    ...toRow(),
    'organization_id': organizationId,
    'created_by': createdBy,
    'contact': contact,
    'status_changed_at': statusChangedAt?.toUtc().toIso8601String(),
    'converted_at': convertedAt?.toUtc().toIso8601String(),
    'created_at': createdAt?.toUtc().toIso8601String(),
    'updated_at': updatedAt?.toUtc().toIso8601String(),
    'last_interaction_at': lastInteractionAt?.toUtc().toIso8601String(),
    'last_message_sent_at': lastMessageSentAt?.toUtc().toIso8601String(),
    'total_messages_sent': totalMessagesSent,
    'total_messages_failed': totalMessagesFailed,
  };

  Lead clone() => Lead.fromJson(_deepCopy(toJson()));
}

// ----------------------------------------------------------------------------- tasks

class Task {
  Task({
    required this.id,
    required this.organizationId,
    required this.userId,
    this.leadId,
    required this.type,
    required this.title,
    this.note,
    required this.dueDate,
    this.dueTime,
    this.ai,
    this.isDone = false,
    this.closedReason,
    this.completedAt,
    this.template,
    this.attempt = 1,
    this.isReengage = false,
    this.isDemoFeedback = false,
    this.isRenewal = false,
    Map<String, dynamic>? meta,
    this.createdAt,
  }) : meta = meta ?? {};

  String id, organizationId, userId;
  String? leadId;
  String type; // call | text | reply_check | general | deliver_demo | ai_review | whatsapp_reply
  String title;
  String? note;
  String dueDate;
  String? dueTime;
  Map<String, dynamic>? ai; // ai_guidance: exact_message, pre_call_brief, call_goal, next_best_action
  bool isDone;
  String? closedReason;
  DateTime? completedAt;
  String? template;
  int attempt;
  bool isReengage, isDemoFeedback, isRenewal;
  Map<String, dynamic> meta; // vars, sent_on, sent_message, text_logged, reschedule_reason
  DateTime? createdAt;

  Map<String, dynamic> get vars => _map(meta['vars']);
  String get sortKey => '$dueDate${dueTime ?? '99:99'}';

  factory Task.fromJson(Map<String, dynamic> j) => Task(
    id: j['id'],
    organizationId: j['organization_id'],
    userId: j['user_id'],
    leadId: _str(j['lead_id']),
    type: j['type'],
    title: (j['title'] ?? '').toString(),
    note: _str(j['note']),
    dueDate: _date(j['due_date'])!,
    dueTime: hhmm(j['due_time']),
    ai: j['ai_guidance'] == null ? null : _map(j['ai_guidance']),
    isDone: j['is_done'] == true,
    closedReason: _str(j['closed_reason']),
    completedAt: _ts(j['completed_at']),
    template: _str(j['template']),
    attempt: _int(j['attempt']) ?? 1,
    isReengage: j['is_reengage'] == true,
    isDemoFeedback: j['is_demo_feedback'] == true,
    isRenewal: j['is_renewal'] == true,
    meta: _map(j['meta']),
    createdAt: _ts(j['created_at']),
  );

  Map<String, dynamic> toRow() => {
    'id': id,
    'user_id': userId,
    'lead_id': leadId,
    'type': type,
    'title': title,
    'note': note,
    'due_date': dueDate,
    'due_time': dueTime,
    'ai_guidance': ai,
    'is_done': isDone,
    'closed_reason': closedReason,
    'completed_at': completedAt?.toUtc().toIso8601String(),
    'template': template,
    'attempt': attempt,
    'is_reengage': isReengage,
    'is_demo_feedback': isDemoFeedback,
    'is_renewal': isRenewal,
    'meta': meta,
  };

  Map<String, dynamic> toJson() => {...toRow(), 'organization_id': organizationId, 'created_at': createdAt?.toUtc().toIso8601String()};

  Task clone() => Task.fromJson(_deepCopy(toJson()));
}

// ----------------------------------------------------------------------------- interactions

class Interaction {
  Interaction({
    required this.id,
    required this.leadId,
    required this.userId,
    required this.organizationId,
    required this.kind,
    required this.summary,
    this.outcome,
    Map<String, dynamic>? data,
    this.nextActionDate,
    this.nextActionTime,
    required this.interactionDate,
    this.createdAt,
  }) : data = data ?? {};

  String id, leadId, userId, organizationId;
  String kind; // cold_call | booked_call | follow_up_call | message | text_sent | form_submission | whatsapp_reply | whatsapp_opt_out
  String summary;
  String? outcome;
  Map<String, dynamic> data;
  String? nextActionDate, nextActionTime;
  String interactionDate;
  DateTime? createdAt;

  bool get isCall => const {'cold_call', 'booked_call', 'follow_up_call', 'call'}.contains(kind);

  /// Messages the team sent. A WhatsApp reply is inbound, so it isn't one.
  bool get isMessage => const {'message', 'text_sent', 'dm', 'whatsapp_auto'}.contains(kind);

  /// Whether the team actually talked with the lead (D11). A form submission,
  /// a WhatsApp reply or a STOP doesn't make the next call a follow-up.
  bool get isConversation => !const {'form_submission', 'whatsapp_reply', 'whatsapp_opt_out'}.contains(kind);

  String get label => switch (kind) {
    'cold_call' => 'Cold Call',
    'booked_call' => 'Booked Call',
    'follow_up_call' => 'Follow-up Call',
    'text_sent' => 'Text sent',
    'message' => '${data['channel'] ?? 'Message'} conversation',
    'form_submission' => 'Website form',
    'whatsapp_reply' => 'WhatsApp reply',
    'whatsapp_opt_out' => 'Opted out (STOP)',
    _ => kind.replaceAll('_', ' '),
  };

  factory Interaction.fromJson(Map<String, dynamic> j) => Interaction(
    id: j['id'],
    leadId: j['lead_id'],
    userId: j['user_id'],
    organizationId: j['organization_id'],
    kind: (j['kind'] ?? '').toString(),
    summary: (j['summary'] ?? '').toString(),
    outcome: _str(j['outcome']),
    data: _map(j['data']),
    nextActionDate: _date(j['next_action_date']),
    nextActionTime: hhmm(j['next_action_time']),
    interactionDate: _date(j['interaction_date'])!,
    createdAt: _ts(j['created_at']),
  );

  Map<String, dynamic> toRow() => {
    'id': id,
    'lead_id': leadId,
    'kind': kind,
    'summary': summary,
    'outcome': outcome,
    'data': data,
    'next_action_date': nextActionDate,
    'next_action_time': nextActionTime,
    'interaction_date': interactionDate,
  };

  Map<String, dynamic> toJson() => {...toRow(), 'user_id': userId, 'organization_id': organizationId, 'created_at': createdAt?.toUtc().toIso8601String()};

  Interaction clone() => Interaction.fromJson(_deepCopy(toJson()));
}

// ----------------------------------------------------------------------------- people & org

class Member {
  Member({
    required this.id,
    required this.organizationId,
    required this.email,
    required this.fullName,
    this.avatarUrl,
    this.role = 'member',
    this.isActive = true,
    this.isSystem = false,
    this.lastSeenAt,
  });

  final String id, organizationId, email, fullName;
  final String? avatarUrl;
  final String role;
  final bool isActive, isSystem;
  final DateTime? lastSeenAt;

  bool get isAdmin => role == 'admin' && isActive;

  factory Member.fromJson(Map<String, dynamic> j) => Member(
    id: j['id'],
    organizationId: j['organization_id'],
    email: (j['email'] ?? '').toString(),
    fullName: (j['full_name'] ?? '').toString(),
    avatarUrl: _str(j['avatar_url']),
    role: (j['role'] ?? 'member').toString(),
    isActive: j['is_active'] != false,
    isSystem: j['is_system'] == true,
    lastSeenAt: _ts(j['last_seen_at']),
  );
}

class Org {
  Org({
    required this.id,
    required this.name,
    this.businessContext = '',
    Map<String, dynamic>? scripts,
    Map<String, dynamic>? templates,
    Map<String, dynamic>? settings,
  }) : scripts = scripts ?? {},
       templates = templates ?? {},
       settings = settings ?? {};

  final String id, name;
  String businessContext;
  Map<String, dynamic> scripts, templates, settings;

  String get countryCode => (settings['countryCode'] ?? '91').toString();
  int get reengageDays => _int(settings['reengageDays']) ?? 90;

  factory Org.fromJson(Map<String, dynamic> j) => Org(
    id: j['id'],
    name: (j['name'] ?? '').toString(),
    businessContext: (j['business_context'] ?? '').toString(),
    scripts: _map(j['scripts']),
    templates: _map(j['templates']),
    settings: _map(j['settings']),
  );
}

class Invitation {
  Invitation({required this.id, required this.email, required this.role, required this.expiresAt, this.isAccepted = false});
  final String id, email, role;
  final DateTime expiresAt;
  final bool isAccepted;
  factory Invitation.fromJson(Map<String, dynamic> j) => Invitation(
    id: j['id'],
    email: j['email'],
    role: (j['role'] ?? 'member').toString(),
    expiresAt: _ts(j['expires_at']) ?? DateTime.now(),
    isAccepted: j['is_accepted'] == true,
  );
}

class ActivityEntry {
  ActivityEntry({required this.id, required this.userId, required this.action, required this.description, required this.createdAt, this.entityType});
  final String id, userId, action, description;
  final String? entityType;
  final DateTime createdAt;
  factory ActivityEntry.fromJson(Map<String, dynamic> j) => ActivityEntry(
    id: j['id'],
    userId: j['user_id'],
    action: (j['action'] ?? '').toString(),
    description: (j['description'] ?? '').toString(),
    entityType: _str(j['entity_type']),
    createdAt: _ts(j['created_at']) ?? DateTime.now(),
  );
}

// ----------------------------------------------------------------------------- WhatsApp

class WaMessage {
  WaMessage({
    required this.id,
    required this.leadId,
    required this.status,
    this.templateName,
    this.purpose,
    this.scheduledAt,
    this.sentAt,
    this.deliveredAt,
    this.readAt,
    this.failedAt,
    this.errorMessage,
    this.createdAt,
    this.templateId,
    this.campaignId,
    this.automationId,
    this.variableValues,
    this.rendered,
    this.repliedAt,
  });
  final String id, leadId, status;
  final String? templateName, purpose, errorMessage;
  final DateTime? scheduledAt, sentAt, deliveredAt, readAt, failedAt, createdAt;
  final String? templateId, campaignId, automationId;
  final Map<String, dynamic>? variableValues;

  /// What was actually sent: {template, values, rendered_at}. Null until sent.
  final Map<String, dynamic>? rendered;
  final DateTime? repliedAt;

  /// The values that went out (once sent), else the ones it will be sent with.
  Map<String, String> get valuesShown {
    final v = rendered?['values'] ?? variableValues;
    return v is Map ? {for (final e in v.entries) e.key.toString(): '${e.value ?? ''}'} : const {};
  }

  static const columns =
      'id,lead_id,status,template_name,purpose,scheduled_at,sent_at,delivered_at,read_at,failed_at,error_message,created_at,'
      'template_id,campaign_id,automation_id,variable_values,rendered,replied_at';

  WaMessage copyWith({String? status}) => WaMessage(
    id: id,
    leadId: leadId,
    status: status ?? this.status,
    templateName: templateName,
    purpose: purpose,
    scheduledAt: scheduledAt,
    sentAt: sentAt,
    deliveredAt: deliveredAt,
    readAt: readAt,
    failedAt: failedAt,
    errorMessage: errorMessage,
    createdAt: createdAt,
    templateId: templateId,
    campaignId: campaignId,
    automationId: automationId,
    variableValues: variableValues,
    rendered: rendered,
    repliedAt: repliedAt,
  );

  factory WaMessage.fromJson(Map<String, dynamic> j) => WaMessage(
    id: j['id'],
    leadId: j['lead_id'],
    status: (j['status'] ?? '').toString(),
    templateName: _str(j['template_name']),
    purpose: _str(j['purpose']),
    scheduledAt: _ts(j['scheduled_at']),
    sentAt: _ts(j['sent_at']),
    deliveredAt: _ts(j['delivered_at']),
    readAt: _ts(j['read_at']),
    failedAt: _ts(j['failed_at']),
    errorMessage: _str(j['error_message']),
    createdAt: _ts(j['created_at']),
    templateId: _str(j['template_id']),
    campaignId: _str(j['campaign_id']),
    automationId: _str(j['automation_id']),
    variableValues: j['variable_values'] is Map ? _map(j['variable_values']) : null,
    rendered: j['rendered'] is Map ? _map(j['rendered']) : null,
    repliedAt: _ts(j['replied_at']),
  );
}

/// A value LeadMate fills by itself (whatsapp_auto_fields), e.g. teammate_name_auto.
class AutoField {
  AutoField({required this.key, required this.label, required this.description, this.sort = 0});
  final String key, label, description;
  final int sort;
  factory AutoField.fromJson(Map<String, dynamic> j) =>
      AutoField(key: j['key'], label: (j['label'] ?? j['key']).toString(), description: (j['description'] ?? '').toString(), sort: _int(j['sort']) ?? 0);
}

/// One variable of an approved template (derived by sync_whatsapp_templates).
class WaSlot {
  WaSlot({required this.key, required this.component, required this.kind, required this.fill, this.autoField, this.param, this.index, this.example});
  final String key; // price | 1 | header.name | header.media | button.0
  final String component; // header | body | button
  final String kind; // text | image | video | document | url_suffix | coupon_code
  final String fill; // auto | manual
  final String? autoField, param, example;
  final int? index;

  bool get isAuto => fill == 'auto';
  bool get isMedia => const {'image', 'video', 'document'}.contains(kind);

  /// Same wording as the database's whatsapp_slot_label().
  String get label => switch (kind) {
    'url_suffix' => 'Button ${(index ?? 0) + 1} link ending',
    'coupon_code' => 'Button ${(index ?? 0) + 1} coupon code',
    'image' || 'video' || 'document' => 'Header $kind',
    _ => component == 'header' ? 'Header {{$param}}' : '{{$param}}',
  };

  factory WaSlot.fromJson(Map<String, dynamic> j) => WaSlot(
    key: j['key'].toString(),
    component: (j['component'] ?? 'body').toString(),
    kind: (j['kind'] ?? 'text').toString(),
    fill: (j['fill'] ?? 'manual').toString(),
    autoField: _str(j['auto_field']),
    param: _str(j['param']),
    index: _int(j['index']),
    example: _str(j['example']),
  );

  Map<String, dynamic> toJson() => {
    'key': key,
    'component': component,
    'kind': kind,
    'fill': fill,
    'auto_field': ?autoField,
    'param': ?param,
    'index': ?index,
    'example': ?example,
  };
}

/// An approved (or not) WhatsApp template, as synced from Spring Edge.
class WaTemplate {
  WaTemplate({
    required this.id,
    required this.name,
    required this.language,
    this.category,
    required this.status,
    this.statusReason,
    this.flaggedDisableDate,
    this.parameterFormat = 'named',
    List<Map<String, dynamic>>? components,
    List<WaSlot>? slots,
    this.supported = true,
    this.unsupportedReason,
    this.removedAt,
    this.syncedAt,
    Map<String, String?>? defaults,
    this.hidden = false,
  }) : components = components ?? [],
       slots = slots ?? [],
       defaults = defaults ?? {};

  final String id, name, language, status;
  final String? category, statusReason, flaggedDisableDate, unsupportedReason;
  final String parameterFormat; // named | positional | none
  final List<Map<String, dynamic>> components;
  final List<WaSlot> slots;
  final bool supported;
  final DateTime? removedAt, syncedAt;

  /// Manual slot key → admin default (null = none). From variable_settings.
  final Map<String, String?> defaults;
  final bool hidden;

  /// Same rule as whatsapp_template_sendable() in the database.
  bool get isSendable => status == 'APPROVED' && supported && removedAt == null && !hidden;
  List<WaSlot> get manualSlots => slots.where((s) => !s.isAuto).toList();
  List<WaSlot> get autoSlots => slots.where((s) => s.isAuto).toList();
  String get title => '$name · $language';

  /// The approved text of one component (BODY, HEADER, FOOTER), or ''.
  String text(String type) {
    for (final c in components) {
      if ((c['type'] ?? '').toString().toUpperCase() == type && c['text'] != null) return c['text'].toString();
    }
    return '';
  }

  /// Header + body + footer, as WhatsApp shows them.
  String get fullText => [text('HEADER'), text('BODY'), text('FOOTER')].where((t) => t.trim().isNotEmpty).join('\n\n');

  factory WaTemplate.fromJson(Map<String, dynamic> j) {
    final settings = _map(j['variable_settings']);
    return WaTemplate(
      id: j['id'],
      name: (j['name'] ?? '').toString(),
      language: (j['language'] ?? '').toString(),
      category: _str(j['category']),
      status: (j['status'] ?? '').toString(),
      statusReason: _str(j['status_reason']),
      flaggedDisableDate: _str(j['flagged_disable_date']),
      parameterFormat: (j['parameter_format'] ?? 'named').toString(),
      components: [for (final c in (j['components'] as List? ?? const [])) _map(c)],
      slots: [for (final s in (j['slots'] as List? ?? const [])) WaSlot.fromJson(_map(s))],
      supported: j['supported'] != false,
      unsupportedReason: _str(j['unsupported_reason']),
      removedAt: _ts(j['removed_at']),
      syncedAt: _ts(j['synced_at']),
      defaults: {for (final e in settings.entries) e.key: _str(_map(e.value)['default'])},
      hidden: j['hidden'] == true,
    );
  }

  /// variable_settings for saving: every manual slot, {"default": text|null}.
  static Map<String, dynamic> settingsJson(Map<String, String?> defaults) => {
    for (final e in defaults.entries) e.key: {'default': (e.value ?? '').trim().isEmpty ? null : e.value!.trim()},
  };

  WaTemplate copyWith({Map<String, String?>? defaults, bool? hidden, String? status}) => WaTemplate(
    id: id,
    name: name,
    language: language,
    category: category,
    status: status ?? this.status,
    statusReason: statusReason,
    flaggedDisableDate: flaggedDisableDate,
    parameterFormat: parameterFormat,
    components: components,
    slots: slots,
    supported: supported,
    unsupportedReason: unsupportedReason,
    removedAt: removedAt,
    syncedAt: syncedAt,
    defaults: defaults ?? this.defaults,
    hidden: hidden ?? this.hidden,
  );
}

/// An automatic message (today only: the first message to new website leads).
class WaAutomation {
  WaAutomation({this.id, this.trigger = 'form_lead_created', this.templateId, Map<String, String>? variableValues, this.enabled = true})
    : variableValues = variableValues ?? {};
  String? id;
  String trigger;
  String? templateId;
  Map<String, String> variableValues;
  bool enabled;

  factory WaAutomation.fromJson(Map<String, dynamic> j) => WaAutomation(
    id: _str(j['id']),
    trigger: (j['trigger'] ?? 'form_lead_created').toString(),
    templateId: _str(j['template_id']),
    variableValues: {for (final e in _map(j['variable_values']).entries) e.key: '${e.value ?? ''}'},
    enabled: j['enabled'] != false,
  );
}

class WaCampaign {
  WaCampaign({
    required this.id,
    required this.name,
    required this.templateId,
    Map<String, String>? variableValues,
    Map<String, dynamic>? audience,
    this.sendMode = 'next_window',
    required this.sendAt,
    Map<String, int>? skipped,
    required this.createdBy,
    this.createdAt,
    this.cancelledAt,
  }) : variableValues = variableValues ?? {},
       audience = audience ?? {},
       skipped = skipped ?? {};
  final String id, name, templateId, sendMode, createdBy;
  final Map<String, String> variableValues;
  final Map<String, dynamic> audience;
  final DateTime sendAt;
  final Map<String, int> skipped;
  final DateTime? createdAt;
  DateTime? cancelledAt;

  factory WaCampaign.fromJson(Map<String, dynamic> j) => WaCampaign(
    id: j['id'],
    name: (j['name'] ?? '').toString(),
    templateId: j['template_id'].toString(),
    variableValues: {for (final e in _map(j['variable_values']).entries) e.key: '${e.value ?? ''}'},
    audience: _map(j['audience']),
    sendMode: (j['send_mode'] ?? 'next_window').toString(),
    sendAt: _ts(j['send_at']) ?? DateTime.now(),
    skipped: {for (final e in _map(j['skipped']).entries) e.key: _int(e.value) ?? 0},
    createdBy: (j['created_by'] ?? '').toString(),
    createdAt: _ts(j['created_at']),
    cancelledAt: _ts(j['cancelled_at']),
  );
}

/// One row of the whatsapp_campaign_stats view.
class WaCampaignStats {
  WaCampaignStats({
    required this.campaignId,
    this.total = 0,
    this.scheduled = 0,
    this.sent = 0,
    this.delivered = 0,
    this.read = 0,
    this.replied = 0,
    this.failed = 0,
    this.cancelled = 0,
    this.status = 'scheduled',
  });
  final String campaignId;
  final int total, scheduled, sent, delivered, read, replied, failed, cancelled;
  final String status; // scheduled | sending | completed | cancelled

  factory WaCampaignStats.fromJson(Map<String, dynamic> j) => WaCampaignStats(
    campaignId: j['campaign_id'].toString(),
    total: _int(j['total']) ?? 0,
    scheduled: _int(j['scheduled']) ?? 0,
    sent: _int(j['sent']) ?? 0,
    delivered: _int(j['delivered']) ?? 0,
    read: _int(j['read']) ?? 0,
    replied: _int(j['replied']) ?? 0,
    failed: _int(j['failed']) ?? 0,
    cancelled: _int(j['cancelled']) ?? 0,
    status: (j['status'] ?? 'scheduled').toString(),
  );
}

/// preview_whatsapp_message(): the text for one lead, or why it can't be sent.
class WaPreview {
  WaPreview({required this.ok, this.previewText, Map<String, String>? values, List<String>? errors}) : values = values ?? {}, errors = errors ?? [];
  final bool ok;
  final String? previewText;
  final Map<String, String> values;
  final List<String> errors;

  factory WaPreview.fromJson(Map<String, dynamic> j) => WaPreview(
    ok: j['ok'] == true,
    previewText: _str(j['preview_text']),
    values: {for (final e in _map(j['values']).entries) e.key: '${e.value ?? ''}'},
    errors: [for (final e in (j['errors'] as List? ?? const [])) e.toString()],
  );
}

/// What the campaign wizard sends to queue_whatsapp_campaign().
class CampaignDraft {
  CampaignDraft({
    required this.templateId,
    required this.values,
    required this.leadIds,
    this.name = '',
    this.sendMode = 'next_window',
    this.sendAtLocal,
    this.timezone = 'Asia/Kolkata',
    Map<String, dynamic>? filters,
  }) : filters = filters ?? {};
  String templateId;
  Map<String, String> values;
  List<String> leadIds;
  String name;
  String sendMode; // next_window | at_time

  /// Wall-clock 'yyyy-MM-dd HH:mm' in [timezone] (for at_time).
  String? sendAtLocal;
  String timezone;
  Map<String, dynamic> filters;

  Map<String, dynamic> toJson({required bool dryRun}) => {
    'template_id': templateId,
    'variable_values': values,
    'lead_ids': leadIds,
    'name': name.trim(),
    'send_mode': sendMode,
    // Postgres reads a zone name in timestamptz input, so the org's local time is sent as typed.
    if (sendMode == 'at_time' && sendAtLocal != null) 'send_at': '$sendAtLocal:00 $timezone',
    'filters': filters,
    'dry_run': dryRun,
  };
}

class CampaignPreviewLine {
  CampaignPreviewLine({required this.leadId, required this.leadName, required this.text});
  final String leadId, leadName, text;
}

/// queue_whatsapp_campaign()'s answer (dry run or real).
class CampaignQueueResult {
  CampaignQueueResult({this.campaignId, required this.willSend, required this.skipped, required this.sendAt, required this.previews});
  final String? campaignId;
  final int willSend;
  final Map<String, int> skipped; // no_phone | do_not_call | missing_value
  final DateTime sendAt;
  final List<CampaignPreviewLine> previews;

  factory CampaignQueueResult.fromJson(Map<String, dynamic> j) => CampaignQueueResult(
    campaignId: _str(j['campaign_id']),
    willSend: _int(j['will_send']) ?? 0,
    skipped: {for (final e in _map(j['skipped']).entries) e.key: _int(e.value) ?? 0},
    sendAt: _ts(j['send_at']) ?? DateTime.now(),
    previews: [
      for (final p in (j['previews'] as List? ?? const []))
        CampaignPreviewLine(leadId: _map(p)['lead_id'].toString(), leadName: (_map(p)['lead_name'] ?? '').toString(), text: (_map(p)['text'] ?? '').toString()),
    ],
  );
}

/// One "Sync now" / scheduled template sync (whatsapp_sync_requests).
class SyncRequest {
  SyncRequest({required this.id, required this.reason, required this.requestedAt, this.startedAt, this.completedAt, this.result, this.error});
  final String id, reason;
  final DateTime requestedAt;
  final DateTime? startedAt, completedAt;
  final Map<String, dynamic>? result;
  final String? error;

  bool get running => completedAt == null;

  /// "2 added, 5 updated" (only the non-zero counts), or "No changes".
  String get summary {
    final r = result ?? const {};
    final parts = [
      for (final k in const ['added', 'updated', 'removed', 'unsupported'])
        if ((_int(r[k]) ?? 0) > 0) '${_int(r[k])} $k',
    ];
    return parts.isEmpty ? 'No changes' : parts.join(', ');
  }

  factory SyncRequest.fromJson(Map<String, dynamic> j) => SyncRequest(
    id: j['id'],
    reason: (j['reason'] ?? '').toString(),
    requestedAt: _ts(j['requested_at']) ?? DateTime.now(),
    startedAt: _ts(j['started_at']),
    completedAt: _ts(j['completed_at']),
    result: j['result'] is Map ? _map(j['result']) : null,
    error: _str(j['error']),
  );
}

class IntakeSettings {
  IntakeSettings({
    required this.defaultAssigneeId,
    required this.systemUserId,
    this.followUpDays = 0,
    this.defaultCountryCode = '91',
    this.initialMessageEnabled = true,
    this.initialTemplateName,
    this.initialTemplateLanguage = 'en',
    List<String>? initialTemplateParams,
  }) : initialTemplateParams = initialTemplateParams ?? ['first_name'];

  String defaultAssigneeId, systemUserId;
  int followUpDays;
  String defaultCountryCode;
  bool initialMessageEnabled;
  String? initialTemplateName;
  String initialTemplateLanguage;
  List<String> initialTemplateParams;

  factory IntakeSettings.fromJson(Map<String, dynamic> j) => IntakeSettings(
    defaultAssigneeId: j['default_assignee_id'],
    systemUserId: j['system_user_id'],
    followUpDays: _int(j['follow_up_days']) ?? 0,
    defaultCountryCode: (j['default_country_code'] ?? '91').toString(),
    initialMessageEnabled: j['initial_message_enabled'] != false,
    initialTemplateName: _str(j['initial_template_name']),
    initialTemplateLanguage: (j['initial_template_language'] ?? 'en').toString(),
    initialTemplateParams: (j['initial_template_params'] as List?)?.map((e) => e.toString()).toList(),
  );

  Map<String, dynamic> toRow() => {
    'default_assignee_id': defaultAssigneeId,
    'system_user_id': systemUserId,
    'follow_up_days': followUpDays,
    'default_country_code': defaultCountryCode,
    'initial_message_enabled': initialMessageEnabled,
    'initial_template_name': initialTemplateName,
    'initial_template_language': initialTemplateLanguage,
    'initial_template_params': initialTemplateParams,
  };
}

class SendPrefs {
  SendPrefs({this.startHour = 18, this.endHour = 20, this.timezone = 'Asia/Kolkata', this.allowedDays});
  int startHour, endHour;
  String timezone;
  List<int>? allowedDays; // 0 = Sunday; null = every day

  factory SendPrefs.fromJson(Map<String, dynamic> j) => SendPrefs(
    startHour: _int(j['preferred_start_hour']) ?? 18,
    endHour: _int(j['preferred_end_hour']) ?? 20,
    timezone: (j['timezone'] ?? 'Asia/Kolkata').toString(),
    allowedDays: (j['allowed_days'] as List?)?.map((e) => _int(e)!).toList(),
  );

  Map<String, dynamic> toRow() => {'preferred_start_hour': startHour, 'preferred_end_hour': endHour, 'timezone': timezone, 'allowed_days': allowedDays};
}

// ----------------------------------------------------------------------------- helpers

dynamic _deepCopy(dynamic v) {
  if (v is Map) return v.map((k, x) => MapEntry(k.toString(), _deepCopy(x)));
  if (v is List) return v.map(_deepCopy).toList();
  return v;
}

bool jsonEquals(dynamic a, dynamic b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !jsonEquals(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is num && b is num) return a == b;
  return a == b;
}
