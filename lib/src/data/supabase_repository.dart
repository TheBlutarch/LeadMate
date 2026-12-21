import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/db.dart';
import '../models.dart';
import 'repository.dart';

typedef _Rows = PostgrestFilterBuilder<List<Map<String, dynamic>>>;

class SupabaseRepository implements Repository {
  SupabaseRepository(this.client);
  final SupabaseClient client;
  RealtimeChannel? _channel, _waChannel;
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

    // WhatsApp catalog tables on their own channel: before migration 10 they
    // don't exist, and that must not stop the main channel.
    var wa = client.channel('org-$organizationId-whatsapp');
    for (final table in const ['whatsapp_templates', 'whatsapp_sync_requests', 'whatsapp_campaigns', 'whatsapp_automations']) {
      wa = wa.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        filter: filter,
        callback: (p) => controller.add(
          RowChange(table, p.eventType == PostgresChangeEvent.delete ? 'delete' : 'update', p.newRecord, oldId: p.oldRecord['id']?.toString()),
        ),
      );
    }
    _waChannel = wa..subscribe();
    return controller.stream;
  }

  @override
  Future<void> updateOrg(String organizationId, Map<String, dynamic> patch) => client.from('organizations').update(patch).eq('id', organizationId);

  @override
  Future<void> updateMyName(String fullName) => client.from('users').update({'full_name': fullName.trim()}).eq('id', _uid!);

  @override
  Future<List<WaMessage>> messagesForLead(String leadId) async {
    final rows = await client.from('whatsapp_messages').select(WaMessage.columns).eq('lead_id', leadId).order('created_at', ascending: false);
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

  // ------------------------------------------------------------------- WhatsApp

  Map<String, dynamic> _obj(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  @override
  Future<List<AutoField>> autoFields() async {
    final rows = await client.from('whatsapp_auto_fields').select().order('sort');
    return rows.map((r) => AutoField.fromJson(r)).toList();
  }

  @override
  Future<List<WaTemplate>> templates({bool includeRemoved = false}) async {
    var q = client.from('whatsapp_templates').select();
    if (!includeRemoved) q = q.isFilter('removed_at', null);
    final rows = await q.order('name').order('language');
    return rows.map((r) => WaTemplate.fromJson(r)).toList();
  }

  @override
  Future<void> saveTemplateSettings(String templateId, Map<String, String?> defaults, {required bool hidden}) async {
    final rows = await client
        .from('whatsapp_templates')
        .update({'variable_settings': WaTemplate.settingsJson(defaults), 'hidden': hidden})
        .eq('id', templateId)
        .select('id');
    if (rows.isEmpty) throw Exception('Only admins can change template settings.');
  }

  @override
  Future<String> requestTemplateSync() async => (await client.rpc('request_whatsapp_template_sync')).toString();

  @override
  Future<SyncRequest?> latestSync() async {
    final r = await client.from('whatsapp_sync_requests').select().order('requested_at', ascending: false).limit(1).maybeSingle();
    return r == null ? null : SyncRequest.fromJson(r);
  }

  @override
  Future<WaAutomation?> automation(String trigger) async {
    final r = await client.from('whatsapp_automations').select().eq('trigger', trigger).maybeSingle();
    return r == null ? null : WaAutomation.fromJson(r);
  }

  @override
  Future<void> saveAutomation(String organizationId, WaAutomation a) async {
    // Column grants allow insert or update, not an upsert (it would also update the key columns).
    final values = {'template_id': a.templateId, 'variable_values': a.variableValues, 'enabled': a.enabled};
    if (a.id != null) {
      final rows = await client.from('whatsapp_automations').update(values).eq('id', a.id!).select('id');
      if (rows.isEmpty) throw Exception('Only admins can change the first message.');
      return;
    }
    final row = await client.from('whatsapp_automations').insert({'organization_id': organizationId, 'trigger': a.trigger, ...values}).select('id').single();
    a.id = row['id']?.toString();
  }

  @override
  Future<WaPreview> preview(String templateId, Map<String, String?> values, String leadId) async {
    final r = await client.rpc(
      'preview_whatsapp_message',
      params: {
        'p_template_id': templateId,
        'p_variable_values': {for (final e in values.entries) e.key: e.value},
        'p_lead_id': leadId,
      },
    );
    return WaPreview.fromJson(_obj(r));
  }

  @override
  Future<CampaignQueueResult> queueCampaign(CampaignDraft d, {required bool dryRun}) async =>
      CampaignQueueResult.fromJson(_obj(await client.rpc('queue_whatsapp_campaign', params: {'p_campaign': d.toJson(dryRun: dryRun)})));

  @override
  Future<List<WaCampaign>> campaigns() async {
    final rows = await client.from('whatsapp_campaigns').select().order('created_at', ascending: false).limit(200);
    return rows.map((r) => WaCampaign.fromJson(r)).toList();
  }

  @override
  Future<Map<String, WaCampaignStats>> campaignStats() async {
    final rows = await client.from('whatsapp_campaign_stats').select();
    return {for (final r in rows) r['campaign_id'].toString(): WaCampaignStats.fromJson(r)};
  }

  @override
  Future<List<WaMessage>> campaignMessages(String campaignId) async {
    final rows = await _all('whatsapp_messages', select: WaMessage.columns, filter: (q) => q.eq('campaign_id', campaignId));
    return rows.map((r) => WaMessage.fromJson(r)).toList();
  }

  @override
  Future<int> cancelCampaign(String campaignId) async {
    final r = _obj(await client.rpc('cancel_whatsapp_campaign', params: {'p_campaign_id': campaignId}));
    return (r['cancelled'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<void> signOut() async {
    dispose();
    await client.auth.signOut();
  }

  @override
  void dispose() {
    for (final ch in [_channel, _waChannel]) {
      if (ch != null) client.removeChannel(ch);
    }
    _channel = _waChannel = null;
    _changes?.close();
    _changes = null;
  }
}
