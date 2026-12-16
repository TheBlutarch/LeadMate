import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/db.dart';
import '../models.dart';
import 'repository.dart';

typedef _Rows = PostgrestFilterBuilder<List<Map<String, dynamic>>>;

class SupabaseRepository implements Repository {
  SupabaseRepository(this.client);
  final SupabaseClient client;
  RealtimeChannel? _channel;
  StreamController<RowChange>? _changes;

  String? get _uid => client.auth.currentUser?.id;

  @override
  Future<Member?> claimMembership() async {
    final res = await client.rpc('claim_membership');
    if (res == null) return null;
    return Member.fromJson(Map<String, dynamic>.from(res as Map));
  }

  /// PostgREST returns at most 1000 rows per request: page through.
  Future<List<Map<String, dynamic>>> _all(String table, {String select = '*', _Rows Function(_Rows q)? filter, String order = 'created_at'}) async {
    const page = 1000;
    final out = <Map<String, dynamic>>[];
    for (var from = 0; ; from += page) {
      _Rows q = client.from(table).select(select);
      if (filter != null) q = filter(q);
      final rows = await q.order(order).order('id').range(from, from + page - 1);
      out.addAll(rows.map((r) => Map<String, dynamic>.from(r)));
      if (rows.length < page) return out;
    }
  }

  @override
  Future<WorkspaceSnapshot> load(Member me) async {
    final results = await Future.wait<dynamic>([
      client.from('organizations').select().eq('id', me.organizationId).single(),
      _all('users', order: 'full_name'),
      _all('leads'),
      _all('tasks', filter: (q) => q.eq('is_done', false)),
      _all(
        'interactions',
        select: 'id,lead_id,user_id,organization_id,kind,summary,outcome,data,next_action_date,next_action_time,interaction_date,created_at',
      ),
    ]);
    return WorkspaceSnapshot(
      org: Org.fromJson(Map<String, dynamic>.from(results[0] as Map)),
      members: (results[1] as List).map((r) => Member.fromJson(r)).toList(),
      leads: (results[2] as List).map((r) => Lead.fromJson(r)).toList(),
      openTasks: (results[3] as List).map((r) => Task.fromJson(r)).toList(),
      interactions: (results[4] as List).map((r) => Interaction.fromJson(r)).toList(),
    );
  }

  @override
  Future<void> applyChangeset(List<Op> ops) async {
    if (ops.isEmpty) return;
    await client.rpc('apply_changeset', params: {'p_ops': ops.map((o) => o.toJson()).toList()});
  }

  @override
  Stream<RowChange> changes(String organizationId) {
    _changes?.close();
    final controller = _changes = StreamController<RowChange>.broadcast();
    final filter = PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'organization_id', value: organizationId);
    var ch = client.channel('org-$organizationId');
    for (final table in const ['leads', 'tasks', 'interactions', 'whatsapp_messages']) {
      ch = ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        filter: filter,
        callback: (p) {
          final type = switch (p.eventType) {
            PostgresChangeEvent.insert => 'insert',
            PostgresChangeEvent.update => 'update',
            PostgresChangeEvent.delete => 'delete',
            _ => 'update',
          };
          controller.add(RowChange(table, type, p.newRecord, oldId: p.oldRecord['id']?.toString()));
        },
      );
    }
    _channel = ch..subscribe();
    return controller.stream;
  }

  @override
  Future<void> updateOrg(String organizationId, Map<String, dynamic> patch) => client.from('organizations').update(patch).eq('id', organizationId);

  @override
  Future<void> updateMyName(String fullName) => client.from('users').update({'full_name': fullName.trim()}).eq('id', _uid!);

  @override
  Future<List<WaMessage>> messagesForLead(String leadId) async {
    final rows = await client
        .from('whatsapp_messages')
        .select('id,lead_id,status,template_name,purpose,scheduled_at,sent_at,delivered_at,read_at,failed_at,error_message,created_at')
        .eq('lead_id', leadId)
        .order('created_at', ascending: false);
    return rows.map((r) => WaMessage.fromJson(r)).toList();
  }

  @override
  Future<void> cancelMessage(String id) async {
    final rows = await client.from('whatsapp_messages').update({'status': 'cancelled'}).eq('id', id).eq('status', 'scheduled').select('id');
    if (rows.isEmpty) throw Exception('That message is no longer scheduled (it may have been sent already).');
  }

  @override
  Future<List<Invitation>> invitations() async {
    final rows = await client.from('invitations').select().eq('is_accepted', false).order('created_at', ascending: false);
    return rows.map((r) => Invitation.fromJson(r)).toList();
  }

  @override
  Future<void> invite(String email, String role) => client.rpc('invite_member', params: {'p_email': email, 'p_role': role});

  @override
  Future<void> revokeInvitation(String id) => client.from('invitations').delete().eq('id', id);

  @override
  Future<void> updateMember(String userId, {required String role, required bool isActive}) =>
      client.rpc('admin_update_member', params: {'p_user_id': userId, 'p_role': role, 'p_is_active': isActive});

  @override
  Future<IntakeSettings?> intakeSettings(String organizationId) async {
    final r = await client.from('intake_settings').select().eq('organization_id', organizationId).maybeSingle();
    return r == null ? null : IntakeSettings.fromJson(r);
  }

  @override
  Future<void> saveIntakeSettings(String organizationId, IntakeSettings s) =>
      client.from('intake_settings').upsert({'organization_id': organizationId, ...s.toRow()});

  @override
  Future<SendPrefs?> sendPrefs(String organizationId) async {
    final r = await client.from('whatsapp_send_preferences').select().eq('organization_id', organizationId).maybeSingle();
    return r == null ? null : SendPrefs.fromJson(r);
  }

  @override
  Future<void> saveSendPrefs(String organizationId, SendPrefs p) =>
      client.from('whatsapp_send_preferences').upsert({'organization_id': organizationId, ...p.toRow()}, onConflict: 'organization_id');

  @override
  Future<List<ActivityEntry>> activity({int limit = 40}) async {
    final rows = await client
        .from('activity_log')
        .select('id,user_id,entity_type,action,description,created_at')
        .order('created_at', ascending: false)
        .limit(limit);
    return rows.map((r) => ActivityEntry.fromJson(r)).toList();
  }

  @override
  Future<void> signOut() async {
    dispose();
    await client.auth.signOut();
  }

  @override
  void dispose() {
    final ch = _channel;
    _channel = null;
    if (ch != null) client.removeChannel(ch);
    _changes?.close();
    _changes = null;
  }
}
