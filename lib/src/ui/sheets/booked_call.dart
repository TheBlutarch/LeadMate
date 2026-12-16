import 'package:flutter/material.dart';

import '../../state/workspace.dart';
import '../common.dart';
import '../sheet.dart';
import 'flow_common.dart';
import 'profile.dart';
import 'start.dart';

/// Booked-call guide (lmBooked): the authoritative, one-question-at-a-time script.
class BookedCallSheet extends StatefulWidget {
  const BookedCallSheet(this.leadId, {super.key});
  final String leadId;
  @override
  State<BookedCallSheet> createState() => _BookedCallSheetState();
}

class _BookedCallSheetState extends State<BookedCallSheet> {
  final s = <String, dynamic>{
    'available': 'Yes',
    'setup': 'Yes',
    'content': 'Yes',
    'planning': 'Yes',
    'contentMateLinkShared': false,
    'outcome': '',
    'paymentStatus': 'Pending',
    'demoStatus': 'To schedule',
    'callbackWhen': 'No date given',
  };
  String step = 'opening';
  final trail = <String>[]; // screens visited, so Back returns to where you came from
  bool textTomorrow = false;

  String _v(String k) => (s[k] ?? '').toString().trim();

  void go(String to, {bool push = true}) => setState(() {
    if (push && step != to) trail.add(step);
    step = to;
    if (to == 'outcome' && _v('outcome').isEmpty) s['outcome'] = 'Will let me know';
  });

  void _finish(Workspace ws, String greet) {
    if (s['outcome'] == 'Not interested' && _v('reason').isEmpty) return showToast('Please record the reason.');
    final data = Map<String, dynamic>.from(s)
      ..['step'] = step
      ..['consultationConversionsAsked'] = s['consultationConversionsAsked'] == true
      ..removeWhere((k, v) => v == null || v == '');
    saveAndReview(ws, widget.leadId, (e) => e.saveBookedCall(widget.leadId, data, greetName: greet, textTomorrow: textTomorrow));
  }

  Widget _auto(String key, List<String> options, void Function(String) then) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: OptionRow(
      options: options,
      value: s[key],
      onChanged: (v) {
        s[key] = v;
        then(v);
      },
    ),
  );

  Widget _field(String label, String key, [String? hint]) => LmField(
    label: label,
    child: MapTextField(s, key, key: ValueKey('$step.$key'), hint: hint, autofocus: true),
  );

  Widget _callbackFields(Workspace ws) {
    final w = s['callbackWhen'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MapOptions('When should I call back?', s, 'callbackWhen', const [
          'Today',
          'Tomorrow',
          'Specific date and time',
          'No date given',
        ], onChanged: () => setState(() {})),
        if (w == 'Specific date and time')
          LmField(
            label: 'Date and time',
            child: DateTimeFields(data: s, dateKey: 'callbackDate', timeKey: 'callbackTime', first: ws.today, onChanged: () => setState(() {})),
          ),
        if (w == 'Today' || w == 'Tomorrow')
          LmField(
            label: 'Time',
            child: TimeField(value: s['callbackTime'], onChanged: (v) => setState(() => s['callbackTime'] = v)),
          ),
      ],
    );
  }

  List<Widget> _outcome(Workspace ws) {
    final o = s['outcome'];
    return [
      MapOptions(
        'Outcome',
        s,
        'outcome',
        const ['Will let me know', 'Not interested', 'Wants to pay / proceed', 'Wants a demo', 'Asked to call later', 'Do not contact', 'Other'],
        onChanged: () => setState(() {}),
        trailing: TextTomorrowToggle(value: textTomorrow, onChanged: (v) => setState(() => textTomorrow = v)),
      ),
      if (o == 'Not interested') _field('Reason', 'reason', 'Why are they not interested in this product?'),
      if (o == 'Wants to pay / proceed') ...[
        _field('Product', 'product', 'Online OPD'),
        MapOptions('Payment status', s, 'paymentStatus', const ['Pending', 'Payment link sent', 'Paid'], onChanged: () => setState(() {})),
      ],
      if (o == 'Wants a demo') ...[
        LmField(label: 'Demo details', child: MapTextField(s, 'demoDetails', lines: 3)),
        LmField(
          label: 'Demo date and time (optional)',
          child: DateTimeFields(data: s, dateKey: 'demoDate', timeKey: 'demoTime', first: ws.today, onChanged: () => setState(() {})),
        ),
        MapOptions('Demo status', s, 'demoStatus', const ['To schedule', 'Scheduled', 'Completed'], onChanged: () => setState(() {})),
      ],
      if (o == 'Asked to call later') _callbackFields(ws),
      if (o == 'Other') _field('Outcome', 'otherOutcome'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    if (l == null) return const SizedBox.shrink();
    final greet = greetFor(l);
    SayBlock say(String key) => SayBlock(key, key: ValueKey('say.$key'), name: greet);
    var label = 'Continue';
    late VoidCallback next;
    final body = <Widget>[];
    switch (step) {
      case 'opening':
        body.addAll([
          say(l.fromWebsiteForm ? 'booked.opening.enquiry' : 'booked.opening'),
          LmField(label: 'Is this a good time to talk?', child: _auto('available', const ['Yes', 'No', 'Not interested'], (_) => next())),
        ]);
        next = () {
          if (s['available'] == 'Not interested') {
            s['outcome'] = 'Not interested';
            go('outcome');
          } else {
            go(s['available'] == 'Yes' ? 'specialty' : 'callback');
          }
        };
      case 'callback':
        body.addAll([say('booked.callback'), _callbackFields(ws)]);
        label = 'Save interaction';
        next = () => _finish(ws, greet);
      case 'specialty':
        body.addAll([say('booked.specialty'), _field('Specialty', 'specialty', 'Specialty')]);
        next = () => _v('specialty').isEmpty ? showToast('Please record the specialty.') : go('city');
      case 'city':
        body.addAll([say('booked.city'), _field('City', 'city', 'City')]);
        next = () => _v('city').isEmpty ? showToast('Please record the city.') : go('setup');
      case 'setup':
        body.addAll([
          say('booked.setup'),
          _auto('setup', const ['Yes', 'No'], (_) => next()),
        ]);
        next = () => go(s['setup'] == 'No' ? 'noSetupIntro' : 'existingContent');
      case 'noSetupIntro':
        body.addAll([
          say('booked.noSetupIntro'),
          _auto('content', const ['Yes', 'No'], (_) => next()),
        ]);
        next = () => go(s['content'] == 'Yes' ? 'duration' : 'noContentPlan');
      case 'existingContent':
        body.addAll([
          say('booked.existingContent'),
          _auto('content', const ['Yes', 'No'], (_) => next()),
        ]);
        next = () => go(s['content'] == 'Yes' ? 'existingDuration' : 'existingNoContent');
      case 'duration' || 'existingDuration':
        body.addAll([say(step == 'duration' ? 'booked.duration' : 'booked.existingDuration'), _field('Content creation duration', 'duration')]);
        next = () => _v('duration').isEmpty ? showToast('Please record the duration.') : go(step == 'duration' ? 'followers' : 'existingFollowers');
      case 'followers' || 'existingFollowers':
        body.addAll([say('booked.followers'), _field('Follower count', 'followers')]);
        next = () => _v('followers').isEmpty ? showToast('Please record the follower count.') : go(step == 'followers' ? 'conversion' : 'existingConversion');
      case 'conversion' || 'existingConversion':
        body.addAll([say('booked.conversionQ'), say(step == 'conversion' ? 'booked.conversion' : 'booked.existingConversion')]);
        next = () {
          s['consultationConversionsAsked'] = true;
          go('outcome');
        };
      case 'noContentPlan':
        body.addAll([
          say('booked.noContentPlan'),
          _auto('planning', const ['Yes', 'No'], (_) => next()),
        ]);
        next = () => go(s['planning'] == 'Yes' ? 'contentMate' : 'noContentEnd');
      case 'contentMate':
        final shared = s['contentMateLinkShared'] == true;
        body.addAll([
          say('booked.contentMate'),
          Align(
            alignment: Alignment.centerLeft,
            child: OptionChip(
              shared ? 'ContentMate link shared' : 'Mark ContentMate link as shared',
              selected: shared,
              onTap: () => setState(() => s['contentMateLinkShared'] = !shared),
            ),
          ),
          const SizedBox(height: 13),
        ]);
        label = 'Save interaction';
        next = () {
          s['outcome'] = 'ContentMate suggested';
          _finish(ws, greet);
        };
      case 'noContentEnd':
        body.add(say('booked.noContentEnd'));
        label = 'Save interaction';
        next = () {
          s['outcome'] = 'Not making content';
          _finish(ws, greet);
        };
      case 'existingNoContent':
        body.add(say('booked.existingNoContent'));
        next = () => go('outcome');
      case 'outcome':
        body.addAll(_outcome(ws));
        label = 'Save interaction';
        next = () => _finish(ws, greet);
    }
    return SheetPage(
      title: 'Booked call',
      children: [
        KeyedSubtree(
          key: ValueKey(step),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
        ),
        NotesField(s),
      ],
      footer: [
        if (step == 'opening')
          LmButton.secondary('Cancel', onPressed: () => ws.drafts.containsKey(widget.leadId) ? Sheets.close() : showProfile(ws, widget.leadId))
        else
          LmButton.secondary('Back', onPressed: () => go(trail.isEmpty ? 'opening' : trail.removeLast(), push: false)),
        LmButton(label, onPressed: () => next()),
      ],
    );
  }
}
