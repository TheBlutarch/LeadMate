import 'package:flutter/material.dart';

import '../../state/workspace.dart';
import '../../util/dates.dart';
import '../common.dart';
import '../sheet.dart';
import 'flow_common.dart';
import 'profile.dart';

/// Log a WhatsApp/SMS/Instagram/email conversation with an outcome (logConversation).
class ConversationSheet extends StatefulWidget {
  const ConversationSheet(this.leadId, {super.key});
  final String leadId;
  @override
  State<ConversationSheet> createState() => _ConversationSheetState();
}

class _ConversationSheetState extends State<ConversationSheet> {
  final d = <String, dynamic>{'direction': 'They messaged me', 'outcome': 'Will let me know', 'paymentStatus': 'Pending', 'followVia': 'Text'};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (d.containsKey('channel')) return;
    final ws = WorkspaceScope.read(context);
    final l = ws.lead(widget.leadId);
    d['channel'] = l == null || ws.phoneDigitsOf(l).isNotEmpty
        ? 'WhatsApp'
        : l.instagram != null
        ? 'Instagram DM'
        : l.email != null
        ? 'Email'
        : 'WhatsApp';
    d['followDate'] = addDays(ws.today, 7);
  }

  void _r() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    if (l == null) return const SizedBox.shrink();
    final o = d['outcome'];
    return SheetPage(
      title: 'Log a conversation',
      intro: '${l.name} · a message thread rather than a call.',
      children: [
        MapOptions('Channel', d, 'channel', const ['WhatsApp', 'SMS', 'Instagram DM', 'Email'], onChanged: _r),
        MapOptions('Who wrote first?', d, 'direction', const ['They messaged me', 'I messaged them'], onChanged: _r),
        LmField(
          label: 'What was said?',
          child: MapTextField(d, 'summary', lines: 4, hint: 'Paste or summarise the conversation'),
        ),
        MapOptions('Outcome', d, 'outcome', const [
          'Will let me know',
          'Wants a demo',
          'Wants to pay',
          'Follow up later',
          'Not interested',
          'Do not contact',
          'Other',
        ], onChanged: _r),
        if (o == 'Wants a demo')
          LmField(
            label: 'Demo date and time (optional)',
            child: DateTimeFields(data: d, dateKey: 'demoDate', timeKey: 'demoTime', first: ws.today, onChanged: _r),
          ),
        if (o == 'Wants to pay') MapOptions('Payment status', d, 'paymentStatus', const ['Pending', 'Paid'], onChanged: _r),
        if (o == 'Follow up later') ...[
          LmField(
            label: 'Follow up on',
            child: DateField(value: d['followDate'], first: ws.today, onChanged: (v) => setState(() => d['followDate'] = v)),
          ),
          MapOptions('Follow up by', d, 'followVia', const ['Text', 'Call'], onChanged: _r),
        ],
        if (o == 'Not interested')
          LmField(
            label: 'Reason',
            child: MapTextField(d, 'reason', lines: 3, hint: 'Why are they not interested?'),
          ),
      ],
      footer: [
        LmButton.secondary('Cancel', onPressed: () => ws.drafts.containsKey(widget.leadId) ? Sheets.close() : showProfile(ws, widget.leadId)),
        LmButton(
          'Save',
          onPressed: () {
            final out = Map<String, dynamic>.from(d);
            if (o != 'Wants a demo') out.removeWhere((k, _) => k == 'demoDate' || k == 'demoTime');
            if (o != 'Wants to pay') out.remove('paymentStatus');
            if (o != 'Follow up later') out.removeWhere((k, _) => k == 'followDate' || k == 'followVia');
            if (o != 'Not interested') out.remove('reason');
            out.updateAll((k, v) => v is String ? v.trim() : v);
            saveAndReview(ws, widget.leadId, (e) => e.saveConversation(widget.leadId, out));
          },
        ),
      ],
    );
  }
}
