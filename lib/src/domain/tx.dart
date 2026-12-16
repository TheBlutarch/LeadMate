import '../models.dart';
import 'db.dart';

/// A unit of work: the engine edits working copies of rows; [ops] turns the
/// edits into one apply_changeset call (inserted rows + only the changed
/// columns of updated rows), and [applyTo] commits them to the local store.
class Tx {
  Tx(this.base, {Map<String, Lead>? drafts}) : drafts = drafts ?? const {};

  final Db base;
  final Map<String, Lead> drafts;

  final _leads = <String, Lead>{};
  final _leadOrig = <String, Map<String, dynamic>>{};
  final _newLeads = <String>{};
  final _deletedLeads = <String>{};

  final _tasks = <String, Task>{};
  final _taskOrig = <String, Map<String, dynamic>>{};
  final _newTasks = <String>{};
  final _ignoreConflict = <String>{};
  final _deletedTasks = <String>{};

  final _newInteractions = <Interaction>[];
  final _editedInteractions = <String, Interaction>{};
  final _interactionOrig = <String, Map<String, dynamic>>{};

  /// Each lead's status when this unit of work first touched it.
  final startStatus = <String, String>{};

  /// The call task just scheduled by this action (kept open by afterCall).
  String? scheduledId;

  // ------------------------------------------------------------------ leads

  bool hasLead(String? id) => id != null && !_deletedLeads.contains(id) && (_leads.containsKey(id) || base.leads.containsKey(id) || drafts.containsKey(id));

  Lead lead(String id) {
    final cached = _leads[id];
    if (cached != null) return cached;
    final src = base.leads[id];
    if (src != null) {
      final c = src.clone();
      _leads[id] = c;
      _leadOrig[id] = src.toRow();
      startStatus[id] = src.status;
      return c;
    }
    final d = drafts[id];
    if (d != null) {
      final c = d.clone();
      _leads[id] = c;
      _newLeads.add(id);
      startStatus[id] = d.status;
      return c;
    }
    throw StateError('Unknown lead $id');
  }

  void insertLead(Lead l) {
    _leads[l.id] = l;
    _newLeads.add(l.id);
    startStatus[l.id] = l.status;
  }

  void deleteLead(String id) {
    _deletedLeads.add(id);
    _leads.remove(id);
  }

  // ------------------------------------------------------------------ tasks

  Task task(String id) {
    final cached = _tasks[id];
    if (cached != null) return cached;
    final src = base.tasks[id];
    if (src == null) throw StateError('Unknown task $id');
    final c = src.clone();
    _tasks[id] = c;
    _taskOrig[id] = src.toRow();
    return c;
  }

  Task? maybeTask(String id) => _tasks.containsKey(id) || base.tasks.containsKey(id) ? task(id) : null;

  /// Open tasks of a lead (working copies), soonest first.
  List<Task> openTasksOf(String leadId) {
    for (final t in base.openTasksOf(leadId)) {
      task(t.id);
    }
    return _tasks.values.where((t) => t.leadId == leadId && !t.isDone && !_deletedTasks.contains(t.id)).toList()
      ..sort((a, b) => a.sortKey.compareTo(b.sortKey));
  }

  List<Task> allOpenTasks() {
    for (final id in base.tasks.keys) {
      task(id);
    }
    return _tasks.values.where((t) => !t.isDone && !_deletedTasks.contains(t.id)).toList();
  }

  void addTask(Task t, {bool ignoreConflict = false}) {
    _tasks[t.id] = t;
    _newTasks.add(t.id);
    if (ignoreConflict) _ignoreConflict.add(t.id);
  }

  void deleteTask(String id) {
    if (_newTasks.remove(id)) {
      _tasks.remove(id);
    } else {
      task(id);
      _deletedTasks.add(id);
    }
  }

  // ------------------------------------------------------------------ interactions

  List<Interaction> interactionsOf(String leadId) => [
    for (final i in base.interactionsOf(leadId)) _editedInteractions[i.id] ?? i,
    ..._newInteractions.where((i) => i.leadId == leadId),
  ];

  void addInteraction(Interaction i) => _newInteractions.add(i);

  Interaction editInteraction(String leadId, String id) {
    final cached = _editedInteractions[id];
    if (cached != null) return cached;
    final fresh = _newInteractions.where((i) => i.id == id);
    if (fresh.isNotEmpty) return fresh.first;
    final src = base.interactionsOf(leadId).firstWhere((i) => i.id == id);
    final c = src.clone();
    _editedInteractions[id] = c;
    _interactionOrig[id] = src.toRow();
    return c;
  }

  // ------------------------------------------------------------------ output

  static Map<String, dynamic> _diff(Map<String, dynamic> before, Map<String, dynamic> after) => {
    for (final e in after.entries)
      if (e.key != 'id' && !jsonEquals(before[e.key], e.value)) e.key: e.value,
  };

  bool get isEmpty => ops().isEmpty;

  List<Op> ops() {
    final out = <Op>[];
    for (final id in _newLeads) {
      if (_deletedLeads.contains(id)) continue;
      out.add(Op.insert('leads', _leads[id]!.toRow()));
    }
    for (final e in _leads.entries) {
      if (_newLeads.contains(e.key)) continue;
      final d = _diff(_leadOrig[e.key]!, e.value.toRow());
      if (d.isNotEmpty) out.add(Op.update('leads', e.key, d));
    }
    for (final i in _newInteractions) {
      if (_deletedLeads.contains(i.leadId)) continue;
      out.add(Op.insert('interactions', i.toRow()));
    }
    for (final e in _editedInteractions.entries) {
      final d = _diff(_interactionOrig[e.key]!, e.value.toRow());
      if (d.isNotEmpty) out.add(Op.update('interactions', e.key, d));
    }
    for (final id in _newTasks) {
      final t = _tasks[id]!;
      if (_deletedLeads.contains(t.leadId)) continue;
      out.add(Op.insert('tasks', t.toRow(), ignoreConflict: _ignoreConflict.contains(id)));
    }
    for (final e in _tasks.entries) {
      if (_newTasks.contains(e.key) || _deletedTasks.contains(e.key) || _deletedLeads.contains(e.value.leadId)) continue;
      final d = _diff(_taskOrig[e.key]!, e.value.toRow());
      if (d.isNotEmpty) out.add(Op.update('tasks', e.key, d));
    }
    for (final id in _deletedTasks) {
      out.add(Op.delete('tasks', id));
    }
    for (final id in _deletedLeads) {
      if (base.leads.containsKey(id)) out.add(Op.delete('leads', id));
    }
    return out;
  }

  /// Commit to the local store (optimistic; the server echo replaces rows later).
  void applyTo(Db db, Map<String, Lead> draftStore) {
    for (final l in _leads.values) {
      db.putLead(l);
      draftStore.remove(l.id);
    }
    for (final i in [..._editedInteractions.values, ..._newInteractions]) {
      i.createdAt ??= DateTime.now();
      db.putInteraction(i);
    }
    for (final t in _tasks.values) {
      if (_deletedTasks.contains(t.id)) {
        db.tasks.remove(t.id);
      } else {
        db.putTask(t);
      }
    }
    for (final id in _deletedLeads) {
      db.removeLead(id);
      draftStore.remove(id);
    }
  }
}
