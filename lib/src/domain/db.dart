import '../models.dart';

/// One operation of the apply_changeset RPC.
class Op {
  Op.insert(this.table, Map<String, dynamic> this.row, {this.ignoreConflict = false}) : op = 'insert', id = row['id'] as String?;
  Op.update(this.table, String this.id, Map<String, dynamic> this.row) : op = 'update', ignoreConflict = false;
  Op.delete(this.table, String this.id) : op = 'delete', row = null, ignoreConflict = false;

  final String table, op;
  final String? id;
  final Map<String, dynamic>? row;
  final bool ignoreConflict;

  Map<String, dynamic> toJson() => {
    'table': table,
    'op': op,
    if (id != null) 'id': id,
    if (row != null) 'row': row,
    if (ignoreConflict) 'on_conflict': 'ignore',
  };

  @override
  String toString() => 'Op($op $table $id ${row?.keys.toList()})';
}

/// The working set the app holds in memory: every lead, every OPEN task and
/// every interaction of the organization.
class Db {
  Db({Map<String, Lead>? leads, Map<String, Task>? tasks, Map<String, List<Interaction>>? interactions})
    : leads = leads ?? {},
      tasks = tasks ?? {},
      interactions = interactions ?? {};

  final Map<String, Lead> leads;
  final Map<String, Task> tasks; // open tasks only
  final Map<String, List<Interaction>> interactions; // by lead, oldest first

  List<Interaction> interactionsOf(String leadId) => interactions[leadId] ?? const [];

  Iterable<Task> openTasksOf(String leadId) => tasks.values.where((t) => t.leadId == leadId && !t.isDone);

  void putLead(Lead l) => leads[l.id] = l;

  void putTask(Task t) {
    if (t.isDone) {
      tasks.remove(t.id);
    } else {
      tasks[t.id] = t;
    }
  }

  void putInteraction(Interaction i) {
    final list = interactions.putIfAbsent(i.leadId, () => []);
    final at = list.indexWhere((x) => x.id == i.id);
    if (at >= 0) {
      list[at] = i;
    } else {
      list.add(i);
      list.sort((a, b) {
        final c = a.interactionDate.compareTo(b.interactionDate);
        if (c != 0) return c;
        return (a.createdAt ?? DateTime(2100)).compareTo(b.createdAt ?? DateTime(2100));
      });
    }
  }

  void removeLead(String id) {
    leads.remove(id);
    tasks.removeWhere((_, t) => t.leadId == id);
    interactions.remove(id);
  }
}
