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
  String type; // call | text | reply_check | general | deliver_demo | ai_review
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
  String kind; // cold_call | booked_call | follow_up_call | message | text_sent | form_submission
  String summary;
  String? outcome;
  Map<String, dynamic> data;
  String? nextActionDate, nextActionTime;
  String interactionDate;
  DateTime? createdAt;

  bool get isCall => const {'cold_call', 'booked_call', 'follow_up_call', 'call'}.contains(kind);
  bool get isMessage => const {'message', 'text_sent', 'dm', 'whatsapp_auto'}.contains(kind);

  String get label => switch (kind) {
    'cold_call' => 'Cold Call',
    'booked_call' => 'Booked Call',
    'follow_up_call' => 'Follow-up Call',
    'text_sent' => 'Text sent',
    'message' => '${data['channel'] ?? 'Message'} conversation',
    'form_submission' => 'Website form',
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
  });
  final String id, leadId, status;
  final String? templateName, purpose, errorMessage;
  final DateTime? scheduledAt, sentAt, deliveredAt, readAt, failedAt, createdAt;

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
