import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/repository.dart';
import '../domain/db.dart';
import '../domain/engine.dart';
import '../domain/statuses.dart';
import '../domain/tx.dart';
import '../models.dart';
import '../util/contact.dart';
import '../util/dates.dart';

/// Everything the signed-in person's organization has in LeadMate, kept in
/// sync with Supabase. Screens read from it; every change goes through [run].
class Workspace extends ChangeNotifier {
  Workspace({required this.repo, required Member me, this.toast = _noToast, this.onSignedOut}) : _me = me; // ignore: prefer_initializing_formals

  static void _noToast(String _) {}

  final Repository repo;
  final void Function(String message) toast;
  final VoidCallback? onSignedOut;

  Member _me;
  Member get me => _me;
  Org? org;
  List<Member> members = [];
  final Db db = Db();
  final Map<String, Lead> drafts = {};
  final Map<String, List<WaMessage>> messagesByLead = {};

  bool loading = true;
  String? loadError;
  bool saving = false;

  /// Debug builds only: pretend today is another date (developer options).
  String? devDate;
  String get today => devDate ?? ymd(DateTime.now());

  // Screen state that survives tab switches.
  String todayScope = 'mine'; // mine | team
  String todayTab = 'all'; // all | call | text | general
  String peopleFilter = 'active';
  String peopleQuery = '';

  /// People → Select (for Send WhatsApp).
  bool selecting = false;
  final Set<String> selected = {};

  // WhatsApp templates and campaigns (loaded when a screen needs them).
  List<WaTemplate>? waTemplates; // null until loaded
  List<AutoField> autoFields = [];
  SyncRequest? lastSync;
  String? waError;

  /// Bumped when campaigns or the first-message automation change (Realtime),
  /// so screens showing them reload.
  int waVersion = 0;
  Timer? _waReload;

  StreamSubscription<RowChange>? _sub;
  Future<void> _writes = Future.value();
  int _pendingWrites = 0;
  Timer? _clock;
  String _seenDay = '';
  bool _disposed = false;

  // ======================================================================= lifecycle

  Future<void> load() async {
    loading = db.leads.isEmpty;
    loadError = null;
    _notify();
    try {
      final snap = await repo.load(_me);
      org = snap.org;
      members = snap.members;
      _me = members.firstWhere((m) => m.id == _me.id, orElse: () => _me);
      db.leads
        ..clear()
        ..addEntries(snap.leads.map((l) => MapEntry(l.id, l)));
      db.tasks
        ..clear()
        ..addEntries(snap.openTasks.map((t) => MapEntry(t.id, t)));
      db.interactions.clear();
      for (final i in snap.interactions) {
        db.putInteraction(i);
      }
      loading = false;
      _subscribe();
      _startClock();
      _notify();
      await syncDemoFeedback();
    } catch (e) {
      loading = false;
      loadError = describeError(e);
      _notify();
    }
  }

  Future<void> reload() => load();

  void _subscribe() {
    if (_sub != null) return;
    _sub = repo.changes(org!.id).listen(_onChange);
  }

  void _startClock() {
    _seenDay = today;
    _clock ??= Timer.periodic(const Duration(minutes: 1), (_) {
      if (today != _seenDay) {
        _seenDay = today;
        _notify();
        syncDemoFeedback();
      }
    });
  }

  /// Called when the app comes back to the foreground.
  void resumed(Duration away) {
    if (away > const Duration(minutes: 1)) {
      reload();
    } else if (today != _seenDay) {
      _seenDay = today;
      _notify();
      syncDemoFeedback();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _clock?.cancel();
    _waReload?.cancel();
    repo.dispose();
    super.dispose();
  }

  /// Change screen state (filters, tabs) and redraw.
  void setView(VoidCallback change) {
    change();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> signOut() async {
    await repo.signOut();
    onSignedOut?.call();
  }

  // ======================================================================= realtime

  void _onChange(RowChange c) {
    final r = c.record;
    switch (c.table) {
      case 'leads':
        if (c.type == 'delete') {
          if (c.oldId != null) db.removeLead(c.oldId!);
        } else {
          db.putLead(Lead.fromJson(r));
        }
      case 'tasks':
        if (c.type == 'delete') {
          db.tasks.remove(c.oldId);
        } else {
          db.putTask(Task.fromJson(r));
        }
      case 'interactions':
        if (c.type == 'delete') {
          for (final list in db.interactions.values) {
            list.removeWhere((i) => i.id == c.oldId);
          }
        } else {
          db.putInteraction(Interaction.fromJson(r));
        }
      case 'whatsapp_templates' || 'whatsapp_sync_requests':
        _waReload?.cancel();
        _waReload = Timer(const Duration(milliseconds: 300), () => loadWhatsApp(force: true));
        return;
      case 'whatsapp_campaigns' || 'whatsapp_automations':
        waVersion++;
      case 'whatsapp_messages':
        final leadId = r['lead_id']?.toString();
        if (leadId != null && messagesByLead.containsKey(leadId) && c.type != 'delete') {
          final m = WaMessage.fromJson(r);
          final list = messagesByLead[leadId]!;
          final at = list.indexWhere((x) => x.id == m.id);
          if (at >= 0) {
            list[at] = m;
          } else {
            list.insert(0, m);
          }
        }
    }
    _notify();
  }

  // ======================================================================= writes

  EngineCtx _ctx() => EngineCtx(me: _me.id, today: today, org: org!, members: memberMap);

  /// Runs one user action: applies it here immediately, then saves it as one
  /// atomic changeset. Returns the action's result, or null if it was rejected
  /// (the reason is shown) or could not be saved (the data is reloaded).
  Future<T?> run<T>(T Function(Engine e) action, {String? success}) async {
    final tx = Tx(db, drafts: drafts);
    late T result;
    try {
      result = action(Engine(tx, _ctx()));
    } on UserError catch (e) {
      toast(e.message);
      return null;
    }
    final ops = tx.ops();
    tx.applyTo(db, drafts);
    _notify();
    if (ops.isNotEmpty && !await _save(ops)) return null;
    if (success != null) toast(success);
    return result;
  }

  /// Writes go out one at a time, in order.
  Future<bool> _save(List<Op> ops) {
    final done = Completer<bool>();
    _pendingWrites++;
    saving = true;
    _writes = _writes.then((_) async {
      try {
        await repo.applyChangeset(ops);
        done.complete(true);
      } catch (e) {
        toast('Not saved: ${describeError(e)}');
        done.complete(false);
        await load();
      } finally {
        _pendingWrites--;
        saving = _pendingWrites > 0;
        _notify();
      }
    });
    return done.future;
  }

  Future<void> syncDemoFeedback() async {
    if (org == null) return;
    final tx = Tx(db, drafts: drafts);
    Engine(tx, _ctx()).syncDemoFeedback();
    final ops = tx.ops();
    if (ops.isEmpty) return;
    tx.applyTo(db, drafts);
    _notify();
    await _save(ops);
  }

  // ======================================================================= drafts

  /// A new contact stays on this device until its first interaction is saved.
  String createDraft({String? name, String? phone, String? instagram, String? email}) {
    final id = Engine.newId();
    drafts[id] = Lead(
      id: id,
      organizationId: org!.id,
      assignedTo: _me.id,
      createdBy: _me.id,
      name: (name ?? '').trim().isEmpty ? 'Unnamed lead' : name!.trim(),
      phone: normalizePhone(phone, countryCode: org!.countryCode),
      instagram: normalizeInstagram(instagram),
      email: (email ?? '').trim().isEmpty ? null : email!.trim().toLowerCase(),
    );
    _notify();
    return id;
  }

  void setDraftPhone(String id, String phone) {
    drafts[id]?.phone = normalizePhone(phone, countryCode: org!.countryCode);
  }

  void discardDrafts() {
    if (drafts.isEmpty) return;
    drafts.clear();
    _notify();
  }

  // ======================================================================= queries

  Map<String, Member> get memberMap => {for (final m in members) m.id: m};
  Member? member(String? id) => id == null ? null : memberMap[id];
  List<Member> get people => members.where((m) => !m.isSystem && m.isActive).toList();
  String get callerFirstName => firstName(_me.fullName);
  bool get isAdmin => _me.isAdmin;

  String nameOf(String? userId, {bool you = true}) {
    if (userId == null) return 'Unassigned';
    if (you && userId == _me.id) return 'You';
    final m = member(userId);
    return m == null ? 'Someone' : (m.isSystem ? m.fullName : firstName(m.fullName));
  }

  Lead? lead(String? id) => id == null ? null : (db.leads[id] ?? drafts[id]);

  List<Interaction> interactionsOf(String leadId) => db.interactionsOf(leadId);

  List<Task> openTasksFor(String leadId) => db.openTasksOf(leadId).toList()..sort((a, b) => a.sortKey.compareTo(b.sortKey));

  bool isMine(Task t) {
    if (t.leadId == null) return t.userId == _me.id;
    return lead(t.leadId)?.assignedTo == _me.id;
  }

  /// Every open task due today or earlier (overdue stays until handled).
  List<Task> dueTasks({String? scope}) {
    final s = scope ?? todayScope;
    final out = db.tasks.values.where((t) {
      if (t.isDone || t.dueDate.compareTo(today) > 0) return false;
      if (s == 'mine' && !isMine(t)) return false;
      if (t.leadId == null) return true;
      final l = db.leads[t.leadId];
      if (l == null) return false;
      // A WhatsApp reply needs an answer even from a closed lead (they wrote to us).
      if (t.type == 'whatsapp_reply') return true;
      return !isClosedStatus(l.status) || (t.isReengage && l.status != 'do-not-call');
    }).toList()..sort((a, b) => a.sortKey.compareTo(b.sortKey));
    return out;
  }

  List<Lead> filteredLeads() {
    final q = peopleQuery.trim().toLowerCase();
    final f = peopleFilter;
    final list = db.leads.values.where((l) {
      final s = l.status;
      final ok = f == 'all' || s == f || (f == 'active' && (s == 'new' || s == 'follow-up')) || (f == 'mine' && l.assignedTo == _me.id && !isClosedStatus(s));
      if (!ok) return false;
      if (q.isEmpty) return true;
      return '${l.name} ${contactLine(l)} ${l.specialty ?? ''} ${l.location ?? ''}'.toLowerCase().contains(q);
    }).toList()..sort((a, b) => (b.createdAt ?? DateTime(2100)).compareTo(a.createdAt ?? DateTime(2100)));
    return list;
  }

  List<Lead> searchLeads(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return db.leads.values
        .where((l) => '${l.name} ${l.phone ?? ''} ${l.instagram ?? ''} ${l.email ?? ''} ${l.contact ?? ''}'.toLowerCase().contains(q))
        .take(20)
        .toList();
  }

  List<Lead> demoLeads() => db.leads.values.where(Engine.isDemoLead).toList()..sort((a, b) => a.name.compareTo(b.name));

  List<Lead> clientLeads() => db.leads.values.where((l) => l.status == 'paid').toList()..sort((a, b) => a.name.compareTo(b.name));

  String contactLine(Lead l) {
    final parts = <String>{
      if (l.phone != null) l.phone!,
      if (l.instagram != null) l.instagram!,
      if (l.email != null) l.email!,
      if (l.phone == null && l.instagram == null && l.email == null && l.contact != null) l.contact!,
    };
    return parts.isEmpty ? 'No contact details' : parts.join(' · ');
  }

  String phoneDigitsOf(Lead l) => phoneDigits(l.phone ?? (looksLikePhone(l.contact ?? '') ? l.contact : null), countryCode: org?.countryCode ?? '91');

  /// Same person already saved? (phone digits, handle, email)
  Lead? findDuplicate({String? phone, String? instagram, String? email, String? exceptId}) {
    final cc = org?.countryCode ?? '91';
    final keys = {'phone': contactKey('phone', phone, countryCode: cc), 'instagram': contactKey('instagram', instagram), 'email': contactKey('email', email)};
    for (final l in db.leads.values) {
      if (l.id == exceptId) continue;
      final own = {
        'phone': contactKey('phone', l.phone, countryCode: cc),
        'instagram': contactKey('instagram', l.instagram),
        'email': contactKey('email', l.email),
      };
      for (final k in keys.keys) {
        if (keys[k]!.isNotEmpty && keys[k] == own[k]) return l;
      }
    }
    return null;
  }

  /// Latest answer recorded under any of [keys] (cold calls save "location", booked calls "city").
  String recorded(String leadId, List<String> keys, [String? fallback]) {
    for (final i in interactionsOf(leadId).reversed) {
      for (final k in keys) {
        final v = i.data[k];
        if (v != null && v.toString().isNotEmpty && v is! Map && v is! bool) return v.toString();
      }
    }
    return (fallback ?? '').isEmpty ? 'Not recorded' : fallback!;
  }

  String taskWhen(Task t) {
    final d = t.dueDate == today
        ? 'Today'
        : t.dueDate == addDays(today, 1)
        ? 'Tomorrow'
        : t.dueDate.compareTo(today) < 0
        ? 'Overdue (${t.dueDate})'
        : t.dueDate;
    return '$d${t.dueTime != null ? ' at ${t.dueTime}' : ''}';
  }

  // ======================================================================= organization settings

  Future<void> _updateOrg(Map<String, dynamic> patch, {String? success}) async {
    try {
      await repo.updateOrg(org!.id, patch);
      if (success != null) toast(success);
    } catch (e) {
      toast('Not saved: ${describeError(e)}');
    }
  }

  Future<void> saveBusinessContext(String text) async {
    org!.businessContext = text;
    _notify();
    await _updateOrg({'business_context': text}, success: 'Business context saved.');
  }

  Timer? _scriptTimer;

  /// SAY boxes save as you type (debounced).
  void saveScript(String key, String template) {
    org!.scripts = {...org!.scripts, key: template};
    _scriptTimer?.cancel();
    _scriptTimer = Timer(const Duration(milliseconds: 800), () => _updateOrg({'scripts': org!.scripts}));
  }

  Future<void> resetScripts() async {
    org!.scripts = {};
    _notify();
    await _updateOrg({'scripts': <String, dynamic>{}}, success: 'Call scripts reset.');
  }

  Future<void> saveTexting({required String countryCode, required int reengageDays, required Map<String, String> templates}) async {
    org!.settings = {...org!.settings, 'countryCode': countryCode, 'reengageDays': reengageDays};
    org!.templates = templates;
    _notify();
    await _updateOrg({'settings': org!.settings, 'templates': templates}, success: 'Texting settings saved.');
  }

  Future<void> resetTemplates() async {
    org!.templates = {};
    _notify();
    await _updateOrg({'templates': <String, dynamic>{}}, success: 'Templates reset.');
  }

  Future<void> saveMyName(String name) async {
    try {
      await repo.updateMyName(name);
      await load();
      toast('Name saved.');
    } catch (e) {
      toast('Not saved: ${describeError(e)}');
    }
  }

  void setDevDate(String? date) {
    if (!kDebugMode) return;
    devDate = (date ?? '').isEmpty ? null : date;
    _notify();
    syncDemoFeedback();
    toast(devDate != null ? 'Test date set to $devDate.' : 'Using today’s real date.');
  }

  // ======================================================================= WhatsApp

  Future<void> loadMessages(String leadId) async {
    try {
      messagesByLead[leadId] = await repo.messagesForLead(leadId);
      _notify();
    } catch (_) {
      // Not critical: the profile simply shows nothing.
    }
  }

  Future<void> cancelMessage(String leadId, String id) async {
    try {
      await repo.cancelMessage(id);
      await loadMessages(leadId);
      toast('Automatic message cancelled.');
    } catch (e) {
      toast(describeError(e));
    }
  }

  /// Templates, auto fields and the latest sync. Cheap to call: loads once
  /// unless [force] (Realtime calls it with force when they change).
  Future<void> loadWhatsApp({bool force = false}) async {
    if (waTemplates != null && !force) return;
    try {
      final results = await Future.wait<dynamic>([repo.templates(includeRemoved: true), repo.autoFields(), repo.latestSync()]);
      waTemplates = results[0] as List<WaTemplate>;
      autoFields = results[1] as List<AutoField>;
      lastSync = results[2] as SyncRequest?;
      waError = null;
    } catch (e) {
      waTemplates ??= const [];
      waError = describeError(e);
    }
    _notify();
  }

  WaTemplate? template(String? id) => id == null ? null : waTemplates?.where((t) => t.id == id).firstOrNull;
  List<WaTemplate> get sendableTemplates => (waTemplates ?? const <WaTemplate>[]).where((t) => t.isSendable).toList();
  AutoField? autoField(String? key) => autoFields.where((f) => f.key == key).firstOrNull;

  Future<void> requestTemplateSync() async {
    try {
      await repo.requestTemplateSync();
      lastSync = await repo.latestSync();
      _notify();
    } catch (e) {
      toast(describeError(e));
    }
  }

  // ----------------------------------------------------------------------- People selection

  /// Why [l] can't be picked for a WhatsApp campaign, or null if it can.
  String? whyNotSelectable(Lead l) {
    if ((l.phone ?? '').trim().isEmpty) return 'No phone number';
    if (l.status == 'do-not-call') return 'Do not call';
    if (!isAdmin && l.assignedTo != _me.id) return 'Assigned to ${nameOf(l.assignedTo, you: false)}';
    return null;
  }

  void startSelecting() {
    selecting = true;
    selected.clear();
    // Members can only message their own leads: start from those.
    if (!isAdmin && people.length > 1) peopleFilter = 'mine';
    _notify();
  }

  void stopSelecting() {
    selecting = false;
    selected.clear();
    _notify();
  }

  void toggleSelected(String leadId) {
    selected.contains(leadId) ? selected.remove(leadId) : selected.add(leadId);
    _notify();
  }

  /// Every selectable lead in the current filter and search.
  List<Lead> get selectableInView => filteredLeads().where((l) => whyNotSelectable(l) == null).toList();

  void selectAllInView() {
    selected.addAll(selectableInView.map((l) => l.id));
    _notify();
  }
}

/// Makes the workspace available to every screen and sheet.
class WorkspaceScope extends InheritedNotifier<Workspace> {
  const WorkspaceScope({super.key, required Workspace workspace, required super.child}) : super(notifier: workspace);

  static Workspace of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<WorkspaceScope>()!.notifier!;
  static Workspace read(BuildContext context) => context.getInheritedWidgetOfExactType<WorkspaceScope>()!.notifier!;
}
