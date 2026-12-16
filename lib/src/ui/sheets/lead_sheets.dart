import 'package:flutter/material.dart';

import '../../domain/templates.dart';
import '../../state/workspace.dart';
import '../../util/dates.dart';
import '../common.dart';
import '../sheet.dart';
import 'profile.dart';
import 'task_sheets.dart';

class EditLeadSheet extends StatefulWidget {
  const EditLeadSheet(this.leadId, {super.key});
  final String leadId;
  @override
  State<EditLeadSheet> createState() => _EditLeadSheetState();
}

class _EditLeadSheetState extends State<EditLeadSheet> {
  Map<String, dynamic>? d;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    if (l == null) return const SizedBox.shrink();
    d ??= {'name': l.name, 'phone': l.phone, 'instagram': l.instagram, 'email': l.email, 'interest': l.interest, 'memory': l.memory};
    final x = d!;
    String v(String k) => (x[k] ?? '').toString().trim();
    return SheetPage(
      title: 'Edit contact',
      children: [
        LmField(label: 'Name', child: MapTextField(x, 'name')),
        LmField(
          label: 'Phone',
          child: MapTextField(x, 'phone', keyboard: TextInputType.phone),
        ),
        LmField(label: 'Instagram', child: MapTextField(x, 'instagram')),
        LmField(
          label: 'Email',
          child: MapTextField(x, 'email', keyboard: TextInputType.emailAddress),
        ),
        LmField(label: 'Interested in', child: MapTextField(x, 'interest')),
        LmField(label: 'Notes to remember', child: MapTextField(x, 'memory', lines: 3)),
      ],
      after: [
        if (ws.isAdmin)
          LinkAction(
            'Delete contact',
            danger: true,
            onTap: () async {
              if (!await confirm('Delete ${l.name}, their history and all their tasks? This cannot be undone.', ok: 'Delete', danger: true)) return;
              act(ws, (e) => e.deleteLead(l.id), toast: 'Contact deleted.');
            },
          ),
      ],
      footer: [
        LmButton.secondary('Cancel', onPressed: () => showProfile(ws, l.id)),
        LmButton(
          'Save',
          onPressed: () async {
            if ([v('name'), v('phone'), v('instagram'), v('email')].every((s) => s.isEmpty)) return showToast('Add at least one identifier.');
            final dup = ws.findDuplicate(phone: v('phone'), instagram: v('instagram'), email: v('email'), exceptId: l.id);
            if (dup != null) return showToast('That contact already belongs to ${dup.name}.');
            final ok = await act(
              ws,
              (e) => e.editLead(
                l.id,
                name: v('name'),
                phone: v('phone'),
                instagram: v('instagram'),
                email: v('email'),
                interest: v('interest'),
                memory: v('memory'),
              ),
              toast: 'Contact saved.',
              close: false,
            );
            if (ok) showProfile(ws, l.id);
          },
        ),
      ],
    );
  }
}

class ScheduleFollowUpSheet extends StatefulWidget {
  const ScheduleFollowUpSheet(this.leadId, {super.key});
  final String leadId;
  @override
  State<ScheduleFollowUpSheet> createState() => _ScheduleFollowUpSheetState();
}

class _ScheduleFollowUpSheetState extends State<ScheduleFollowUpSheet> {
  final d = <String, dynamic>{'type': 'Call', 'template': 'checkin'};

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    if (l == null) return const SizedBox.shrink();
    d['date'] ??= addDays(ws.today, 1);
    return SheetPage(
      title: 'Schedule follow-up',
      intro: '${l.name} · A new call replaces any call already scheduled for them.',
      children: [
        LmField(
          label: 'Type',
          child: OptionRow(options: const ['Call', 'Text'], value: d['type'], onChanged: (v) => setState(() => d['type'] = v)),
        ),
        if (d['type'] == 'Text')
          LmField(
            label: 'Text template',
            child: DropdownButtonFormField<String>(
              initialValue: d['template'],
              isExpanded: true,
              items: [
                for (final e in templateLabels.entries)
                  if (e.key != 'reengage') DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => d['template'] = v,
            ),
          ),
        LmField(
          label: 'Date',
          child: DateField(value: d['date'], first: ws.today, onChanged: (v) => setState(() => d['date'] = v)),
        ),
        LmField(
          label: 'Time (optional)',
          child: TimeField(value: d['time'], onChanged: (v) => setState(() => d['time'] = v)),
        ),
        LmField(
          label: 'Note',
          child: MapTextField(d, 'note', hint: 'Optional'),
        ),
      ],
      footer: [
        LmButton.secondary('Cancel', onPressed: () => showProfile(ws, l.id)),
        LmButton(
          'Schedule',
          onPressed: () async {
            final date = d['date'] as String?;
            if (date == null) return showToast('Choose today or a future date.');
            final t = await ws.run(
              (e) => e.scheduleFollowUp(l.id, call: d['type'] == 'Call', template: d['template'], date: date, time: d['time'], note: d['note']),
            );
            if (t == null) return;
            showProfile(ws, l.id);
            showToast('Scheduled: ${ws.taskWhen(t)}.');
          },
        ),
      ],
    );
  }
}

/// Move to Clients / update billing (payClient).
class BillingSheet extends StatefulWidget {
  const BillingSheet(this.leadId, {super.key});
  final String leadId;
  @override
  State<BillingSheet> createState() => _BillingSheetState();
}

class _BillingSheetState extends State<BillingSheet> {
  Map<String, dynamic>? d;

  String _num(num? n) => n == null ? '' : (n == n.roundToDouble() ? n.toInt().toString() : n.toString());

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    if (l == null) return const SizedBox.shrink();
    final isClient = l.status == 'paid' && l.isClient;
    d ??= {
      'oneTime': _num(l.oneTimeAmount),
      'monthly': _num(l.monthlyAmount),
      'services': l.services ?? '',
      'months': '${l.monthsPaid ?? 0}',
      'duration': '${l.planMonths ?? 12}',
    };
    final x = d!;
    const numKb = TextInputType.numberWithOptions(decimal: true);
    return SheetPage(
      title: '${isClient ? 'Billing' : 'Move to Clients'}: ${l.name}',
      intro: isClient
          ? 'Update payments received. The renewal reminder is recalculated.'
          : 'Marks them as Paying, closes their open sales tasks and saves billing details.',
      children: [
        LmField(
          label: 'One-time payment (₹)',
          child: MapTextField(x, 'oneTime', keyboard: numKb),
        ),
        LmField(
          label: 'Monthly payment (₹)',
          child: MapTextField(x, 'monthly', keyboard: numKb),
        ),
        LmField(
          label: 'Services opted',
          child: MapTextField(x, 'services', hint: 'Online OPD, ContentMate…'),
        ),
        LmField(
          label: 'Monthly payments received so far',
          child: MapTextField(x, 'months', keyboard: TextInputType.number),
        ),
        LmField(
          label: 'Plan length (months)',
          child: MapTextField(x, 'duration', keyboard: TextInputType.number),
        ),
      ],
      footer: [
        LmButton.secondary('Cancel', onPressed: Sheets.close),
        LmButton(
          isClient ? 'Save billing' : 'Confirm paid',
          onPressed: () {
            final oneTime = num.tryParse(x['oneTime'].toString().trim()), monthly = num.tryParse(x['monthly'].toString().trim());
            final months = int.tryParse(x['months'].toString().trim()), duration = int.tryParse(x['duration'].toString().trim());
            if (oneTime == null || monthly == null || oneTime < 0 || monthly < 0) return showToast('Enter both payment amounts (0 if none).');
            if (months == null || months < 0 || duration == null || duration < 1) return showToast('Enter the payments received and the plan length.');
            act(ws, (e) => e.payClient(l.id, oneTime: oneTime, monthly: monthly, services: x['services'].toString(), monthsPaid: months, planMonths: duration));
          },
        ),
      ],
    );
  }
}
