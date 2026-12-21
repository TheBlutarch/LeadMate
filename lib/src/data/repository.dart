import '../domain/db.dart';
import '../models.dart';

class WorkspaceSnapshot {
  WorkspaceSnapshot({required this.org, required this.members, required this.leads, required this.openTasks, required this.interactions});
  final Org org;
  final List<Member> members;
  final List<Lead> leads;
  final List<Task> openTasks;
  final List<Interaction> interactions;
}

/// A row change pushed by the server (Supabase Realtime).
class RowChange {
  RowChange(this.table, this.type, this.record, {this.oldId});
  final String
  table; // leads | tasks | interactions | whatsapp_messages | whatsapp_templates | whatsapp_sync_requests | whatsapp_campaigns | whatsapp_automations
  final String type; // insert | update | delete
  final Map<String, dynamic> record;
  final String? oldId;
}

abstract class Repository {
  /// The signed-in person's member row, creating it from a pending invitation
  /// for their verified email. Null = no access.
  Future<Member?> claimMembership();

  Future<WorkspaceSnapshot> load(Member me);

  /// One user action, atomically (apply_changeset RPC).
  Future<void> applyChangeset(List<Op> ops);

  Stream<RowChange> changes(String organizationId);

  Future<void> updateOrg(String organizationId, Map<String, dynamic> patch);
  Future<void> updateMyName(String fullName);

  Future<List<WaMessage>> messagesForLead(String leadId);
  Future<void> cancelMessage(String id);

  Future<List<Invitation>> invitations();
  Future<void> invite(String email, String role);
  Future<void> revokeInvitation(String id);
  Future<void> updateMember(String userId, {required String role, required bool isActive});

  Future<IntakeSettings?> intakeSettings(String organizationId);
  Future<void> saveIntakeSettings(String organizationId, IntakeSettings s);
  Future<SendPrefs?> sendPrefs(String organizationId);
  Future<void> saveSendPrefs(String organizationId, SendPrefs p);

  Future<List<ActivityEntry>> activity({int limit = 40});

  // WhatsApp templates, first message and campaigns (docs/whatsapp-templates-campaigns.md §5.2).
  Future<List<AutoField>> autoFields();
  Future<List<WaTemplate>> templates({bool includeRemoved = false});
  Future<void> saveTemplateSettings(String templateId, Map<String, String?> defaults, {required bool hidden});

  /// "Sync now" (admins). Returns the pending request's id.
  Future<String> requestTemplateSync();
  Future<SyncRequest?> latestSync();
  Future<WaAutomation?> automation(String trigger);
  Future<void> saveAutomation(String organizationId, WaAutomation a);
  Future<WaPreview> preview(String templateId, Map<String, String?> values, String leadId);
  Future<CampaignQueueResult> queueCampaign(CampaignDraft d, {required bool dryRun});
  Future<List<WaCampaign>> campaigns();
  Future<Map<String, WaCampaignStats>> campaignStats();
  Future<List<WaMessage>> campaignMessages(String campaignId);

  /// Cancels the campaign's scheduled messages. Returns how many.
  Future<int> cancelCampaign(String campaignId);

  Future<void> signOut();
  void dispose();
}

/// Friendly text for an error coming back from the backend.
String describeError(Object e) {
  final s = e.toString();
  if (s.contains('SocketException') || s.contains('Failed host lookup') || s.contains('ClientException')) {
    return 'You seem to be offline. Nothing was saved — try again.';
  }
  final m = RegExp(r'message: ([^,]+)').firstMatch(s);
  return m != null ? m.group(1)!.trim() : s.replaceFirst('Exception: ', '');
}
