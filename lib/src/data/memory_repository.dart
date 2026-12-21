import 'dart:async';

import '../domain/db.dart';
import '../domain/engine.dart';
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
  final Map<String, List<WaMessage>> messages = {};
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
    repo.messages[form.id] = [
      WaMessage(
        id: 'wa-1',
        leadId: form.id,
        status: 'scheduled',
        templateName: 'leadmate_welcome',
        purpose: 'initial_outreach',
        scheduledAt: DateTime.now().add(const Duration(hours: 3)),
        createdAt: DateTime.now(),
      ),
    ];

    task(aisha, 'call', 'Call Dr. Aisha Mehta', 0, time: '11:30');
    task(kavya, 'call', 'Follow up with Dr. Kavya Rao', -1);
    task(sameer, 'text', 'Text Dr. Sameer Jain', 0, template: 'checkin');
    task(null, 'general', 'Review demo bookings', 0, note: 'Confirm demo availability for this week.');
    task(rohan, 'deliver_demo', 'Deliver demo to Dr. Rohan Kapoor', 0);
    task(neel, 'general', 'Renew Dr. Neel Shah', 330, renewal: true, note: 'Client plan is due for renewal.');
    task(form, 'call', 'Call Rao Skin Clinic', 0, note: 'New website enquiry · Online OPD.');
    task(maya, 'text', 'Text Maya Wellness', 82, template: 'reengage');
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
  Future<List<WaMessage>> messagesForLead(String leadId) async => messages[leadId] ?? const [];

  @override
  Future<void> cancelMessage(String id) async {
    for (final e in messages.entries) {
      e.value.replaceRange(0, e.value.length, [
        for (final m in e.value)
          m.id == id
              ? WaMessage(
                  id: m.id,
                  leadId: m.leadId,
                  status: 'cancelled',
                  templateName: m.templateName,
                  purpose: m.purpose,
                  scheduledAt: m.scheduledAt,
                  createdAt: m.createdAt,
                )
              : m,
      ]);
    }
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

  @override
  Future<void> signOut() async {}

  @override
  void dispose() {}
}
