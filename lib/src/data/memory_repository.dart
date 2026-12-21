import 'dart:async';

import '../domain/db.dart';
import '../domain/engine.dart';
import '../domain/wa_values.dart';
import '../models.dart';
import '../util/dates.dart';
import 'repository.dart';

/// Keeps everything in memory. Used for demo mode (`--dart-define=DEMO=true`)
/// and tests; mirrors what apply_changeset does on the server.
class MemoryRepository implements Repository {
  MemoryRepository({required this.me, required this.org, List<Member>? members, Db? db}) : members = members ?? [me], db = db ?? Db();

  final Member me;
  final Org org;
  final List<Member> members;
  final Db db;
  final List<List<Op>> applied = [];
  final _changes = StreamController<RowChange>.broadcast();
  final List<Invitation> _invites = [];
  final List<WaMessage> waMessages = [];
  final List<WaTemplate> waTemplates = [];
  final List<WaCampaign> waCampaigns = [];
  final Map<String, WaAutomation> automations = {};
  SyncRequest? sync;
  IntakeSettings? intake;
  SendPrefs? prefs = SendPrefs();
  int _seq = 0;

  /// Sample team and leads, like the prototype's "Load demo data".
  factory MemoryRepository.demo({required String today}) {
    final me = Member(id: 'u-me', organizationId: 'org', email: 'you@example.com', fullName: 'Asha Verma', role: 'admin');
    final mate = Member(id: 'u-mate', organizationId: 'org', email: 'priya@example.com', fullName: 'Priya Sharma');
    final forms = Member(id: 'u-forms', organizationId: 'org', email: 'forms@example.com', fullName: 'MedCortico Bot', isSystem: true);
    final org = Org(id: 'org', name: 'MedCortico', businessContext: 'We help clinics save time and grow. Be warm, concise, and helpful.');
    final repo = MemoryRepository(me: me, org: org, members: [me, mate, forms]);
    final d = repo.db;
    var n = 0;
    Lead lead(String name, String phone, String status, {String? assigned, String interest = 'Online OPD', String source = 'manual'}) {
      final l = Lead(
        id: 'lead-${++n}',
        organizationId: 'org',
        assignedTo: assigned ?? me.id,
        createdBy: me.id,
        name: name,
        phone: phone.startsWith('@') ? null : '+91$phone',
        instagram: phone.startsWith('@') ? phone : null,
        interest: interest,
        status: status,
        source: source,
        createdAt: DateTime.now().subtract(Duration(days: 20 - n)),
      )..contact = phone.startsWith('@') ? phone : '+91$phone';
      d.putLead(l);
      return l;
    }

    void talk(Lead l, int days, String kind, String summary, {String? outcome}) => d.putInteraction(
      Interaction(
        id: 'i-${l.id}-$days-$kind',
        leadId: l.id,
        userId: l.assignedTo,
        organizationId: 'org',
        kind: kind,
        summary: summary,
        outcome: outcome,
        interactionDate: addDays(today, days),
        createdAt: DateTime.now().add(Duration(days: days)),
      ),
    );

    var t = 0;
    void task(Lead? l, String type, String title, int days, {String? template, bool renewal = false, String? note, String? time}) => d.putTask(
      Task(
        id: 'task-${++t}',
        organizationId: 'org',
        userId: l?.assignedTo ?? me.id,
        leadId: l?.id,
        type: type,
        title: title,
        dueDate: addDays(today, days),
        dueTime: time,
        template: template,
        isRenewal: renewal,
        note: note,
      ),
    );

    final aisha = lead('Dr. Aisha Mehta', '9876500001', 'new', interest: 'ClinicMate');
    talk(aisha, -2, 'cold_call', 'Interested in reducing front-desk workload.', outcome: 'Will let me know.');
    talk(aisha, -1, 'text_sent', 'Shared a ClinicMate overview.');
    final rohan = lead('Dr. Rohan Kapoor', '9876500002', 'demo')
      ..demoStatus = 'active'
      ..demoStage = 'delivered'
      ..demoDate = addDays(today, 5);
    talk(rohan, -1, 'booked_call', 'Agreed to see an Online OPD demo.', outcome: 'Wants a demo');
    final neel = lead('Dr. Neel Shah', '9876500003', 'paid')
      ..isClient = true
      ..services = 'Online OPD'
      ..oneTimeAmount = 15000
      ..monthlyAmount = 2500
      ..monthsPaid = 1
      ..planMonths = 12;
    talk(neel, -7, 'follow_up_call', 'Confirmed annual plan.', outcome: 'Wants to pay');
    final kavya = lead('Dr. Kavya Rao', '9876500004', 'follow-up', assigned: mate.id);
    talk(kavya, -4, 'cold_call', 'Asked for a call next week.', outcome: 'Asked to call later');
    final maya = lead('Maya Wellness', '@mayawellness', 'not-interested');
    talk(maya, -8, 'cold_call', 'Not a priority now.', outcome: 'Not interested');
    final sameer = lead('Dr. Sameer Jain', '9876500005', 'no-response');
    talk(sameer, -6, 'cold_call', 'Interested; no reply after message.', outcome: 'Will let me know.');
    talk(sameer, -5, 'text_sent', 'Sent product summary.');
    final isha = lead('Dr. Isha Gupta', '9876500006', 'do-not-call');
    talk(isha, -11, 'cold_call', 'Asked not to be contacted.', outcome: 'Do not contact');
    final aditi = lead('Dr. Aditi Bose', '9876500007', 'cant-afford');
    talk(aditi, -3, 'booked_call', 'Interested but budget is unavailable.', outcome: 'Not interested');
    final form = lead('Rao Skin Clinic', '9876500008', 'new', assigned: me.id, source: 'opnforms')
      ..formData = {
        'contact_name': 'Dr. Priya Rao',
        'appointment_type': 'Online consultation',
        'doctor_count': 2,
        'doctors': [
          {'name': 'Dr. Priya Rao', 'specialization': 'Dermatology', 'online_rate': '₹800'},
          {'name': 'Dr. Arjun Rao', 'specialization': 'Cosmetology'},
        ],
      }
      ..memory = 'Contact: Dr. Priya Rao\n2 doctors: Dr. Priya Rao (Dermatology), Dr. Arjun Rao (Cosmetology)';
    talk(form, 0, 'form_submission', 'Website form submission · Rao Skin Clinic · interested in Online OPD.');

    // WhatsApp: templates in every state, the first message, a campaign and a reply.
    repo._demoWhatsApp(form: form, others: [aisha, sameer, kavya]);
    d.putInteraction(
      Interaction(
        id: 'i-${form.id}-reply',
        leadId: form.id,
        userId: forms.id,
        organizationId: 'org',
        kind: 'whatsapp_reply',
        summary: 'Yes please. What are the charges for 2 doctors?',
        data: {'type': 'text', 'message_id': 'wa-1'},
        interactionDate: today,
        createdAt: DateTime.now().subtract(const Duration(hours: 1)),
      ),
    );

    task(aisha, 'call', 'Call Dr. Aisha Mehta', 0, time: '11:30');
    task(kavya, 'call', 'Follow up with Dr. Kavya Rao', -1);
    task(sameer, 'text', 'Text Dr. Sameer Jain', 0, template: 'checkin');
    task(null, 'general', 'Review demo bookings', 0, note: 'Confirm demo availability for this week.');
    task(rohan, 'deliver_demo', 'Deliver demo to Dr. Rohan Kapoor', 0);
    task(neel, 'general', 'Renew Dr. Neel Shah', 330, renewal: true, note: 'Client plan is due for renewal.');
    task(form, 'call', 'Call Rao Skin Clinic', 0, note: 'New website enquiry · Online OPD.');
    task(maya, 'text', 'Text Maya Wellness', 82, template: 'reengage');
    task(form, 'whatsapp_reply', 'WhatsApp reply from Rao Skin Clinic', 0, note: 'Yes please. What are the charges for 2 doctors?');
    repo.intake = IntakeSettings(defaultAssigneeId: me.id, systemUserId: forms.id, initialTemplateName: 'leadmate_welcome');
    return repo;
  }

  @override
  Future<Member?> claimMembership() async => me;

  @override
  Future<WorkspaceSnapshot> load(Member me) async => WorkspaceSnapshot(
    org: org,
    members: List.of(members),
    leads: db.leads.values.map((l) => l.clone()).toList(),
    openTasks: db.tasks.values.map((t) => t.clone()).toList(),
    interactions: [for (final list in db.interactions.values) ...list.map((i) => i.clone())],
  );

  @override
  Future<void> applyChangeset(List<Op> ops) async {
    applied.add(ops);
    for (final op in ops) {
      final row = op.row ?? const {};
      switch ((op.table, op.op)) {
        case ('leads', 'insert'):
          db.putLead(Lead.fromJson({...row, 'organization_id': org.id, 'created_by': me.id, 'assigned_to': row['assigned_to'] ?? me.id}));
        case ('leads', 'update'):
          db.putLead(Lead.fromJson({...db.leads[op.id]!.toJson(), ...row}));
        case ('leads', 'delete'):
          db.removeLead(op.id!);
        case ('tasks', 'insert'):
          if (op.ignoreConflict && db.tasks.containsKey(row['id'])) continue;
          db.putTask(Task.fromJson({...row, 'organization_id': org.id, 'user_id': row['user_id'] ?? me.id}));
        case ('tasks', 'update'):
          final cur = db.tasks[op.id];
          if (cur != null) db.putTask(Task.fromJson({...cur.toJson(), ...row}));
        case ('tasks', 'delete'):
          db.tasks.remove(op.id);
        case ('interactions', 'insert'):
          db.putInteraction(Interaction.fromJson({...row, 'organization_id': org.id, 'user_id': me.id, 'created_at': DateTime.now().toIso8601String()}));
        case ('interactions', 'update'):
          final leadId = db.interactions.entries.firstWhere((e) => e.value.any((i) => i.id == op.id)).key;
          final cur = db.interactions[leadId]!.firstWhere((i) => i.id == op.id);
          db.putInteraction(Interaction.fromJson({...cur.toJson(), ...row}));
        default:
          throw UserError('Unsupported operation ${op.op} on ${op.table}');
      }
    }
  }

  @override
  Stream<RowChange> changes(String organizationId) => _changes.stream;

  /// Tests: simulate a teammate's change arriving through Realtime.
  void push(RowChange c) => _changes.add(c);

  @override
  Future<void> updateOrg(String organizationId, Map<String, dynamic> patch) async {
    if (patch.containsKey('business_context')) org.businessContext = patch['business_context'] ?? '';
    if (patch.containsKey('scripts')) org.scripts = Map<String, dynamic>.from(patch['scripts']);
    if (patch.containsKey('templates')) org.templates = Map<String, dynamic>.from(patch['templates']);
    if (patch.containsKey('settings')) org.settings = Map<String, dynamic>.from(patch['settings']);
  }

  @override
  Future<void> updateMyName(String fullName) async {}

  @override
  Future<List<WaMessage>> messagesForLead(String leadId) async =>
      waMessages.where((m) => m.leadId == leadId).toList()..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));

  @override
  Future<void> cancelMessage(String id) async {
    final i = waMessages.indexWhere((m) => m.id == id && m.status == 'scheduled');
    if (i < 0) throw UserError('That message is no longer scheduled (it may have been sent already).');
    waMessages[i] = waMessages[i].copyWith(status: 'cancelled');
  }

  @override
  Future<List<Invitation>> invitations() async => List.of(_invites);

  @override
  Future<void> invite(String email, String role) async =>
      _invites.add(Invitation(id: 'inv-${++_seq}', email: email.trim().toLowerCase(), role: role, expiresAt: DateTime.now().add(const Duration(days: 14))));

  @override
  Future<void> revokeInvitation(String id) async => _invites.removeWhere((i) => i.id == id);

  @override
  Future<void> updateMember(String userId, {required String role, required bool isActive}) async {
    final i = members.indexWhere((m) => m.id == userId);
    final m = members[i];
    members[i] = Member(id: m.id, organizationId: m.organizationId, email: m.email, fullName: m.fullName, role: role, isActive: isActive, isSystem: m.isSystem);
  }

  @override
  Future<IntakeSettings?> intakeSettings(String organizationId) async => intake;

  @override
  Future<void> saveIntakeSettings(String organizationId, IntakeSettings s) async => intake = s;

  @override
  Future<SendPrefs?> sendPrefs(String organizationId) async => prefs;

  @override
  Future<void> saveSendPrefs(String organizationId, SendPrefs p) async => prefs = p;

  @override
  Future<List<ActivityEntry>> activity({int limit = 40}) async => [
    ActivityEntry(
      id: 'a1',
      userId: 'u-mate',
      action: 'logged',
      description: 'Logged cold call with Dr. Kavya Rao · Asked to call later',
      createdAt: DateTime.now().subtract(const Duration(minutes: 12)),
    ),
    ActivityEntry(
      id: 'a2',
      userId: 'u-forms',
      action: 'created',
      description: 'Created lead: Rao Skin Clinic (opnforms)',
      createdAt: DateTime.now().subtract(const Duration(hours: 2)),
    ),
  ];

  // ======================================================================= WhatsApp (demo)

  static final demoAutoFields = [
    AutoField(
      key: 'first_name_auto',
      label: 'Lead’s first name',
      description: 'First name of the form’s contact person, else of the lead name, without Dr/Mr/Mrs/Ms. If empty: "Doctor".',
      sort: 10,
    ),
    AutoField(key: 'lead_name_auto', label: 'Lead’s name', description: 'The lead’s name. If empty: "Doctor".', sort: 20),
    AutoField(
      key: 'contact_name_auto',
      label: 'Contact person’s name',
      description: 'The form’s contact person, else the lead name. If empty: "Doctor".',
      sort: 30,
    ),
    AutoField(
      key: 'practice_name_auto',
      label: 'Practice name',
      description: 'The form’s practice name, else the lead name. If empty: "your clinic".',
      sort: 40,
    ),
    AutoField(key: 'specialty_auto', label: 'Specialty', description: 'The lead’s specialty. If empty, the message is not sent to that lead.', sort: 50),
    AutoField(
      key: 'location_auto',
      label: 'City / location',
      description: 'The lead’s city or location. If empty, the message is not sent to that lead.',
      sort: 60,
    ),
    AutoField(key: 'interest_auto', label: 'Interested in', description: 'What the lead is interested in. If empty: "Online OPD".', sort: 70),
    AutoField(
      key: 'teammate_name_auto',
      label: 'Teammate’s name',
      description: 'Full name of the teammate the lead is assigned to. If empty: the organization name.',
      sort: 80,
    ),
    AutoField(
      key: 'teammate_first_name_auto',
      label: 'Teammate’s first name',
      description: 'First name of the teammate the lead is assigned to. If empty: the organization name.',
      sort: 90,
    ),
    AutoField(
      key: 'sender_name_auto',
      label: 'Sender’s name',
      description: 'For a campaign: whoever scheduled it. Otherwise the assigned teammate. If empty: the organization name.',
      sort: 100,
    ),
    AutoField(key: 'org_name_auto', label: 'Organization name', description: 'The organization’s name.', sort: 110),
  ];

  static WaSlot _text(String param, {String component = 'body'}) => WaSlot(
    key: component == 'header' ? 'header.$param' : param,
    component: component,
    kind: 'text',
    fill: param.endsWith('_auto') ? 'auto' : 'manual',
    autoField: param.endsWith('_auto') ? param : null,
    param: param,
  );

  static WaTemplate _tpl(
    String id,
    String name,
    String body, {
    String status = 'APPROVED',
    String category = 'MARKETING',
    String? reason,
    bool supported = true,
    String? unsupported,
    bool hidden = false,
    Map<String, String?>? defaults,
    String format = 'named',
  }) {
    final params = <String>{for (final m in RegExp(r'\{\{\s*([A-Za-z0-9_]+)\s*\}\}').allMatches(body)) m.group(1)!}.toList();
    return WaTemplate(
      id: id,
      name: name,
      language: 'en',
      category: category,
      status: status,
      statusReason: reason,
      parameterFormat: params.isEmpty ? 'none' : format,
      components: [
        {'type': 'BODY', 'text': body},
      ],
      slots: [for (final p in params) _text(p)],
      supported: supported,
      unsupportedReason: unsupported,
      syncedAt: DateTime.now().subtract(const Duration(minutes: 12)),
      defaults: {
        for (final p in params)
          if (!p.endsWith('_auto')) p: defaults?[p],
      },
      hidden: hidden,
    );
  }

  void _demoWhatsApp({required Lead form, required List<Lead> others}) {
    waTemplates.addAll([
      _tpl(
        'tpl-opd',
        'opd_offer',
        'Hi! I’m {{teammate_name_auto}} from MedCortico. Our Online OPD setup is available at ₹{{price}}/month.\nReply YES to get started or STOP to opt out.',
        defaults: {'price': '4,999'},
      ),
      _tpl('tpl-opd-v1', 'opd_offer_v1', 'Hi! I’m {{teammate_name}} from MedCortico. Our Online OPD setup is available at ₹{{price}}/month.'),
      _tpl(
        'tpl-welcome',
        'welcome_doctor',
        'Hello {{first_name_auto}}, thanks for your interest in {{interest_auto}}. {{teammate_first_name_auto}} from our team will call you shortly.',
        category: 'UTILITY',
      ),
      _tpl(
        'tpl-preview',
        'online_opd_preview_done',
        'Hello! {{1}} here. Your Online OPD preview is ready. Setup is ₹{{2}} one-time.',
        format: 'positional',
        category: 'UTILITY',
      ),
      _tpl(
        'tpl-diwali',
        'diwali_offer',
        'Happy Diwali {{first_name_auto}}! Online OPD at ₹{{price}} this week only.',
        status: 'PAUSED',
        reason: 'paused for 6 hours because of low quality ratings',
      ),
      _tpl(
        'tpl-city',
        'city_launch',
        'We just launched in {{clinic_city_auto}}!',
        supported: false,
        unsupported: '{{clinic_city_auto}} is not a value LeadMate can fill',
      ),
      _tpl('tpl-carousel', 'carousel_promo', 'See our plans', supported: false, unsupported: 'Carousel templates are not supported'),
      _tpl(
        'tpl-booking',
        'appointment_confirmation_patient',
        'Hi {{patient}}, your appointment with {{doctor}} is on {{date_time}}.',
        category: 'UTILITY',
        hidden: true,
      ),
    ]);
    automations['form_lead_created'] = WaAutomation(id: 'auto-demo', templateId: 'tpl-opd', variableValues: {'price': '4,999'});
    sync = SyncRequest(
      id: 'sync-demo',
      reason: 'scheduled',
      requestedAt: DateTime.now().subtract(const Duration(minutes: 13)),
      startedAt: DateTime.now().subtract(const Duration(minutes: 13)),
      completedAt: DateTime.now().subtract(const Duration(minutes: 12)),
      result: {'added': 0, 'updated': 8, 'removed': 0, 'unsupported': 2},
    );
    final opd = waTemplates.first;
    waMessages.add(
      WaMessage(
        id: 'wa-1',
        leadId: form.id,
        status: 'read',
        templateName: opd.name,
        templateId: opd.id,
        automationId: 'auto-demo',
        purpose: 'initial_outreach',
        variableValues: {'price': '4,999'},
        rendered: {
          'values': {'teammate_name_auto': 'Asha Verma', 'price': '4,999'},
        },
        scheduledAt: DateTime.now().subtract(const Duration(hours: 3)),
        sentAt: DateTime.now().subtract(const Duration(hours: 3)),
        deliveredAt: DateTime.now().subtract(const Duration(hours: 3)),
        readAt: DateTime.now().subtract(const Duration(hours: 2)),
        repliedAt: DateTime.now().subtract(const Duration(hours: 1)),
        createdAt: DateTime.now().subtract(const Duration(hours: 3)),
      ),
    );
    final sentAt = DateTime.now().subtract(const Duration(days: 5));
    final campaign = WaCampaign(
      id: 'camp-demo',
      name: 'opd_offer · ${_dayMonth(sentAt)}',
      templateId: opd.id,
      variableValues: {'price': '3,999'},
      audience: {'lead_ids': others.map((l) => l.id).toList()},
      sendAt: sentAt,
      skipped: {'no_phone': 1, 'do_not_call': 0, 'missing_value': 0},
      createdBy: me.id,
      createdAt: sentAt.subtract(const Duration(hours: 2)),
    );
    waCampaigns.add(campaign);
    for (final (i, l) in others.indexed) {
      final status = const ['read', 'delivered', 'failed'][i % 3];
      waMessages.add(
        WaMessage(
          id: 'wa-c$i',
          leadId: l.id,
          status: status,
          templateName: opd.name,
          templateId: opd.id,
          campaignId: campaign.id,
          purpose: 'campaign',
          variableValues: {'price': '3,999'},
          rendered: status == 'failed'
              ? null
              : {
                  'values': {'teammate_name_auto': _teammate(l) ?? org.name, 'price': '3,999'},
                },
          errorMessage: status == 'failed' ? 'Message undeliverable' : null,
          scheduledAt: sentAt,
          sentAt: status == 'failed' ? null : sentAt,
          deliveredAt: status == 'failed' ? null : sentAt,
          readAt: status == 'read' ? sentAt.add(const Duration(hours: 1)) : null,
          failedAt: status == 'failed' ? sentAt : null,
          repliedAt: i == 0 ? sentAt.add(const Duration(hours: 2)) : null,
          createdAt: campaign.createdAt,
        ),
      );
    }
  }

  static String _dayMonth(DateTime d) => '${d.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]}';

  String? _clean(Object? v) {
    final s = (v ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.isEmpty ? null : s;
  }

  String? _teammate(Lead l) => _clean(members.where((m) => m.id == l.assignedTo).firstOrNull?.fullName);

  /// Mirror of whatsapp_auto_value() in the database.
  String? _autoValue(String key, Lead l, String? campaignCreator) {
    final name = const {'', 'Unnamed lead', 'Unnamed'}.contains(l.name.trim()) ? null : _clean(l.name);
    final contact = _clean(l.formData?['contact_name']) ?? name;
    final teammate = _teammate(l);
    String first(String? v) => (v ?? '').replaceFirst(RegExp(r'^(dr|mr|mrs|ms)\.?\s+', caseSensitive: false), '').split(' ').first;
    return switch (key) {
      'first_name_auto' => first(contact).isEmpty ? 'Doctor' : first(contact),
      'lead_name_auto' => name ?? 'Doctor',
      'contact_name_auto' => contact ?? 'Doctor',
      'practice_name_auto' => _clean(l.formData?['practice_name']) ?? name ?? 'your clinic',
      'specialty_auto' => _clean(l.specialty),
      'location_auto' => _clean(l.location),
      'interest_auto' => _clean(l.interest) ?? 'Online OPD',
      'teammate_name_auto' => teammate ?? org.name,
      'teammate_first_name_auto' => teammate?.split(' ').first ?? org.name,
      'sender_name_auto' => (campaignCreator != null ? _clean(members.where((m) => m.id == campaignCreator).firstOrNull?.fullName) : teammate) ?? org.name,
      'org_name_auto' => org.name,
      _ => null,
    };
  }

  WaPreview _render(WaTemplate t, Map<String, String?> typed, Lead l, {String? campaignCreator}) {
    final values = <String, String>{};
    final errors = <String>[];
    for (final s in t.slots) {
      if (s.isAuto) {
        final v = _autoValue(s.autoField ?? s.key, l, campaignCreator);
        if (v == null) {
          errors.add('No value for {{${s.param}}} (${demoAutoFields.where((f) => f.key == s.autoField).firstOrNull?.label ?? s.key}) for this lead');
        } else {
          values[s.key] = v;
        }
      } else {
        final v = _clean(typed[s.key]) ?? _clean(t.defaults[s.key]);
        if (v == null) {
          errors.add('Enter a value for ${s.label}');
        } else {
          values[s.key] = v;
        }
      }
    }
    if (errors.isNotEmpty) return WaPreview(ok: false, errors: errors);
    final text = t.fullText.replaceAllMapped(RegExp(r'\{\{\s*([A-Za-z0-9_]+)\s*\}\}'), (m) => values[m.group(1)] ?? m.group(0)!);
    return WaPreview(ok: true, previewText: text, values: values);
  }

  WaTemplate _template(String id) => waTemplates.firstWhere((t) => t.id == id, orElse: () => throw UserError('Template not found'));

  @override
  Future<List<AutoField>> autoFields() async => demoAutoFields;

  @override
  Future<List<WaTemplate>> templates({bool includeRemoved = false}) async => waTemplates.where((t) => includeRemoved || t.removedAt == null).toList();

  @override
  Future<void> saveTemplateSettings(String templateId, Map<String, String?> defaults, {required bool hidden}) async {
    if (!me.isAdmin) throw UserError('Only admins can change template settings.');
    final t = _template(templateId);
    final out = <String, String?>{};
    for (final e in defaults.entries) {
      final slot = t.slots.where((s) => s.key == e.key).firstOrNull;
      if (slot == null) throw UserError('"${e.key}" is not a variable of ${t.name}');
      if (slot.isAuto) throw UserError('${slot.label} is filled automatically and has no default');
      final v = _clean(e.value);
      if (endsInAuto(v)) throw UserError(autoSuffixError);
      if (slot.isMedia && v != null && !v.toLowerCase().startsWith('https://')) {
        throw UserError('The default for ${slot.label} must be a link starting with https://');
      }
      out[e.key] = v;
    }
    waTemplates[waTemplates.indexOf(t)] = t.copyWith(defaults: {for (final s in t.manualSlots) s.key: out[s.key]}, hidden: hidden);
    _changes.add(RowChange('whatsapp_templates', 'update', {'id': t.id}));
  }

  @override
  Future<String> requestTemplateSync() async {
    if (!me.isAdmin) throw UserError('Only admins can sync templates.');
    if (sync?.running ?? false) return sync!.id;
    final s = sync = SyncRequest(id: 'sync-${++_seq}', reason: 'manual', requestedAt: DateTime.now());
    _changes.add(RowChange('whatsapp_sync_requests', 'update', {'id': s.id}));
    Timer(const Duration(seconds: 2), () {
      sync = SyncRequest(
        id: s.id,
        reason: s.reason,
        requestedAt: s.requestedAt,
        startedAt: s.requestedAt,
        completedAt: DateTime.now(),
        result: {'added': 0, 'updated': waTemplates.length, 'removed': 0, 'unsupported': waTemplates.where((t) => !t.supported).length},
      );
      if (!_changes.isClosed) _changes.add(RowChange('whatsapp_sync_requests', 'update', {'id': s.id}));
    });
    return s.id;
  }

  @override
  Future<SyncRequest?> latestSync() async => sync;

  @override
  Future<WaAutomation?> automation(String trigger) async {
    final a = automations[trigger];
    return a == null
        ? null
        : WaAutomation(id: a.id, trigger: a.trigger, templateId: a.templateId, variableValues: Map.of(a.variableValues), enabled: a.enabled);
  }

  @override
  Future<void> saveAutomation(String organizationId, WaAutomation a) async {
    if (!me.isAdmin) throw UserError('Only admins can change the first message.');
    final old = automations[a.trigger];
    final changed = old == null || old.templateId != a.templateId || !jsonEquals(old.variableValues, a.variableValues);
    if (a.templateId != null && changed) {
      final t = _template(a.templateId!);
      if (!t.isSendable) throw UserError('Pick an approved template');
      final errors = checkValues(t, a.variableValues);
      if (errors.isNotEmpty) throw UserError(errors.first);
    }
    a.id ??= 'auto-${++_seq}';
    automations[a.trigger] = WaAutomation(id: a.id, trigger: a.trigger, templateId: a.templateId, variableValues: Map.of(a.variableValues), enabled: a.enabled);
  }

  @override
  Future<WaPreview> preview(String templateId, Map<String, String?> values, String leadId) async {
    final l = db.leads[leadId];
    if (l == null) throw UserError('Template or lead not found in your workspace');
    return _render(_template(templateId), values, l);
  }

  DateTime _nextWindow(DateTime now) {
    final p = prefs ?? SendPrefs();
    for (var add = 0; add < 8; add++) {
      final day = DateTime(now.year, now.month, now.day + add);
      if (p.allowedDays != null && !p.allowedDays!.contains(day.weekday % 7)) continue;
      final start = day.add(Duration(hours: p.startHour)), end = day.add(Duration(hours: p.endHour));
      if (now.isBefore(start)) return start;
      if (now.isBefore(end)) return now;
    }
    return now;
  }

  @override
  Future<CampaignQueueResult> queueCampaign(CampaignDraft d, {required bool dryRun}) async {
    final t = waTemplates.where((x) => x.id == d.templateId).firstOrNull;
    if (t == null || !t.isSendable) throw UserError('Pick an approved template');
    final errors = checkValues(t, d.values);
    if (errors.isNotEmpty) throw UserError(errors.first);
    final ids = d.leadIds.toSet();
    if (ids.isEmpty) throw UserError('Choose at least one lead');
    final leads = [for (final id in ids) db.leads[id] ?? (throw UserError('Some of these leads are not in your workspace'))];
    if (!me.isAdmin && leads.any((l) => l.assignedTo != me.id)) throw UserError('You can only message leads assigned to you');
    if (!dryRun && (d.name.trim().isEmpty || d.name.trim().length > 120)) throw UserError('Give the campaign a name (up to 120 characters)');
    final DateTime sendAt;
    if (d.sendMode == 'at_time') {
      final at = DateTime.tryParse(d.sendAtLocal ?? '');
      if (at == null || at.isBefore(DateTime.now().subtract(const Duration(minutes: 1))) || at.isAfter(DateTime.now().add(const Duration(days: 90)))) {
        throw UserError('Pick a time between now and 90 days from now');
      }
      sendAt = at;
    } else {
      sendAt = _nextWindow(DateTime.now());
    }
    final skipped = {'no_phone': 0, 'do_not_call': 0, 'missing_value': 0};
    final eligible = <Lead>[];
    final previews = <CampaignPreviewLine>[];
    for (final l in leads..sort((a, b) => a.name.compareTo(b.name))) {
      if ((l.phone ?? '').isEmpty) {
        skipped['no_phone'] = skipped['no_phone']! + 1;
      } else if (l.status == 'do-not-call') {
        skipped['do_not_call'] = skipped['do_not_call']! + 1;
      } else {
        final r = _render(t, d.values, l, campaignCreator: me.id);
        if (!r.ok) {
          skipped['missing_value'] = skipped['missing_value']! + 1;
          continue;
        }
        eligible.add(l);
        if (previews.length < 3) previews.add(CampaignPreviewLine(leadId: l.id, leadName: l.name, text: r.previewText ?? ''));
      }
    }
    if (dryRun) return CampaignQueueResult(willSend: eligible.length, skipped: skipped, sendAt: sendAt, previews: previews);
    if (eligible.isEmpty) throw UserError('None of the selected leads can be messaged');
    final c = WaCampaign(
      id: 'camp-${++_seq}',
      name: d.name.trim(),
      templateId: t.id,
      variableValues: Map.of(d.values),
      audience: {'filters': d.filters, 'lead_ids': ids.toList()},
      sendMode: d.sendMode,
      sendAt: sendAt,
      skipped: skipped,
      createdBy: me.id,
      createdAt: DateTime.now(),
    );
    waCampaigns.insert(0, c);
    for (final l in eligible) {
      waMessages.add(
        WaMessage(
          id: 'wa-${++_seq}',
          leadId: l.id,
          status: 'scheduled',
          templateName: t.name,
          templateId: t.id,
          campaignId: c.id,
          purpose: 'campaign',
          variableValues: Map.of(d.values),
          scheduledAt: sendAt,
          createdAt: DateTime.now(),
        ),
      );
    }
    _changes.add(RowChange('whatsapp_campaigns', 'update', {'id': c.id}));
    return CampaignQueueResult(campaignId: c.id, willSend: eligible.length, skipped: skipped, sendAt: sendAt, previews: previews);
  }

  @override
  Future<List<WaCampaign>> campaigns() async => List.of(waCampaigns)..sort((a, b) => (b.createdAt ?? b.sendAt).compareTo(a.createdAt ?? a.sendAt));

  @override
  Future<Map<String, WaCampaignStats>> campaignStats() async {
    final out = <String, WaCampaignStats>{};
    for (final c in waCampaigns) {
      final ms = waMessages.where((m) => m.campaignId == c.id).toList();
      int n(bool Function(WaMessage m) f) => ms.where(f).length;
      final open = n((m) => m.status == 'scheduled' || m.status == 'pending');
      out[c.id] = WaCampaignStats(
        campaignId: c.id,
        total: ms.length,
        scheduled: n((m) => m.status == 'scheduled'),
        sent: n((m) => const {'sent', 'delivered', 'read'}.contains(m.status)),
        delivered: n((m) => const {'delivered', 'read'}.contains(m.status)),
        read: n((m) => m.status == 'read'),
        replied: n((m) => m.repliedAt != null),
        failed: n((m) => m.status == 'failed'),
        cancelled: n((m) => m.status == 'cancelled'),
        status: c.cancelledAt != null
            ? 'cancelled'
            : open == 0
            ? 'completed'
            : n((m) => m.status != 'scheduled' && m.status != 'cancelled') > 0
            ? 'sending'
            : 'scheduled',
      );
    }
    return out;
  }

  @override
  Future<List<WaMessage>> campaignMessages(String campaignId) async => waMessages.where((m) => m.campaignId == campaignId).toList();

  @override
  Future<int> cancelCampaign(String campaignId) async {
    final c = waCampaigns.firstWhere((x) => x.id == campaignId, orElse: () => throw UserError('Campaign not found'));
    if (c.createdBy != me.id && !me.isAdmin) throw UserError('Only the person who scheduled it or an admin can cancel this campaign');
    c.cancelledAt ??= DateTime.now();
    var n = 0;
    for (var i = 0; i < waMessages.length; i++) {
      if (waMessages[i].campaignId == campaignId && waMessages[i].status == 'scheduled') {
        waMessages[i] = waMessages[i].copyWith(status: 'cancelled');
        n++;
      }
    }
    _changes.add(RowChange('whatsapp_campaigns', 'update', {'id': c.id}));
    return n;
  }

  @override
  Future<void> signOut() async {}

  @override
  void dispose() {}
}
