import 'package:flutter/material.dart';

import '../../domain/statuses.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../../util/contact.dart';
import '../common.dart';
import '../sheet.dart';
import 'booked_call.dart';
import 'cold_call.dart';
import 'conversation.dart';
import 'follow_up_call.dart';
import 'profile.dart';
import 'task_sheets.dart';

/// "+" in the top bar: who do you want to interact with?
void startNewInteraction(Workspace ws) => Sheets.show(ws, const _SearchSheet());

void showExisting(Workspace ws, String leadId) => Sheets.show(ws, _ExistingSheet(leadId));

/// Record a call: confirm do-not-call, ask for a missing number, then pick the right form.
Future<void> startCall(Workspace ws, String leadId) async {
  final l = ws.lead(leadId);
  if (l == null) return;
  if (l.status == 'do-not-call' && !await confirm('${l.name} is marked Do not call. Record a call anyway?', ok: 'Record call')) return;
  if (ws.phoneDigitsOf(l).isEmpty) return Sheets.show(ws, _PhoneSheet(leadId));
  _begin(ws, leadId);
}

/// Always ask how you connected. Leads you've already talked to get
/// "Follow-up Call" (pre-selected) in addition to booked/cold calls and messages.
void _begin(Workspace ws, String leadId) {
  // A form submission or a WhatsApp reply is not a conversation: the first real call is still a first call (D11).
  final talked = ws.interactionsOf(leadId).any((i) => i.isConversation);
  final l = ws.lead(leadId);
  Sheets.show(ws, ChooseTypeSheet(leadId, fresh: ws.drafts.containsKey(leadId) || (l?.fromWebsiteForm ?? false), talked: talked));
}

/// Who to address on a call: the form's contact person if we have one, else the lead name.
String greetFor(Lead l) {
  final contact = (l.formData?['contact_name'] ?? '').toString().trim();
  return greetName(contact.isNotEmpty ? contact : l.name);
}

/// "Greeting" name used in scripts: "Dr. X" only if the saved name has it.
String greetName(String name) {
  final named = name.trim().isNotEmpty && name != 'Unnamed lead' && name != 'Unnamed';
  if (!named) return 'Doctor';
  final bare = name.replaceFirst(RegExp(r'^Dr\.?\s*', caseSensitive: false), '');
  return RegExp(r'^Dr\.?\s', caseSensitive: false).hasMatch(name) ? 'Dr. $bare' : name;
}

class _SearchSheet extends StatefulWidget {
  const _SearchSheet();
  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final matches = ws.searchLeads(q);
    return SheetPage(
      title: 'New interaction',
      intro: 'Who do you want to interact with?',
      children: [
        LmField(
          label: 'Search name, phone, Instagram or email',
          child: TextField(autofocus: true, decoration: hint('Dr name, phone, @handle, email'), onChanged: (v) => setState(() => q = v)),
        ),
        if (matches.isNotEmpty) ...[
          const Muted('Existing contacts'),
          for (final l in matches)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: CardBox(
                padding: const EdgeInsets.all(11),
                onTap: () => showExisting(ws, l.id),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${ws.contactLine(l)} · ${statusLabel(l.status)}', style: const TextStyle(fontSize: 13, color: LmColors.optionFg)),
                  ],
                ),
              ),
            ),
        ] else if (q.trim().isNotEmpty)
          const Muted('No match found. Create a new contact.'),
      ],
      footer: [
        LmButton.secondary('Cancel', onPressed: Sheets.close),
        LmButton('New contact', onPressed: () => Sheets.show(ws, NewContactSheet(seed: q))),
      ],
    );
  }
}

class _ExistingSheet extends StatelessWidget {
  const _ExistingSheet(this.leadId);
  final String leadId;
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(leadId);
    if (l == null) return const SizedBox.shrink();
    final hist = ws.interactionsOf(leadId);
    final next = ws.openTasksFor(leadId);
    return SheetPage(
      title: l.name,
      intro: ws.contactLine(l),
      children: [
        Notice(
          title: 'Status: ${statusLabel(l.status)}',
          body:
              'Last interaction: ${hist.isEmpty ? 'None' : hist.last.interactionDate}\n'
              '${next.isNotEmpty ? 'Next action: ${ws.taskWhen(next.first)}' : 'No scheduled action'}',
        ),
        const SubHeading('Previous interactions'),
        if (hist.isEmpty) const Muted('No prior interactions.'),
        for (final i in hist.reversed.take(3))
          Notice(title: '${i.interactionDate} · ${i.label}', body: i.summary.isNotEmpty ? i.summary : (i.outcome ?? 'Recorded')),
      ],
      footer: [
        LmButton.secondary('View profile', onPressed: () => showProfile(ws, leadId)),
        LmButton('Continue', onPressed: () => startCall(ws, leadId)),
      ],
    );
  }
}

class NewContactSheet extends StatefulWidget {
  const NewContactSheet({super.key, this.seed = ''});
  final String seed;
  @override
  State<NewContactSheet> createState() => _NewContactSheetState();
}

class _NewContactSheetState extends State<NewContactSheet> {
  late final Map<String, dynamic> d = () {
    final s = widget.seed.trim();
    if (looksLikePhone(s)) return <String, dynamic>{'phone': s};
    if (looksLikeInstagram(s)) return <String, dynamic>{'instagram': s};
    if (looksLikeEmail(s)) return <String, dynamic>{'email': s};
    return <String, dynamic>{'name': s};
  }();

  String _v(String k) => (d[k] ?? '').toString().trim();

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    return SheetPage(
      title: 'New contact',
      intro: 'Add any details you have. One identifier is enough.',
      children: [
        LmField(label: 'Name', child: MapTextField(d, 'name')),
        LmField(
          label: 'Phone number',
          child: MapTextField(d, 'phone', keyboard: TextInputType.phone),
        ),
        LmField(label: 'Instagram handle', child: MapTextField(d, 'instagram')),
        LmField(
          label: 'Email',
          child: MapTextField(d, 'email', keyboard: TextInputType.emailAddress),
        ),
      ],
      footer: [
        LmButton.secondary('Back', onPressed: () => startNewInteraction(ws)),
        LmButton(
          'Continue',
          onPressed: () {
            if ([_v('name'), _v('phone'), _v('instagram'), _v('email')].every((x) => x.isEmpty)) return showToast('Add at least one identifier.');
            final dup = ws.findDuplicate(phone: _v('phone'), instagram: _v('instagram'), email: _v('email'));
            if (dup != null) {
              showToast('${dup.name} already has these details.');
              return showExisting(ws, dup.id);
            }
            final id = ws.createDraft(name: _v('name'), phone: _v('phone'), instagram: _v('instagram'), email: _v('email'));
            Sheets.show(ws, ChooseTypeSheet(id, fresh: true));
          },
        ),
      ],
    );
  }
}

class _PhoneSheet extends StatefulWidget {
  const _PhoneSheet(this.leadId);
  final String leadId;
  @override
  State<_PhoneSheet> createState() => _PhoneSheetState();
}

class _PhoneSheetState extends State<_PhoneSheet> {
  final d = <String, dynamic>{};
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    return SheetPage(
      title: 'Phone number not recorded',
      intro: 'Add the number if you have it. You may continue without one.',
      children: [
        LmField(
          label: 'Phone number',
          child: MapTextField(d, 'phone', keyboard: TextInputType.phone, autofocus: true),
        ),
      ],
      footer: [
        LmButton.secondary('Continue without', onPressed: () => _begin(ws, widget.leadId)),
        LmButton(
          'Save & continue',
          onPressed: () async {
            final p = (d['phone'] ?? '').toString().trim();
            if (p.isEmpty) return _begin(ws, widget.leadId);
            final dup = ws.findDuplicate(phone: p, exceptId: widget.leadId);
            if (dup != null) return showToast('That number already belongs to ${dup.name}.');
            if (ws.drafts.containsKey(widget.leadId)) {
              ws.setDraftPhone(widget.leadId, p);
            } else if (!await act(ws, (e) => e.setPhone(widget.leadId, p), close: false)) {
              return;
            }
            _begin(ws, widget.leadId);
          },
        ),
      ],
    );
  }
}

/// "How did you connect?"
class ChooseTypeSheet extends StatefulWidget {
  const ChooseTypeSheet(this.leadId, {super.key, required this.fresh, this.talked = false});
  final String leadId;
  final bool fresh;

  /// They've had a real conversation before: offer (and pre-select) a follow-up call.
  final bool talked;
  @override
  State<ChooseTypeSheet> createState() => _ChooseTypeSheetState();
}

class _ChooseTypeSheetState extends State<ChooseTypeSheet> {
  late final choices = [
    if (widget.talked) 'Follow-up Call',
    ...(widget.fresh ? ['Booked Call', 'Cold Call'] : ['Cold Call', 'Booked Call']),
    'Message conversation',
  ];
  late String pick = choices.first;

  void _go(Workspace ws) => switch (pick) {
    'Follow-up Call' => Sheets.show(ws, FollowUpIntro(widget.leadId)),
    'Booked Call' => Sheets.show(ws, BookedCallSheet(widget.leadId)),
    'Cold Call' => Sheets.show(ws, ColdCallSheet(widget.leadId)),
    _ => Sheets.show(ws, ConversationSheet(widget.leadId)),
  };

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    return SheetPage(
      title: 'How did you connect?',
      intro: l?.name,
      children: [OptionRow(options: choices, value: pick, onChanged: (v) => setState(() => pick = v))],
      footer: [
        LmButton.secondary('Cancel', onPressed: () => ws.drafts.containsKey(widget.leadId) ? Sheets.close() : showProfile(ws, widget.leadId)),
        LmButton('Continue', onPressed: () => _go(ws)),
      ],
    );
  }
}
