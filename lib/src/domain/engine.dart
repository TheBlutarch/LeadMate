/// LeadMate's follow-up rules, ported from the approved web prototype (app.js,
/// removed from the repo; see commit 56a953e,
/// "Final workflow layer" + "Texting layer"). Every public method edits rows
/// through a [Tx]; the workspace sends the result as ONE atomic changeset.
///
/// Rules this layer enforces (unchanged from the prototype):
///  - One open call per lead: scheduling a callback replaces other open calls.
///  - Recording a call closes that lead's due call tasks; every open lead keeps
///    a next step unless "No action" was chosen explicitly.
///  - Closed leads (not interested / do not call / can't afford) get their open
///    tasks closed and, except do-not-call, a re-engage text after N days.
///  - Sending a text logs it and schedules a reply check 2 days later; no reply
///    → nudge (max 3 texts) → No response.
library;

import 'package:uuid/uuid.dart';

import '../models.dart';
import '../util/contact.dart';
import '../util/dates.dart';
import 'statuses.dart';
import 'templates.dart';
import 'tx.dart';

const _uuid = Uuid();

/// A validation problem to show the user; nothing is saved.
class UserError implements Exception {
  UserError(this.message);
  final String message;
  @override
  String toString() => message;
}

class EngineCtx {
  EngineCtx({required this.me, required this.today, required this.org, required this.members});
  final String me;
  final String today;
  final Org org;
  final Map<String, Member> members;
}

class Engine {
  Engine(this.tx, this.ctx);
  final Tx tx;
  final EngineCtx ctx;

  String get today => ctx.today;
  String add(int n) => addDays(today, n);
  static String newId() => _uuid.v4();

  bool active(Lead l) => isOpenStatus(l.status);

  void done(Task t, [String reason = 'completed']) {
    t.isDone = true;
    t.closedReason = reason;
    t.completedAt = DateTime.now();
  }

  String? _blank(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();
  String _s(Map d, String k) => (d[k] ?? '').toString().trim();

  Task _task(
    Lead? l, {
    required String type,
    required String title,
    required String due,
    String? time,
    String? note,
    String? template,
    Map<String, dynamic>? vars,
    int attempt = 1,
    bool reengage = false,
    bool demoFeedback = false,
    bool renewal = false,
    String? id,
    Map<String, dynamic>? meta,
  }) => Task(
    id: id ?? newId(),
    organizationId: ctx.org.id,
    userId: l?.assignedTo ?? ctx.me,
    leadId: l?.id,
    type: type,
    title: title,
    note: _blank(note),
    dueDate: due,
    dueTime: _blank(time),
    template: template,
    attempt: attempt,
    isReengage: reengage,
    isDemoFeedback: demoFeedback,
    isRenewal: renewal,
    meta: {...?meta, if (vars != null && vars.isNotEmpty) 'vars': vars},
  );

  Interaction _interaction(Lead l, String kind, String summary, {String? outcome, Map<String, dynamic>? data, String? nextDate, String? nextTime}) =>
      Interaction(
        id: newId(),
        leadId: l.id,
        userId: ctx.me,
        organizationId: ctx.org.id,
        kind: kind,
        summary: summary,
        outcome: outcome,
        data: data,
        nextActionDate: _blank(nextDate),
        nextActionTime: _blank(nextTime),
        interactionDate: today,
        createdAt: DateTime.now(),
      );

  // ======================================================================= core

  /// One scheduled call per lead: a new callback replaces any other open call.
  Task schedule(String leadId, String date, String? time) {
    final l = tx.lead(leadId);
    for (final t in tx.openTasksOf(leadId).where((t) => t.type == 'call' && !t.isDemoFeedback)) {
      done(t, 'rescheduled');
    }
    final t = _task(l, type: 'call', title: 'Follow up with ${l.name}', due: date, time: time);
    tx.addTask(t);
    if (l.status == 'new' || l.status == 'no-response') l.status = 'follow-up';
    l.nextActionDate = date;
    l.nextActionTime = _blank(time);
    tx.scheduledId = t.id;
    return t;
  }

  /// Close every open sales task (renewals stay).
  void closeSalesTasks(String leadId, {String? spare}) {
    for (final t in tx.openTasksOf(leadId).where((t) => !t.isRenewal && t.id != spare)) {
      done(t, 'closed');
    }
  }

  /// Talking to a closed lead reopens it as Follow up, unless they closed it again on this call.
  void reopenAfterTalk(Lead l, String? outcome) {
    if (isClosedStatus(l.status) && !const ['Not interested', 'Do not contact', "Can't afford"].contains(outcome)) {
      l.status = 'follow-up';
    }
  }

  /// Adds a text task (deduped per lead, date and template).
  Task? queueTemplateText(
    String leadId,
    String date,
    String key, {
    Map<String, dynamic> vars = const {},
    int attempt = 1,
    bool reengage = false,
    bool renewal = false,
  }) {
    final l = tx.lead(leadId);
    if (!(active(l) || ((reengage || renewal) && l.status != 'do-not-call'))) return null;
    if (tx.openTasksOf(leadId).any((t) => t.type == 'text' && t.dueDate == date && (t.template ?? 'checkin') == key)) {
      return null;
    }
    final t = _task(
      l,
      type: 'text',
      title: 'Text ${l.name}',
      due: date,
      note: templateLabels[key] ?? '',
      template: key,
      vars: vars,
      attempt: attempt,
      reengage: reengage,
      renewal: renewal,
    );
    tx.addTask(t);
    return t;
  }

  bool queueTextAfter(String leadId, int days) => queueTemplateText(leadId, add(days), 'checkin') != null;

  void queueReengage(String leadId) {
    final days = ctx.org.reengageDays;
    if (days <= 0) return;
    if (tx.openTasksOf(leadId).any((t) => t.isReengage)) return;
    queueTemplateText(leadId, add(days), 'reengage', reengage: true);
  }

  void scheduleDemo(String leadId, String date, String? time, String? product) {
    final l = tx.lead(leadId);
    for (final t in tx.openTasksOf(leadId).where((t) => t.type == 'deliver_demo' || (t.type == 'text' && t.template == 'demo_reminder'))) {
      done(t, 'rescheduled');
    }
    tx.addTask(
      _task(l, type: 'deliver_demo', title: 'Demo with ${l.name}', note: (product ?? '').isNotEmpty ? 'Product: $product' : null, due: date, time: time),
    );
    final before = addDays(date, -1);
    queueTemplateText(leadId, before.compareTo(today) < 0 ? today : before, 'demo_reminder', vars: {'when': whenLabel(date, time), 'product': product ?? ''});
  }

  /// Keep tasks consistent with the lead's status; closing a lead queues a re-engage text.
  void settleLead(Lead l, {String? spare}) {
    final s = l.status;
    final prev = tx.startStatus[l.id];
    final open = tx.openTasksOf(l.id);
    // Sales tasks close only when a lead becomes paying, so later calls with a client keep their callbacks.
    if (s == 'paid' && prev != 'paid') closeSalesTasks(l.id, spare: spare);
    if (isClosedStatus(s)) {
      for (final t in open.where((t) => !t.isRenewal && !(t.isReengage && s != 'do-not-call'))) {
        done(t, 'closed');
      }
      if (prev != s && s != 'do-not-call') queueReengage(l.id);
    } else if (s != 'no-response') {
      for (final t in open.where((t) => t.isReengage)) {
        done(t, 'reopened');
      }
    }
  }

  /// Runs after every recorded call.
  void afterCall(String leadId, {bool noAction = false, bool missed = false, bool textTomorrow = false}) {
    final l = tx.lead(leadId);
    final keep = tx.scheduledId;
    tx.scheduledId = null;
    final handled = tx.openTasksOf(leadId).where((t) => t.type == 'call' && t.dueDate.compareTo(today) <= 0 && t.id != keep).toList();
    for (final t in handled) {
      done(t, 'handled');
    }
    // The demo feedback call happened: clear the reminder so a new feedback date can be set later.
    if (!missed && handled.any((t) => t.isDemoFeedback) && l.demoStatus == 'feedback_due') {
      l.demoStatus = 'feedback_done';
      l.demoDate = null;
    }
    if (!missed) {
      for (final t
          in tx
              .openTasksOf(leadId)
              .where((t) => t.type == 'reply_check' || t.type == 'whatsapp_reply' || (t.type == 'text' && t.template == 'tried_calling'))) {
        done(t, 'spoke');
      }
      if (l.status == 'no-response') l.status = 'follow-up';
    }
    settleLead(l, spare: keep);
    if (textTomorrow && active(l)) queueTextAfter(leadId, 1);
    if (!active(l) || noAction) return;
    final history = tx.interactionsOf(leadId);
    final last = history.isEmpty ? null : history.last;
    final out = last?.outcome ?? '';
    final dx = last?.data ?? const {};
    final linkSent = dx['paymentStatus'] == 'Payment link sent' || dx['paymentLinkSent'] == 'Yes';
    if (missed) queueTemplateText(leadId, today, 'tried_calling');
    if (RegExp(r'^will let (me|you) know', caseSensitive: false).hasMatch(out)) queueTextAfter(leadId, 2);
    if (RegExp(r'wants to pay', caseSensitive: false).hasMatch(out) && l.status != 'paid' && !linkSent) {
      queueTemplateText(leadId, today, 'payment');
    }
    if (tx.openTasksOf(leadId).isEmpty) schedule(leadId, add(2), null);
  }

  void setLeadStatus(String leadId, String status) {
    final l = tx.lead(leadId);
    l.status = status;
    if (status == 'demo') {
      if (l.demoStatus != 'active' && l.demoStatus != 'feedback_due') l.demoStatus = 'active';
    } else if (l.demoStatus == 'active' || l.demoStatus == 'feedback_due') {
      l.demoStatus = null;
    }
    settleLead(l);
    if (status == 'no-response' && tx.openTasksOf(leadId).isEmpty) queueReengage(leadId);
  }

  // ======================================================================= tasks

  /// Sending a text logs it and schedules a reply check two days later.
  String completeTask(String taskId, {String? message, String? template, String? note}) {
    final t = tx.task(taskId);
    if (t.isDone) return 'Already done.';
    final l = tx.hasLead(t.leadId) ? tx.lead(t.leadId!) : null;
    if (note != null) t.note = _blank(note);
    if (template != null && template.isNotEmpty) t.template = template;
    if (message != null) t.ai = {...?t.ai, 'exact_message': message};
    if (t.type == 'text' && l != null && t.meta['text_logged'] != true) {
      final msg = taskMessage(t, l, ctx.org.templates);
      tx.addInteraction(_interaction(l, 'text_sent', msg, data: {'template': t.template ?? '', 'attempt': t.attempt}));
      t.meta = {...t.meta, 'text_logged': true, 'sent_message': msg};
      if (t.template != 'demo_reminder' && (active(l) || t.isReengage)) {
        for (final x in tx.openTasksOf(l.id).where((x) => x.type == 'reply_check')) {
          done(x, 'superseded');
        }
        tx.addTask(
          _task(
            l,
            type: 'reply_check',
            title: 'Did ${l.name} reply?',
            due: add(2),
            attempt: t.attempt,
            reengage: t.isReengage,
            meta: {'sent_on': today, 'sent_message': msg},
          ),
        );
      }
    }
    done(t, t.type == 'text' ? 'sent' : 'completed');
    if (t.type == 'deliver_demo' && l != null) {
      l.demoStatus = 'feedback_due';
      tx.addTask(
        _task(
          l,
          type: 'call',
          title: 'Demo feedback call with ${l.name}',
          note: 'Ask for feedback on the demo and agree the next step.',
          due: add(1),
          demoFeedback: true,
        ),
      );
    }
    if (t.type == 'deliver_demo') return 'Demo delivered. Feedback call scheduled for tomorrow.';
    if (t.type == 'text') {
      return t.template == 'demo_reminder' ? 'Reminder marked sent.' : 'Text logged. Reply check added for 2 days from now.';
    }
    return 'Task completed.';
  }

  /// No reply → nudge (up to 3 texts in total), then No response + re-engage later.
  String replyNone(String taskId) {
    final t = tx.task(taskId);
    final l = tx.lead(t.leadId!);
    final n = t.attempt;
    done(t, 'no-reply');
    if (t.isReengage) return 'No reply. ${l.name} stays ${statusLabel(l.status)}.';
    if (n < 3) {
      final added = queueTemplateText(l.id, add(1), 'nudge', attempt: n + 1);
      if (added != null) return 'Nudge text ${n + 1} of 3 added for tomorrow.';
      return active(l) ? 'A nudge text is already scheduled for tomorrow.' : '${l.name} is closed, so no nudge was added.';
    }
    setLeadStatus(l.id, 'no-response');
    return 'No reply after 3 texts — ${l.name} marked No response.';
  }

  void skipTask(String id) => done(tx.task(id), 'skipped');

  void deleteTask(String id) => tx.deleteTask(id);

  void reschedule(String id, String date, String? time, String? reason) {
    if (date.compareTo(today) < 0) throw UserError('Choose today or a future date.');
    final t = tx.task(id);
    t.dueDate = date;
    t.dueTime = _blank(time);
    if (_blank(reason) != null) t.meta = {...t.meta, 'reschedule_reason': reason!.trim()};
    if (t.type == 'call' && tx.hasLead(t.leadId)) {
      final l = tx.lead(t.leadId!);
      l.nextActionDate = date;
      l.nextActionTime = _blank(time);
    }
  }

  void saveTaskNote(String id, String note) => tx.task(id).note = _blank(note);

  void addPersonalTodo(String title, String date, String? note) {
    if (title.trim().isEmpty) throw UserError('Say what the to-do is.');
    tx.addTask(_task(null, type: 'general', title: title.trim(), due: date, note: note));
  }

  // ======================================================================= calls & messages

  /// Follow-up call form (lmSaveFollow).
  void saveFollowUp(String leadId, Map<String, dynamic> d, {bool textTomorrow = false}) {
    final l = tx.lead(leadId);
    final o = _s(d, 'outcome');
    String callback = '', time = '';
    if (d['retry'] == 'Choose a date' && d['connected'] == 'No' && _s(d, 'retryDate').isEmpty) {
      throw UserError('Please choose the retry date.');
    }
    if (d['speakNext'] == 'Choose a date' && d['spokeToDoctor'] == 'No' && d['connected'] == 'Yes' && _s(d, 'callbackDate').isEmpty) {
      throw UserError('Please choose the callback date.');
    }
    if (o == 'Asked to call later' && const ['Specific date', 'Next month'].contains(d['when']) && _s(d, 'callbackDate').isEmpty) {
      throw UserError('Please choose the callback date.');
    }
    if (d['connected'] == 'No') {
      if (d['retry'] == 'Retry tomorrow') callback = add(1);
      if (d['retry'] == 'Retry in one week') callback = add(7);
      if (d['retry'] == 'Choose a date') {
        callback = _s(d, 'retryDate');
        time = _s(d, 'retryTime');
      }
    } else if (d['spokeToDoctor'] == 'No') {
      if (d['speakNext'] == 'Call in one week') callback = add(7);
      if (d['speakNext'] == 'Choose a date') {
        callback = _s(d, 'callbackDate');
        time = _s(d, 'callbackTime');
      }
    } else {
      if (o == 'Will let you know' && d['futureContact'] == 'Yes') callback = _s(d, 'callbackDate');
      if (o == 'Asked to call later') {
        if (d['when'] == 'In one week') {
          callback = add(7);
        } else if (const ['Specific date', 'Next month'].contains(d['when'])) {
          callback = _s(d, 'callbackDate');
          time = _s(d, 'callbackTime');
        } else if (d['noDateAction'] == 'Occasional follow-up list') {
          callback = add(30);
        }
      }
    }
    final demoDate = o == 'Wants a demo' ? _blank(d['demoDate']?.toString()) : null;
    final demoTime = _blank(d['demoTime']?.toString());
    final nextDate = callback.isNotEmpty ? callback : demoDate;
    final nextTime = callback.isNotEmpty ? time : demoTime;
    tx.addInteraction(
      _interaction(
        l,
        'follow_up_call',
        [_s(d, 'notes'), _s(d, 'reason'), _s(d, 'otherOutcome'), o].firstWhere((x) => x.isNotEmpty, orElse: () => o),
        outcome: o,
        data: d,
        nextDate: nextDate,
        nextTime: nextTime,
      ),
    );
    if ((d['connected'] == 'Yes' && d['spokeToDoctor'] == 'Yes') || (callback.isNotEmpty && l.status != 'do-not-call')) {
      reopenAfterTalk(l, o);
    }
    if (o == 'Wants a demo') {
      l.status = 'demo';
      l.demoStatus = 'active';
    } else if (o == 'Wants to pay' && d['paymentStatus'] == 'Paid') {
      l.status = 'paid';
      closeSalesTasks(leadId);
    } else if (o == 'Not interested') {
      l.status = 'not-interested';
    } else if (o == "Can't afford") {
      l.status = 'cant-afford';
    } else if (o == 'Do not contact') {
      l.status = 'do-not-call';
      closeSalesTasks(leadId);
    }
    if (callback.isNotEmpty) schedule(leadId, callback, time);
    if (demoDate != null) scheduleDemo(leadId, demoDate, demoTime, _s(d, 'product'));
    final noAction =
        (d['connected'] == 'No' && d['retry'] == 'No action') ||
        (d['connected'] == 'Yes' && d['spokeToDoctor'] == 'No' && d['speakNext'] == 'No action') ||
        (o == 'Will let you know' && d['futureContact'] == 'No') ||
        (o == 'Asked to call later' && d['when'] == 'Did not give a date' && d['noDateAction'] == 'No action') ||
        o == 'Invalid number';
    afterCall(
      leadId,
      noAction: noAction,
      missed: d['connected'] == 'No' && const ['No answer', 'Busy', 'Switched off / unreachable'].contains(o),
      textTomorrow: textTomorrow,
    );
  }

  /// Cold-call guide (ccSave).
  void saveColdCall(String leadId, Map<String, dynamic> s, {bool textTomorrow = false}) {
    final l = tx.lead(leadId);
    final later = s['good'] == 'No' || s['outcome'] == 'Asked to call later';
    if (later && s['callbackChoice'] == 'Specific date and time' && _s(s, 'callbackDate').isEmpty) {
      throw UserError('Please record the callback date.');
    }
    var callback = '';
    if (later) {
      switch (s['callbackChoice']) {
        case 'Specific date and time':
          callback = _s(s, 'callbackDate');
        case 'In one week':
          callback = add(7);
        case 'Next month':
          callback = addMonths(today, 1);
      }
    }
    final outcome = s['good'] == 'No' ? 'Asked to call later' : _s(s, 'outcome');
    final data = {...s, 'callbackDate': callback};
    l.location = _blank(s['location']?.toString()) ?? l.location;
    l.specialty = _blank(s['specialty']?.toString()) ?? l.specialty;
    tx.addInteraction(
      _interaction(
        l,
        'cold_call',
        [_s(s, 'notes'), _s(s, 'reason'), outcome].firstWhere((x) => x.isNotEmpty, orElse: () => 'Cold call recorded'),
        outcome: outcome,
        data: data,
        nextDate: callback,
        nextTime: _s(s, 'callbackTime'),
      ),
    );
    reopenAfterTalk(l, outcome);
    if (outcome == 'Wants a demo') {
      l.status = 'demo';
      l.demoStatus = 'active';
    } else if (outcome == 'Wants to pay' && s['paymentStatus'] == 'Paid') {
      l.status = 'paid';
      closeSalesTasks(leadId);
    } else if (outcome == 'Not interested') {
      l.status = 'not-interested';
    } else if (outcome == 'Do not contact') {
      l.status = 'do-not-call';
      closeSalesTasks(leadId);
    }
    if (callback.isNotEmpty) schedule(leadId, callback, _s(s, 'callbackTime'));
    final demoDate = outcome == 'Wants a demo' ? _blank(s['demoDate']?.toString()) : null;
    if (demoDate != null) scheduleDemo(leadId, demoDate, _blank(s['demoTime']?.toString()), _s(s, 'product'));
    afterCall(leadId, textTomorrow: textTomorrow);
  }

  /// Booked-call guide (lmBooked → record()).
  void saveBookedCall(String leadId, Map<String, dynamic> s, {required String greetName, bool textTomorrow = false}) {
    final l = tx.lead(leadId);
    final outcome = s['available'] == 'No' ? 'Asked to call later' : _s(s, 'outcome');
    ({String date, String time})? cb;
    if (outcome == 'Asked to call later' && s['callbackWhen'] != 'No date given') {
      final time = _s(s, 'callbackTime');
      if (time.isEmpty) throw UserError('Please record the time.');
      final date = switch (s['callbackWhen']) {
        'Today' => today,
        'Tomorrow' => add(1),
        _ => _s(s, 'callbackDate'),
      };
      if (date.isEmpty) throw UserError('Please record the date.');
      cb = (date: date, time: time);
    }
    final setup = s['setup'], content = s['content'], planning = s['planning'];
    final product = setup == 'Yes'
        ? (content == 'Yes' ? 'Online OPD' : 'Clinic webpage / booking')
        : (content == 'Yes'
              ? 'Online OPD'
              : planning == 'Yes'
              ? 'ContentMate'
              : 'Online OPD');
    final data = {
      ...s,
      'doctorName': l.isNamed ? l.name.replaceFirst(RegExp(r'^Dr\.?\s*', caseSensitive: false), '') : '-',
      'product': product,
      'callback': cb == null ? null : {'date': cb.date, 'time': cb.time},
    };
    l.specialty = _blank(s['specialty']?.toString()) ?? l.specialty;
    l.location = _blank(s['city']?.toString()) ?? l.location;
    if (_s(s, 'duration').isNotEmpty || _s(s, 'followers').isNotEmpty) {
      l.profile = {...l.profile, 'duration': _s(s, 'duration'), 'followers': _s(s, 'followers')};
    }
    void setInterest(String p, Map<String, dynamic> patch) {
      final cur = Map<String, dynamic>.from((l.productInterests[p] as Map?) ?? {});
      l.productInterests = {
        ...l.productInterests,
        p: {...cur, ...patch, 'updatedAt': DateTime.now().toUtc().toIso8601String()},
      };
    }

    if (planning == 'Yes') setInterest('ContentMate', {'status': 'prospect', 'linkShared': s['contentMateLinkShared'] == true});
    if (setup == 'Yes' && content == 'No') {
      setInterest('Clinic webpage / booking', {'status': outcome == 'Not interested' ? 'not interested' : 'interested'});
    }
    if (product == 'Online OPD') {
      setInterest('Online OPD', {
        'status': switch (outcome) {
          'Not interested' => 'not interested',
          'Wants to pay / proceed' => 'payment pending',
          'Wants a demo' => 'demo',
          '' => 'discussed',
          _ => outcome,
        },
      });
    }
    if (outcome == 'Wants to pay / proceed') setInterest(product, {'paymentStatus': s['paymentStatus']});
    if (outcome == 'Wants a demo') setInterest(product, {'demoStatus': s['demoStatus'], 'demoDetails': s['demoDetails']});
    reopenAfterTalk(l, outcome);
    if (outcome == 'Do not contact') {
      l.status = 'do-not-call';
      closeSalesTasks(leadId);
    } else if (outcome == 'Wants a demo') {
      l.status = 'demo';
      l.demoStatus = 'active';
    } else if (outcome == 'Wants to pay / proceed' && s['paymentStatus'] == 'Paid') {
      l.status = 'paid';
      closeSalesTasks(leadId);
    } else if (outcome == 'Not interested') {
      l.status = 'not-interested';
    }
    if (cb != null) {
      final task = schedule(leadId, cb.date, cb.time);
      final when = cb.date == today
          ? 'today'
          : cb.date == add(1)
          ? 'tomorrow'
          : cb.date;
      task.title = 'Call $greetName $when at ${cb.time}';
    }
    tx.addInteraction(
      _interaction(
        l,
        'booked_call',
        [_s(s, 'notes'), _s(s, 'reason'), _s(s, 'otherOutcome'), outcome].firstWhere((x) => x.isNotEmpty, orElse: () => 'Booked call recorded'),
        outcome: outcome,
        data: data,
        nextDate: cb?.date,
        nextTime: cb?.time,
      ),
    );
    final demoDate = outcome == 'Wants a demo' ? _blank(s['demoDate']?.toString()) : null;
    if (demoDate != null) scheduleDemo(leadId, demoDate, _blank(s['demoTime']?.toString()), product);
    // Not a fit yet (no online presence): skip the 2-day call and check back after the re-engage delay.
    final parked = outcome == 'ContentMate suggested' || outcome == 'Not making content';
    afterCall(leadId, noAction: parked, textTomorrow: textTomorrow);
    if (parked && active(l)) {
      final days = ctx.org.reengageDays > 0 ? ctx.org.reengageDays : 90;
      queueTemplateText(leadId, add(days), 'reengage', vars: {'product': 'Online OPD'});
    }
  }

  /// Log a WhatsApp/SMS/Instagram/email conversation with an outcome.
  void saveConversation(String leadId, Map<String, dynamic> d) {
    final l = tx.lead(leadId);
    final o = _s(d, 'outcome');
    if (_s(d, 'summary').isEmpty) throw UserError('Note what was said.');
    if (o == 'Not interested' && _s(d, 'reason').isEmpty) throw UserError('Please record why they are not interested.');
    if (o == 'Follow up later' && (_s(d, 'followDate').isEmpty || _s(d, 'followDate').compareTo(today) < 0)) {
      throw UserError('Choose today or a future date.');
    }
    final s0 = l.status;
    tx.addInteraction(_interaction(l, 'message', _s(d, 'summary'), outcome: o, data: d));
    for (final t
        in tx
            .openTasksOf(leadId)
            .where(
              (t) =>
                  t.type == 'reply_check' ||
                  t.type == 'whatsapp_reply' ||
                  (t.type == 'text' && t.dueDate.compareTo(today) <= 0 && !const ['payment', 'demo_reminder', 'renewal'].contains(t.template)),
            )) {
      done(t, 'replied');
    }
    if (const ['no-response', 'not-interested', 'cant-afford', 'do-not-call'].contains(s0) && !const ['Not interested', 'Do not contact'].contains(o)) {
      l.status = 'follow-up';
    }
    if (o == 'Wants a demo') {
      l.status = 'demo';
      l.demoStatus = 'active';
      final dd = _blank(d['demoDate']?.toString());
      if (dd != null) scheduleDemo(leadId, dd, _blank(d['demoTime']?.toString()), l.interest ?? '');
    } else if (o == 'Wants to pay' && d['paymentStatus'] == 'Paid') {
      l.status = 'paid';
    } else if (o == 'Not interested') {
      l.status = 'not-interested';
    } else if (o == 'Do not contact') {
      l.status = 'do-not-call';
    } else if (o == 'Follow up later') {
      if (d['followVia'] == 'Call') {
        schedule(leadId, _s(d, 'followDate'), null);
      } else {
        queueTemplateText(leadId, _s(d, 'followDate'), 'checkin');
      }
    }
    tx.scheduledId = null;
    settleLead(l);
    if (active(l)) {
      if (o == 'Will let me know') queueTextAfter(leadId, 2);
      if (o == 'Wants to pay' && d['paymentStatus'] != 'Paid') queueTemplateText(leadId, today, 'payment');
      if (tx.openTasksOf(leadId).isEmpty) queueTextAfter(leadId, 2);
    }
  }

  /// "Interaction saved" review: edit the notes of the interaction just recorded.
  void editInteractionSummary(String leadId, String interactionId, String summary) {
    tx.editInteraction(leadId, interactionId).summary = summary.trim();
  }

  String textTomorrow(String leadId) {
    final l = tx.lead(leadId);
    if (queueTextAfter(leadId, 1)) return 'Check-in text added for tomorrow.';
    return active(l) ? 'A check-in text is already scheduled for tomorrow.' : 'This lead is closed, so no text was added.';
  }

  // ======================================================================= leads

  /// Edit contact details; task titles follow a rename.
  void editLead(String leadId, {required String name, String? phone, String? instagram, String? email, String? interest, String? memory}) {
    final l = tx.lead(leadId);
    final old = l.name;
    l.name = name.trim().isEmpty ? 'Unnamed lead' : name.trim();
    l.phone = normalizePhone(phone, countryCode: ctx.org.countryCode);
    l.instagram = normalizeInstagram(instagram);
    l.email = _blank(email)?.toLowerCase();
    l.interest = _blank(interest);
    l.memory = _blank(memory);
    if (old != l.name) {
      for (final t in tx.openTasksOf(leadId)) {
        t.title = t.title.split(old).join(l.name);
      }
    }
  }

  void setPhone(String leadId, String phone) => tx.lead(leadId).phone = normalizePhone(phone, countryCode: ctx.org.countryCode);

  /// Reassign a lead and its open tasks.
  void assign(String leadId, String memberId) {
    final l = tx.lead(leadId);
    l.assignedTo = memberId;
    for (final t in tx.openTasksOf(leadId)) {
      t.userId = memberId;
    }
  }

  void deleteLead(String leadId) => tx.deleteLead(leadId);

  // ======================================================================= demos & clients

  void setDemoStage(String leadId, String stage) {
    final l = tx.lead(leadId);
    l.demoStage = stage;
    if (l.status != 'demo') l.status = 'demo';
    if (l.demoStatus != 'active' && l.demoStatus != 'feedback_due') l.demoStatus = 'active';
    settleLead(l);
  }

  void updateDemoDate(String leadId, String? date) {
    final l = tx.lead(leadId);
    l.demoDate = _blank(date);
    l.demoStatus = 'active';
    if (l.status != 'demo') l.status = 'demo';
    settleLead(l);
    syncDemoFeedback(only: leadId);
  }

  void demoNotInterested(String leadId) {
    final l = tx.lead(leadId);
    l.status = 'not-interested';
    l.demoStatus = 'not-interested';
    l.demoDate = null;
    settleLead(l);
  }

  static bool isDemoLead(Lead l) => l.status == 'demo' || ((l.demoStatus == 'active' || l.demoStatus == 'feedback_due') && isOpenStatus(l.status));

  /// When a demo's feedback date arrives, a feedback call appears on Today.
  /// The task id is derived from (lead, date) so two devices never create two.
  void syncDemoFeedback({String? only}) {
    final ids = only != null ? [only] : tx.base.leads.keys.toList();
    for (final id in ids) {
      if (!tx.hasLead(id)) continue;
      final base = tx.base.leads[id];
      if (base != null && !(isDemoLead(base) && base.demoStatus == 'active' && base.demoDate != null)) {
        if (only == null) continue;
      }
      final l = tx.lead(id);
      if (!isDemoLead(l) || l.demoStatus != 'active' || l.demoDate == null || l.demoDate!.compareTo(today) > 0) continue;
      if (!tx.openTasksOf(id).any((t) => t.isDemoFeedback)) {
        tx.addTask(
          _task(
            l,
            id: _uuid.v5(Namespace.url.value, 'leadmate:demo-feedback:$id:${l.demoDate}'),
            type: 'call',
            title: 'Demo feedback call with ${l.name}',
            note: 'Ask what they thought of the demo and record the next step.',
            due: l.demoDate!,
            demoFeedback: true,
          ),
          ignoreConflict: true,
        );
      }
      l.demoStatus = 'feedback_due';
    }
  }

  /// Billing: one-time + monthly payments; recalculates the renewal reminder.
  String payClient(String leadId, {required num oneTime, required num monthly, required String services, required int monthsPaid, required int planMonths}) {
    final l = tx.lead(leadId);
    if (monthsPaid > planMonths) throw UserError('Payments received cannot exceed the plan length.');
    if (services.trim().isEmpty) throw UserError('Note the services they opted for.');
    final wasClient = l.status == 'paid' && l.isClient;
    for (final t in tx.openTasksOf(leadId).where((t) => t.isRenewal || !wasClient)) {
      done(t, 'paid');
    }
    final remaining = planMonths - monthsPaid < 0 ? 0 : planMonths - monthsPaid;
    l
      ..isClient = true
      ..status = 'paid'
      ..oneTimeAmount = oneTime
      ..monthlyAmount = monthly
      ..monthsPaid = monthsPaid
      ..planMonths = planMonths
      ..services = services.trim()
      ..demoStatus = 'paid'
      ..demoDate = null;
    tx.addTask(
      _task(
        l,
        type: 'general',
        title: 'Renew ${l.name}',
        note: remaining > 0 ? 'Client plan is due for renewal.' : 'Client plan has ended. Discuss renewal.',
        due: remaining > 0 ? addMonths(today, remaining) : add(1),
        renewal: true,
      ),
    );
    return wasClient ? 'Billing saved.' : '${l.name} moved to Clients.';
  }

  /// Profile → "Schedule a call or text".
  Task scheduleFollowUp(String leadId, {required bool call, String? template, required String date, String? time, String? note}) {
    final l = tx.lead(leadId);
    if (!active(l)) throw UserError('Move this lead to an open status first.');
    if (date.compareTo(today) < 0) throw UserError('Choose today or a future date.');
    if (call) {
      final t = schedule(leadId, date, time);
      tx.scheduledId = null;
      t.title = 'Call ${l.name}';
      if (_blank(note) != null) t.note = note!.trim();
      return t;
    }
    final k = template ?? 'checkin';
    final t = _task(l, type: 'text', title: 'Text ${l.name}', due: date, time: time, note: _blank(note) ?? templateLabels[k], template: k);
    tx.addTask(t);
    return t;
  }

  /// A renewal reminder text for a client (reuses an open one).
  String renewalText(String leadId) {
    final existing = tx.openTasksOf(leadId).where((t) => t.type == 'text' && t.template == 'renewal');
    if (existing.isNotEmpty) return existing.first.id;
    final l = tx.lead(leadId);
    final t = _task(l, type: 'text', title: 'Text ${l.name}', due: today, note: templateLabels['renewal'], template: 'renewal', renewal: true);
    tx.addTask(t);
    return t.id;
  }

  /// Apply reviewed AI guidance to today's tasks.
  int applyAiGuidance(List<Map<String, dynamic>> changes) {
    var n = 0;
    for (final x in changes) {
      final t = tx.maybeTask(x['task_id'].toString());
      if (t == null || t.isDone || !tx.hasLead(t.leadId)) continue;
      final l = tx.lead(t.leadId!);
      t.ai = {
        'exact_message': (x['exact_message'] ?? '').toString(),
        'pre_call_brief': (x['pre_call_brief'] ?? '').toString(),
        'call_goal': (x['call_goal'] ?? '').toString(),
        'next_best_action': (x['next_best_action'] ?? '').toString(),
      };
      final ch = x['recommended_channel'].toString();
      if (t.type != ch) {
        t.type = ch;
        t.title = '${ch == 'text' ? 'Text' : 'Call'} ${l.name}';
        t.meta = {...t.meta, 'text_logged': false};
      }
      n++;
    }
    for (final t in tx.allOpenTasks().where((t) => t.type == 'ai_review' && t.dueDate.compareTo(today) <= 0)) {
      done(t, 'ai-applied');
    }
    return n;
  }
}
