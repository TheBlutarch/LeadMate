import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../domain/engine.dart';
import '../../domain/statuses.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../../util/contact.dart';
import '../common.dart';
import '../sheet.dart';
import 'conversation.dart';
import 'follow_up_call.dart';
import 'lead_sheets.dart';
import 'start.dart';
import 'task_sheets.dart';
import '../whatsapp/campaigns.dart';

void showProfile(Workspace ws, String leadId) {
  final l = ws.lead(leadId);
  if (l == null || (ws.drafts.containsKey(leadId) && ws.interactionsOf(leadId).isEmpty)) return Sheets.close();
  Sheets.show(ws, ProfileSheet(leadId));
}

class ProfileSheet extends StatefulWidget {
  const ProfileSheet(this.leadId, {super.key});
  final String leadId;
  @override
  State<ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<ProfileSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) WorkspaceScope.read(context).loadMessages(widget.leadId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    if (l == null) {
      return const SheetPage(
        title: 'Contact deleted',
        children: [],
        footer: [LmButton.secondary('Close', onPressed: Sheets.close)],
      );
    }
    final tasks = ws.openTasksFor(l.id);
    final p = ws.phoneDigitsOf(l);
    final ig = igHandle(l.instagram);
    final facts = [('Interest', l.interest), ('Specialty', l.specialty), ('Location', l.location)].where((x) => (x.$2 ?? '').isNotEmpty);
    final hist = ws.interactionsOf(l.id);
    final people = ws.people;
    final assignee = ws.member(l.assignedTo);
    final active = isOpenStatus(l.status);
    final messages = ws.messagesByLead[l.id] ?? const <WaMessage>[];
    return SheetPage(
      title: l.name,
      intro: ws.contactLine(l),
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            if (p.isNotEmpty) OptionChip('Call', selected: false, pill: true, compact: true, onTap: () => openExternal('tel:+$p')),
            if (p.isNotEmpty) OptionChip('WhatsApp', selected: false, pill: true, compact: true, onTap: () => openExternal('https://wa.me/$p')),
            if (ig.isNotEmpty)
              OptionChip(
                'Instagram',
                selected: false,
                pill: true,
                compact: true,
                onTap: () => openExternal('https://instagram.com/${Uri.encodeComponent(ig)}'),
              ),
            if (l.email != null) OptionChip('Email', selected: false, pill: true, compact: true, onTap: () => openExternal('mailto:${l.email}')),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: LmField(
                label: 'Status',
                child: DropdownButtonFormField<String>(
                  initialValue: l.status,
                  key: ValueKey('status-${l.status}'),
                  isExpanded: true,
                  items: [for (final s in allStatuses) DropdownMenuItem(value: s, child: Text(statusLabel(s)))],
                  onChanged: (v) {
                    if (v != null && v != l.status) act(ws, (e) => e.setLeadStatus(l.id, v), toast: '${l.name} moved to ${statusLabel(v)}.', close: false);
                  },
                ),
              ),
            ),
            if (people.length > 1 || assignee?.id != ws.me.id) ...[
              const SizedBox(width: 10),
              Expanded(
                child: LmField(
                  label: 'Assigned to',
                  child: DropdownButtonFormField<String>(
                    initialValue: l.assignedTo,
                    key: ValueKey('assignee-${l.assignedTo}'),
                    isExpanded: true,
                    items: [
                      for (final m in {...people, ?assignee})
                        DropdownMenuItem(
                          value: m.id,
                          child: Text('${m.fullName}${m.id == ws.me.id ? ' (you)' : ''}', overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null && v != l.assignedTo) act(ws, (e) => e.assign(l.id, v), toast: 'Assigned to ${ws.nameOf(v, you: false)}.', close: false);
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
        Notice(
          title: 'Next steps',
          body: tasks.isNotEmpty
              ? tasks.map((t) => '${ws.taskWhen(t)} · ${t.title}${t.isReengage ? ' (re-engage)' : ''}').join('\n')
              : active
              ? 'Nothing scheduled.'
              : 'None — this lead is closed.',
        ),
        if (facts.isNotEmpty) Notice(body: facts.map((x) => '${x.$1}: ${x.$2}').join('\n')),
        if ((l.memory ?? '').isNotEmpty) Notice(title: 'Notes', body: l.memory),
        if (l.formData != null && l.formData!.isNotEmpty) _FormDetails(l.formData!),
        for (final m in messages)
          _AutoMessage(
            m,
            onOpenCampaign: m.campaignId == null ? null : () => Sheets.show(ws, CampaignDetailSheet(m.campaignId!)),
            onCancel: () async {
              if (await confirm('Cancel the scheduled WhatsApp message to ${l.name}?', ok: 'Cancel message', danger: true)) {
                ws.cancelMessage(l.id, m.id);
              }
            },
          ),
        Text(
          'Added by ${ws.nameOf(l.createdBy)}${l.createdAt != null ? ' on ${DateFormat('d MMM yyyy').format(l.createdAt!)}' : ''}'
          '${l.source == 'opnforms' ? ' · website form' : ''}',
          style: const TextStyle(fontSize: 12, color: LmColors.muted),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 18,
          children: [
            LinkAction('Edit contact', onTap: () => Sheets.show(ws, EditLeadSheet(l.id))),
            if (active) LinkAction('Schedule a call or text', onTap: () => Sheets.show(ws, ScheduleFollowUpSheet(l.id))),
            if (l.status == 'paid') LinkAction('Billing details', onTap: () => Sheets.show(ws, BillingSheet(l.id))),
          ],
        ),
        const SubHeading('Interaction history'),
        if (hist.isEmpty) const Muted('No interactions yet.'),
        for (final (n, x) in hist.reversed.indexed) HistoryEntry(x, initiallyOpen: n == 0),
      ],
      footer: [
        LmButton.secondary('Log message', onPressed: () => Sheets.show(ws, ConversationSheet(l.id))),
        LmButton('Record call', onPressed: () => startCall(ws, l.id)),
      ],
    );
  }
}

class _FormDetails extends StatelessWidget {
  const _FormDetails(this.f);
  final Map<String, dynamic> f;

  static const labels = {
    'contact_name': 'Contact',
    'contact_email': 'Email',
    'contact_phone': 'Phone (as typed)',
    'practice_name': 'Practice',
    'appointment_type': 'Appointment type',
    'consultation_info': 'Consultation info',
    'extra_info': 'Extra info',
    'google_profile': 'Google profile',
    'instagram': 'Instagram',
    'social_content': 'Social content',
    'doctor_count': 'Doctors',
  };

  @override
  Widget build(BuildContext context) {
    final lines = <String>[
      for (final e in labels.entries)
        if ((f[e.key] ?? '').toString().isNotEmpty) '${e.value}: ${f[e.key]}',
    ];
    final doctors = (f['doctors'] as List?) ?? const [];
    for (final d in doctors.whereType<Map>()) {
      final bits = [
        d['specialization'] ?? d['custom_specialty'],
        if (d['online_rate'] != null) 'online ${d['online_rate']}',
        if (d['offline_rate'] != null) 'clinic ${d['offline_rate']}',
        if (d['online_schedule'] != null) 'online ${d['online_schedule']}',
        if (d['offline_schedule'] != null) 'clinic ${d['offline_schedule']}',
      ].where((x) => x != null && x.toString().isNotEmpty);
      lines.add('• ${d['name']}${bits.isEmpty ? '' : ' — ${bits.join(', ')}'}');
    }
    final other = f['other'];
    if (other is Map) {
      for (final e in other.entries) {
        lines.add('${e.key}: ${e.value}');
      }
    }
    final utm = f['utm'];
    if (utm is Map && utm.isNotEmpty) lines.add('Came from: ${utm.values.join(' / ')}');
    if (lines.isEmpty) return const SizedBox.shrink();
    return Notice(title: 'Website form', body: lines.join('\n'));
  }
}

class _AutoMessage extends StatelessWidget {
  const _AutoMessage(this.m, {required this.onCancel, this.onOpenCampaign});
  final WaMessage m;
  final VoidCallback onCancel;
  final VoidCallback? onOpenCampaign;

  @override
  Widget build(BuildContext context) {
    final f = DateFormat('EEE d MMM, h:mm a');
    String at(DateTime? t) => t == null ? '' : ' ${f.format(t)}';
    final status = switch (m.status) {
      'scheduled' => 'Scheduled for${at(m.scheduledAt)}',
      'pending' => 'Sending now',
      'sent' => 'Sent${at(m.sentAt)}',
      'delivered' => 'Delivered${at(m.deliveredAt)}',
      'read' => 'Read${at(m.readAt)}',
      'failed' => 'Failed${m.errorMessage != null ? ': ${m.errorMessage}' : ''}',
      'cancelled' => 'Cancelled',
      _ => m.status,
    };
    final title = switch (m.purpose) {
      'initial_outreach' => 'Automatic WhatsApp welcome',
      'campaign' => 'WhatsApp campaign',
      _ => 'WhatsApp message',
    };
    final values = m.valuesShown;
    return Notice(
      ai: true,
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (m.templateName != null) TextSpan(text: ' · ${m.templateName}'),
                  TextSpan(text: '\n$status${m.repliedAt != null ? ' · Replied${at(m.repliedAt)}' : ''}'),
                  if (values.isNotEmpty) TextSpan(text: '\n${values.entries.map((e) => '${e.key}: ${e.value}').join(' · ')}'),
                ],
              ),
            ),
          ),
          if (onOpenCampaign != null) TextButton(onPressed: onOpenCampaign, child: const Text('Campaign')),
          if (m.status == 'scheduled') TextButton(onPressed: onCancel, child: const Text('Cancel')),
        ],
      ),
    );
  }
}

/// Used by People/Demos quick actions.
Future<void> quickStatus(Workspace ws, Lead l, String status) =>
    act(ws, (Engine e) => e.setLeadStatus(l.id, status), toast: '${l.name} moved to ${statusLabel(status)}.', close: false);
