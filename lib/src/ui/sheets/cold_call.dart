import 'package:flutter/material.dart';

import '../../state/workspace.dart';
import '../common.dart';
import '../sheet.dart';
import 'flow_common.dart';
import 'profile.dart';
import 'start.dart';

/// Cold-call live conversation guide (lmCold): one question per screen.
class ColdCallSheet extends StatefulWidget {
  const ColdCallSheet(this.leadId, {super.key});
  final String leadId;
  @override
  State<ColdCallSheet> createState() => _ColdCallSheetState();
}

class _ColdCallSheetState extends State<ColdCallSheet> {
  final s = <String, dynamic>{
    'good': 'Yes',
    'interested': 'Yes',
    'setup': 'Yes',
    'content': 'Yes',
    'planning': 'Yes',
    'contentMateShared': false,
    'outcome': 'Will let me know.',
    'callbackChoice': 'Doctor did not give a date',
    'paymentStatus': 'Pending',
    'demoStatus': 'To schedule',
  };
  String step = 'opening';
  bool textTomorrow = false;

  static const _back = {
    'callback': 'opening',
    'opd': 'opening',
    'interest': 'opd',
    'location': 'interest',
    'specialty': 'location',
    'setup': 'specialty',
    'content': 'setup',
    'duration': 'content',
    'followers': 'duration',
    'planning': 'content',
    'contentmate': 'planning',
    'offline': 'planning',
  };

  String get _outcomeBack => s['interested'] == 'No'
      ? 'interest'
      : s['content'] == 'Yes'
      ? 'followers'
      : s['planning'] == 'Yes'
      ? 'contentmate'
      : 'offline';

  void go(String to) => setState(() => step = to);

  String _v(String k) => (s[k] ?? '').toString().trim();

  void _save(Workspace ws) {
    if (step == 'outcome' && s['outcome'] == 'Not interested' && _v('reason').isEmpty) return showToast('Please record the reason.');
    final data = Map<String, dynamic>.from(s)..removeWhere((k, v) => v == null || v == '');
    saveAndReview(ws, widget.leadId, (e) => e.saveColdCall(widget.leadId, data, textTomorrow: textTomorrow));
  }

  Widget _ask(String q) => Notice(body: 'ASK: $q');

  /// An option row that moves to the next screen as soon as you pick.
  Widget _auto(String key, String Function(String) next) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: OptionRow(
      options: const ['Yes', 'No'],
      value: s[key],
      onChanged: (v) {
        s[key] = v;
        go(next(v));
      },
    ),
  );

  Widget _required(String label, String key) => LmField(
    label: label,
    child: MapTextField(s, key, key: ValueKey(key), autofocus: true),
  );

  Widget _callback(Workspace ws) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      MapOptions('Callback timing', s, 'callbackChoice', const [
        'Specific date and time',
        'In one week',
        'Next month',
        'Doctor did not give a date',
      ], onChanged: () => setState(() {})),
      if (s['callbackChoice'] == 'Specific date and time')
        LmField(
          label: 'Date and time',
          child: DateTimeFields(data: s, dateKey: 'callbackDate', timeKey: 'callbackTime', first: ws.today, onChanged: () => setState(() {})),
        ),
    ],
  );

  List<Widget> _outcomeFields(Workspace ws) => switch (s['outcome']) {
    'Not interested' => [LmField(label: 'Reason', child: MapTextField(s, 'reason'))],
    'Wants to pay' => [
      LmField(label: 'Product', child: MapTextField(s, 'product')),
      MapOptions('Payment status', s, 'paymentStatus', const ['Pending', 'Paid', 'Not paid'], onChanged: () => setState(() {})),
    ],
    'Wants a demo' => [
      LmField(label: 'Demo details', child: MapTextField(s, 'demoDetails', lines: 3)),
      LmField(
        label: 'Demo date and time (optional)',
        child: DateTimeFields(data: s, dateKey: 'demoDate', timeKey: 'demoTime', first: ws.today, onChanged: () => setState(() {})),
      ),
      MapOptions('Demo status', s, 'demoStatus', const ['To schedule', 'Scheduled', 'Completed'], onChanged: () => setState(() {})),
    ],
    'Asked to call later' => [_callback(ws)],
    'Will let me know.' => [LmField(label: 'Agreed next action', child: MapTextField(s, 'nextAction'))],
    'Other' => [LmField(label: 'Outcome', child: MapTextField(s, 'otherOutcome'))],
    _ => const [],
  };

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    if (l == null) return const SizedBox.shrink();
    final name = greetFor(l);
    var label = 'Continue';
    VoidCallback? next;
    final body = <Widget>[];
    switch (step) {
      case 'opening':
        body.addAll([
          SayBlock(l.fromWebsiteForm ? 'cold.opening.enquiry' : 'cold.opening', name: name),
          LmField(label: 'Is this a good time to talk?', child: _auto('good', (v) => v == 'Yes' ? 'opd' : 'callback')),
        ]);
        next = () => go(s['good'] == 'Yes' ? 'opd' : 'callback');
      case 'callback':
        body.addAll([SayBlock('cold.callback', name: name), _callback(ws)]);
        label = 'Save interaction';
        next = () => _save(ws);
      case 'opd':
        body.add(SayBlock('cold.opd', name: name));
        next = () => go('interest');
      case 'interest':
        body.addAll([_ask('“Are you interested in setting up an Online OPD?”'), _auto('interested', (v) => v == 'Yes' ? 'location' : 'outcome')]);
        next = () => go(s['interested'] == 'Yes' ? 'location' : 'outcome');
      case 'location':
        body.addAll([_ask('“Where do you currently practice, Doctor?”'), _required('Practice location', 'location')]);
        next = () => _v('location').isEmpty ? showToast('Please record the answer.') : go('specialty');
      case 'specialty':
        body.addAll([_ask('“What do you practice, Doctor?”'), _required('Specialty', 'specialty')]);
        next = () => _v('specialty').isEmpty ? showToast('Please record the answer.') : go('setup');
      case 'setup':
        body.addAll([_ask('“Do you have your own setup?”'), _auto('setup', (_) => 'content')]);
        next = () => go('content');
      case 'content':
        body.addAll([_ask('“Do you also make content?”'), _auto('content', (v) => v == 'Yes' ? 'duration' : 'planning')]);
        next = () => go(s['content'] == 'Yes' ? 'duration' : 'planning');
      case 'duration':
        body.addAll([_ask('“How long have you been creating content?”'), _required('Content creation duration', 'duration')]);
        next = () => _v('duration').isEmpty ? showToast('Please record the answer.') : go('followers');
      case 'followers':
        body.addAll([_ask('“How many followers do you have?”'), _required('Follower count', 'followers')]);
        next = () => _v('followers').isEmpty ? showToast('Please record the answer.') : go('outcome');
      case 'planning':
        body.addAll([_ask('“Are you planning to start creating content?”'), _auto('planning', (v) => v == 'Yes' ? 'contentmate' : 'offline')]);
        next = () => go(s['planning'] == 'Yes' ? 'contentmate' : 'offline');
      case 'contentmate':
        final shared = s['contentMateShared'] == true;
        body.addAll([
          SayBlock('cold.contentmate', name: name),
          Align(
            alignment: Alignment.centerLeft,
            child: OptionChip(
              shared ? 'ContentMate link shared' : 'Mark ContentMate link as shared',
              selected: shared,
              onTap: () => setState(() => s['contentMateShared'] = !shared),
            ),
          ),
          const SizedBox(height: 13),
        ]);
        next = () => go('outcome');
      case 'offline':
        body.add(SayBlock('cold.offline', name: name));
        next = () => go('outcome');
      case 'outcome':
        body.addAll([
          MapOptions(
            'Call outcome',
            s,
            'outcome',
            const ['Will let me know.', 'Not interested', 'Wants to pay', 'Wants a demo', 'Asked to call later', 'Do not contact', 'Other'],
            onChanged: () => setState(() {}),
            trailing: TextTomorrowToggle(value: textTomorrow, onChanged: (v) => setState(() => textTomorrow = v)),
          ),
          ..._outcomeFields(ws),
        ]);
        label = 'Save interaction';
        next = () => _save(ws);
    }
    final back = step == 'outcome' ? _outcomeBack : _back[step];
    return SheetPage(
      title: 'Cold call',
      children: [
        KeyedSubtree(
          key: ValueKey(step),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
        ),
        NotesField(s),
      ],
      footer: [
        if (back != null)
          LmButton.secondary('Back', onPressed: () => go(back))
        else
          LmButton.secondary('Cancel', onPressed: () => ws.drafts.containsKey(widget.leadId) ? Sheets.close() : showProfile(ws, widget.leadId)),
        LmButton(label, onPressed: next),
      ],
    );
  }
}
