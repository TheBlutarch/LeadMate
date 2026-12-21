import 'package:flutter/material.dart';

import '../../domain/statuses.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../../util/dates.dart';
import '../common.dart';
import '../sheet.dart';
import 'flow_common.dart';
import 'profile.dart';

/// Review what is known before a follow-up call (lmFollowIntro).
class FollowUpIntro extends StatelessWidget {
  const FollowUpIntro(this.leadId, {super.key});
  final String leadId;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(leadId);
    if (l == null) return const SizedBox.shrink();
    final hist = ws.interactionsOf(leadId);
    String rec(List<String> k, [String? f]) => ws.recorded(leadId, k, f);
    final specialty = rec(['specialty'], l.specialty), location = rec(['location', 'city'], l.location);
    final setup = rec(['setup']), content = rec(['content']), plan = rec(['planning']);
    var summary =
        '${l.name} practices ${specialty == 'Not recorded' ? '(specialty not recorded)' : specialty}'
        '${location == 'Not recorded' ? '' : ' in $location'}. ';
    if (setup != 'Not recorded') summary += 'Own online setup: $setup. ';
    if (content != 'Not recorded') summary += 'Creates content: $content. ';
    if (plan != 'Not recorded') summary += 'Plans to create content: $plan. ';
    summary += 'Previous outcome: ${hist.isEmpty ? 'Not recorded' : hist.last.outcome ?? 'Not recorded'}.';
    final previous = hist.reversed.where((x) => (x.data['notes'] ?? '').toString().isNotEmpty || x.summary.isNotEmpty);
    final rows = [
      ('Phone', l.phone ?? 'Not recorded'),
      ('Instagram', l.instagram ?? 'Not recorded'),
      ('Specialty', specialty),
      ('Practice location', location),
      ('Online setup', setup),
      ('Creates content', content),
      ('Plans content', plan),
      ('Content duration', rec(['duration'], l.profile['duration']?.toString())),
      ('Followers', rec(['followers'], l.profile['followers']?.toString())),
      ('Product interest', l.interest ?? 'Not recorded'),
      ('Sales status', statusLabel(l.status)),
    ];
    return SheetPage(
      title: 'Follow-up call',
      intro: 'Review the recorded information before starting a new call record.',
      children: [
        Notice(title: 'Doctor information', body: rows.map((r) => '${r.$1}: ${r.$2}').join('\n')),
        Notice(title: 'Previous interaction summary', body: summary),
        if (previous.isNotEmpty) Notice(title: 'Previous notes (read only)', body: (previous.first.data['notes'] ?? previous.first.summary).toString()),
        const SubHeading('Previous interactions'),
        if (hist.isEmpty) const Muted('No previous interactions.'),
        for (final (n, x) in hist.reversed.indexed) HistoryEntry(x, initiallyOpen: n == 0),
      ],
      footer: [
        LmButton.secondary('Back', onPressed: () => showProfile(ws, leadId)),
        LmButton('Start Follow-up Call', onPressed: () => Sheets.show(ws, FollowUpForm(leadId))),
      ],
    );
  }
}

/// One past interaction, expandable to every recorded answer.
class HistoryEntry extends StatelessWidget {
  const HistoryEntry(this.x, {super.key, this.initiallyOpen = false});
  final Interaction x;
  final bool initiallyOpen;

  static String _show(Object? v) => v is Map ? v.entries.map((e) => '${e.key} ${e.value}').join(', ') : v.toString();

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    // WhatsApp replies and opt-outs keep the raw message in data (number, ids): show only the text.
    final inbound = x.kind == 'whatsapp_reply' || x.kind == 'whatsapp_opt_out';
    final answers = inbound
        ? const <MapEntry<String, dynamic>>[]
        : x.data.entries.where((e) => e.value != null && e.value != '' && e.value != false && e.key != 'notes' && e.key != 'form');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: LmColors.noticeBg,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: initiallyOpen,
            tilePadding: const EdgeInsets.symmetric(horizontal: 11),
            childrenPadding: const EdgeInsets.fromLTRB(11, 0, 11, 11),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            iconColor: LmColors.noticeFg,
            collapsedIconColor: LmColors.noticeFg,
            title: Text(
              inbound
                  ? '${x.interactionDate} · ${x.label}${x.kind == 'whatsapp_reply' ? ': ${x.summary}' : ''}'
                  : '${x.interactionDate} · ${x.label} · ${x.outcome ?? 'No outcome'} · by ${ws.nameOf(x.userId, you: false)}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: LmColors.noticeFg),
            ),
            children: [
              DefaultTextStyle.merge(
                style: const TextStyle(fontSize: 13, color: LmColors.noticeFg, height: 1.4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(inbound ? 'Message' : 'Answers / notes', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(x.summary.isNotEmpty ? x.summary : (x.data['notes'] ?? 'Not recorded').toString()),
                    for (final e in answers) Text('${e.key}: ${_show(e.value)}'),
                    if (x.nextActionDate != null) Text('Next action: ${whenLabel(x.nextActionDate, x.nextActionTime)}'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Record a follow-up call: no script, only what happened (lmFollowForm).
class FollowUpForm extends StatefulWidget {
  const FollowUpForm(this.leadId, {super.key});
  final String leadId;
  @override
  State<FollowUpForm> createState() => _FollowUpFormState();
}

class _FollowUpFormState extends State<FollowUpForm> {
  final d = <String, dynamic>{
    'connected': 'Yes',
    'noConnectOutcome': 'No answer',
    'retry': 'Retry tomorrow',
    'spokeToDoctor': 'Yes',
    'speakNext': 'Call in one week',
    'paymentLinkSent': 'No',
    'paymentStatus': 'Pending',
    'demoStatus': 'To schedule',
    'futureContact': 'Yes',
    'when': 'Did not give a date',
    'noDateAction': 'Occasional follow-up list',
  };
  bool textTomorrow = false;

  void _r() => setState(() {});

  Widget _opts(String? label, String key, List<String> o) => MapOptions(label, d, key, o, onChanged: _r);
  Widget _text(String label, String key, {int lines = 1, String? hint}) => LmField(
    label: label,
    child: MapTextField(d, key, lines: lines, hint: hint),
  );
  Widget _dateTime(String label, String dk, String tk, String first) => LmField(
    label: label,
    child: DateTimeFields(data: d, dateKey: dk, timeKey: tk, first: first, onChanged: _r),
  );

  List<Widget> _outcomeExtra(Workspace ws) => switch (d['outcome']) {
    'Wants to pay' => [
      _text('Product', 'product'),
      _text('Quoted price', 'quotedPrice'),
      _opts('Payment link sent?', 'paymentLinkSent', ['Yes', 'No']),
      _opts('Payment status', 'paymentStatus', ['Pending', 'Paid', 'Not sent']),
      _text('Next action', 'nextAction'),
    ],
    'Wants a demo' => [
      _text('Product to demonstrate', 'product'),
      _dateTime('Demo date and time', 'demoDate', 'demoTime', ws.today),
      _opts('Demo status', 'demoStatus', ['To schedule', 'Scheduled', 'Completed']),
      _text('Next action', 'nextAction'),
    ],
    'Will let you know' => [
      _text('Reason for delaying', 'delayReason', lines: 3),
      _opts('Agreed to future contact?', 'futureContact', ['Yes', 'No']),
      if (d['futureContact'] == 'Yes')
        LmField(
          label: 'Next follow-up date',
          child: DateField(value: d['callbackDate'], first: ws.today, onChanged: (v) => setState(() => d['callbackDate'] = v)),
        ),
    ],
    'Asked to call later' => [
      MapOptions(
        'When should we call again?',
        d,
        'when',
        const ['Did not give a date', 'Specific date', 'In one week', 'Next month'],
        onChanged: () => setState(() {
          if (d['when'] == 'Next month') d['callbackDate'] = addMonths(ws.today, 1);
        }),
      ),
      if (d['when'] == 'Specific date' || d['when'] == 'Next month') _dateTime('Callback date and time', 'callbackDate', 'callbackTime', ws.today),
      _opts('Next action if no date was given', 'noDateAction', ['Occasional follow-up list', 'No action']),
    ],
    'Not interested' => [_text('Why is the doctor not interested?', 'reason', lines: 3), _text('Relevant product', 'product', hint: 'e.g. Online OPD')],
    'Other' => [_text('Outcome details', 'otherOutcome', lines: 3), _text('Next action', 'nextAction')],
    _ => const [],
  };

  void _save(Workspace ws) {
    final connected = d['connected'], spoke = connected == 'Yes' ? d['spokeToDoctor'] : 'No';
    final outcome = connected == 'No'
        ? d['noConnectOutcome']
        : spoke == 'No'
        ? 'Could not speak to doctor'
        : d['outcome'];
    String s(String k) => (d[k] ?? '').toString().trim();
    if (outcome == null) return showToast('Choose the outcome of the call.');
    if (outcome == 'Not interested' && s('reason').isEmpty) return showToast('Please record why they are not interested.');
    final out = <String, dynamic>{'connected': connected, 'spokeToDoctor': spoke, 'outcome': outcome, 'notes': s('notes')};
    if (connected == 'No') {
      out.addAll({'retry': d['retry'], 'retryDate': d['retryDate'], 'retryTime': d['retryTime']});
      if (outcome == 'Other') {
        if (s('noConnectDetails').isEmpty) return showToast('Please describe what happened.');
        out['otherOutcome'] = s('noConnectDetails');
      }
    } else if (spoke == 'No') {
      out.addAll({'speakReason': s('speakReason'), 'speakNext': d['speakNext'], 'callbackDate': d['callbackDate'], 'callbackTime': d['callbackTime']});
    } else {
      if (outcome == 'Other' && s('otherOutcome').isEmpty) return showToast('Please describe the outcome.');
      const extra = {
        'Wants to pay': ['product', 'quotedPrice', 'paymentLinkSent', 'paymentStatus', 'nextAction'],
        'Wants a demo': ['product', 'demoDate', 'demoTime', 'demoStatus', 'nextAction'],
        'Will let you know': ['delayReason', 'futureContact', 'callbackDate'],
        'Asked to call later': ['when', 'callbackDate', 'callbackTime', 'noDateAction'],
        'Not interested': ['reason', 'product'],
        'Other': ['otherOutcome', 'nextAction'],
      };
      for (final k in extra[outcome] ?? const <String>[]) {
        out[k] = d[k];
      }
    }
    out.removeWhere((k, v) => v == null || v == '');
    saveAndReview(ws, widget.leadId, (e) => e.saveFollowUp(widget.leadId, out, textTomorrow: textTomorrow));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final connected = d['connected'] == 'Yes';
    return SheetPage(
      title: 'Record follow-up call',
      intro: 'No script — record only what happened.',
      children: [
        _opts('Call connected?', 'connected', ['Yes', 'No']),
        if (!connected) ...[
          MapOptions(
            'Call outcome',
            d,
            'noConnectOutcome',
            const ['No answer', 'Busy', 'Switched off / unreachable', 'Invalid number', 'Other'],
            onChanged: () => setState(() {
              if (d['noConnectOutcome'] == 'Invalid number') d['retry'] = 'No action';
            }),
            trailing: TextTomorrowToggle(value: textTomorrow, onChanged: (v) => setState(() => textTomorrow = v)),
          ),
          if (d['noConnectOutcome'] == 'Other') _text('What happened?', 'noConnectDetails', lines: 3),
          _opts('Retry / next action', 'retry', ['Retry tomorrow', 'Retry in one week', 'Choose a date', 'No action']),
          if (d['retry'] == 'Choose a date') _dateTime('Retry date and time', 'retryDate', 'retryTime', ws.today),
        ] else ...[
          _opts('Could you speak to the doctor?', 'spokeToDoctor', ['Yes', 'No']),
          if (d['spokeToDoctor'] == 'No') ...[
            _text('Reason', 'speakReason', lines: 3),
            _opts('Next action', 'speakNext', ['Call in one week', 'Choose a date', 'No action']),
            if (d['speakNext'] == 'Choose a date') _dateTime('Callback date and time', 'callbackDate', 'callbackTime', ws.today),
          ] else ...[
            MapOptions(
              'Outcome of the call',
              d,
              'outcome',
              const ['Will let you know', 'Wants a demo', 'Wants to pay', 'Asked to call later', 'Not interested', "Can't afford", 'Do not contact', 'Other'],
              onChanged: _r,
              trailing: TextTomorrowToggle(value: textTomorrow, onChanged: (v) => setState(() => textTomorrow = v)),
            ),
            ..._outcomeExtra(ws),
          ],
        ],
        NotesField(d),
      ],
      footer: [
        LmButton.secondary('Back to history', onPressed: () => Sheets.show(ws, FollowUpIntro(widget.leadId))),
        LmButton('Save Interaction', onPressed: () => _save(ws)),
      ],
    );
  }
}
