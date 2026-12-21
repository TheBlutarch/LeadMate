import 'package:flutter_test/flutter_test.dart';
import 'package:leadmate/src/data/memory_repository.dart';
import 'package:leadmate/src/domain/ai_brief.dart';
import 'package:leadmate/src/domain/db.dart';
import 'package:leadmate/src/domain/engine.dart';
import 'package:leadmate/src/domain/tx.dart';
import 'package:leadmate/src/domain/wa_values.dart';
import 'package:leadmate/src/models.dart';
import 'package:leadmate/src/state/workspace.dart';
import 'package:leadmate/src/util/contact.dart';
import 'package:leadmate/src/util/dates.dart';

const today = '2026-12-15';
final org = Org(id: 'org', name: 'Test org', settings: {'countryCode': '91', 'reengageDays': 90});
final me = Member(id: 'me', organizationId: 'org', email: 'me@x.test', fullName: 'Asha Verma', role: 'admin');

Db freshDb() {
  final db = Db();
  db.putLead(Lead(id: 'L1', organizationId: 'org', assignedTo: 'me', createdBy: 'me', name: 'Dr. Test', phone: '+919800000001'));
  db.putTask(Task(id: 'T1', organizationId: 'org', userId: 'me', leadId: 'L1', type: 'call', title: 'Call Dr. Test', dueDate: today));
  return db;
}

/// Runs an action like the workspace does and commits it to [db].
(Tx, List<Op>) act(Db db, void Function(Engine e) f, {String day = today}) {
  final tx = Tx(db);
  f(Engine(tx, EngineCtx(me: 'me', today: day, org: org, members: {'me': me})));
  final ops = tx.ops();
  tx.applyTo(db, {});
  return (tx, ops);
}

List<Task> open(Db db, [String lead = 'L1']) => db.openTasksOf(lead).toList()..sort((a, b) => a.sortKey.compareTo(b.sortKey));

void main() {
  group('calls', () {
    test('cold call "will let me know" → logged, due call closed, check-in text in 2 days', () {
      final db = freshDb();
      final (_, ops) = act(
        db,
        (e) => e.saveColdCall('L1', {'good': 'Yes', 'interested': 'Yes', 'location': 'Pune', 'specialty': 'Derma', 'outcome': 'Will let me know.'}),
      );
      expect(db.interactionsOf('L1').single.kind, 'cold_call');
      expect(db.leads['L1']!.location, 'Pune');
      final tasks = open(db);
      expect(tasks.map((t) => (t.type, t.template, t.dueDate)), [('text', 'checkin', '2026-12-17')]);
      expect(db.tasks.containsKey('T1'), isFalse, reason: 'the due call was handled');
      // one atomic changeset: lead update, interaction insert, new task, closed task
      expect(ops.map((o) => '${o.op} ${o.table}').toSet(), {'update leads', 'insert interactions', 'insert tasks', 'update tasks'});
      final leadUpdate = ops.firstWhere((o) => o.table == 'leads');
      expect(leadUpdate.row!.keys.toSet(), {'location', 'specialty'}, reason: 'only changed columns are sent');
    });

    test('missed follow-up call → "tried calling" text today + callback tomorrow, new → follow-up', () {
      final db = freshDb();
      act(db, (e) => e.saveFollowUp('L1', {'connected': 'No', 'outcome': 'No answer', 'retry': 'Retry tomorrow'}));
      final tasks = open(db);
      expect(tasks.map((t) => (t.type, t.template, t.dueDate)), [('text', 'tried_calling', today), ('call', null, '2026-12-16')]);
      expect(db.leads['L1']!.status, 'follow-up');
      expect(db.leads['L1']!.nextActionDate, '2026-12-16');
    });

    test('one open call per lead: a new callback replaces the old one', () {
      final db = freshDb();
      act(db, (e) => e.scheduleFollowUp('L1', call: true, date: '2026-12-20'));
      expect(open(db).where((t) => t.type == 'call').map((t) => t.dueDate), ['2026-12-20']);
    });

    test('not interested → closed, tasks closed, re-engage text after 90 days', () {
      final db = freshDb();
      act(db, (e) => e.saveFollowUp('L1', {'connected': 'Yes', 'spokeToDoctor': 'Yes', 'outcome': 'Not interested', 'reason': 'Budget'}));
      expect(db.leads['L1']!.status, 'not-interested');
      final tasks = open(db);
      expect(tasks.single.isReengage, isTrue);
      expect(tasks.single.dueDate, addDays(today, 90));
    });

    test('do not contact → no re-engage', () {
      final db = freshDb();
      act(db, (e) => e.saveColdCall('L1', {'good': 'Yes', 'outcome': 'Do not contact'}));
      expect(db.leads['L1']!.status, 'do-not-call');
      expect(open(db), isEmpty);
    });

    test('booked call → specific callback is titled for the doctor', () {
      final db = freshDb();
      act(db, (e) => e.saveBookedCall('L1', {'available': 'No', 'callbackWhen': 'Tomorrow', 'callbackTime': '17:00'}, greetName: 'Dr. Test'));
      final call = open(db).singleWhere((t) => t.type == 'call');
      expect(call.title, 'Call Dr. Test tomorrow at 17:00');
      expect(call.dueTime, '17:00');
    });

    test('booked call without a callback time is rejected and nothing changes', () {
      final db = freshDb();
      expect(() => act(db, (e) => e.saveBookedCall('L1', {'available': 'No', 'callbackWhen': 'Today'}, greetName: 'Dr. Test')), throwsA(isA<UserError>()));
      expect(db.interactionsOf('L1'), isEmpty);
    });

    test('booked call → ContentMate suggested parks the lead: no 2-day call, check back in 90 days', () {
      final db = freshDb();
      act(
        db,
        (e) => e.saveBookedCall('L1', {
          'available': 'Yes',
          'setup': 'No',
          'content': 'No',
          'planning': 'Yes',
          'outcome': 'ContentMate suggested',
        }, greetName: 'Dr. Test'),
      );
      final tasks = open(db);
      expect(tasks.map((t) => (t.type, t.template, t.dueDate)), [('text', 'reengage', addDays(today, 90))]);
      expect(db.leads['L1']!.productInterests['ContentMate']['status'], 'prospect');
    });

    test('wants to pay (not paid yet) → payment text today', () {
      final db = freshDb();
      act(db, (e) => e.saveFollowUp('L1', {'connected': 'Yes', 'spokeToDoctor': 'Yes', 'outcome': 'Wants to pay', 'paymentStatus': 'Pending'}));
      expect(open(db).any((t) => t.template == 'payment' && t.dueDate == today), isTrue);
    });
  });

  group('texting', () {
    test('sent text → logged + reply check; 3 unanswered texts → No response + re-engage', () {
      final db = freshDb();
      act(db, (e) => e.skipTask('T1')); // texting only: no call pending
      act(db, (e) => e.queueTemplateText('L1', today, 'checkin'));
      var text = open(db).firstWhere((t) => t.type == 'text');
      act(db, (e) => e.completeTask(text.id, message: 'Hello!'));
      expect(db.interactionsOf('L1').last.kind, 'text_sent');
      expect(db.interactionsOf('L1').last.summary, 'Hello!');
      var check = open(db).firstWhere((t) => t.type == 'reply_check');
      expect(check.dueDate, addDays(today, 2));
      for (var n = 1; n <= 3; n++) {
        act(db, (e) => e.replyNone(check.id));
        if (n < 3) {
          final nudge = open(db).firstWhere((t) => t.template == 'nudge');
          expect(nudge.attempt, n + 1);
          act(db, (e) => e.completeTask(nudge.id));
          check = open(db).firstWhere((t) => t.type == 'reply_check');
        }
      }
      expect(db.leads['L1']!.status, 'no-response');
      expect(open(db).where((t) => t.isReengage), hasLength(1));
    });

    test('logged conversation closes reply checks and reopens a closed lead', () {
      final db = freshDb();
      db.leads['L1']!.status = 'no-response';
      act(db, (e) => e.saveConversation('L1', {'channel': 'WhatsApp', 'summary': 'Asked for pricing', 'outcome': 'Will let me know'}));
      expect(db.leads['L1']!.status, 'follow-up');
      expect(open(db).any((t) => t.type == 'text' && t.dueDate == addDays(today, 2)), isTrue);
    });
  });

  group('demos & clients', () {
    test('delivering a demo schedules a feedback call tomorrow', () {
      final db = freshDb();
      act(db, (e) => e.scheduleDemo('L1', '2026-12-18', '15:00', 'Online OPD'));
      final remind = open(db).firstWhere((t) => t.template == 'demo_reminder');
      expect(remind.dueDate, '2026-12-17');
      final demo = open(db).firstWhere((t) => t.type == 'deliver_demo');
      act(db, (e) => e.completeTask(demo.id), day: '2026-12-18');
      expect(db.leads['L1']!.demoStatus, 'feedback_due');
      expect(open(db).any((t) => t.isDemoFeedback && t.dueDate == '2026-12-19'), isTrue);
    });

    test('feedback date reached → one feedback call with a stable id', () {
      final db = freshDb();
      db.leads['L1']!
        ..status = 'demo'
        ..demoStatus = 'active'
        ..demoDate = today;
      final (_, ops) = act(db, (e) => e.syncDemoFeedback());
      final insert = ops.firstWhere((o) => o.table == 'tasks');
      expect(insert.ignoreConflict, isTrue);
      final (_, again) = act(db, (e) => e.syncDemoFeedback());
      expect(again, isEmpty);
      final db2 = freshDb();
      db2.leads['L1']!
        ..status = 'demo'
        ..demoStatus = 'active'
        ..demoDate = today;
      final (_, ops2) = act(db2, (e) => e.syncDemoFeedback());
      expect(ops2.firstWhere((o) => o.table == 'tasks').id, insert.id, reason: 'another device computes the same id');
    });

    test('billing → paying client, sales tasks closed, renewal when the plan ends', () {
      final db = freshDb();
      act(db, (e) => e.payClient('L1', oneTime: 15000, monthly: 2500, services: 'Online OPD', monthsPaid: 1, planMonths: 12));
      final l = db.leads['L1']!;
      expect((l.status, l.isClient, l.monthlyAmount), ('paid', true, 2500));
      expect(open(db).single.isRenewal, isTrue);
      expect(open(db).single.dueDate, addMonths(today, 11));
    });
  });

  group('transactions', () {
    test('a draft lead is inserted together with its first interaction', () {
      final db = freshDb();
      final drafts = {'D1': Lead(id: 'D1', organizationId: 'org', assignedTo: 'me', createdBy: 'me', name: 'New Doc', phone: '+919811111111')};
      final tx = Tx(db, drafts: drafts);
      Engine(tx, EngineCtx(me: 'me', today: today, org: org, members: {})).saveConversation('D1', {'channel': 'SMS', 'summary': 'Hi', 'outcome': 'Other'});
      final ops = tx.ops();
      expect('${ops.first.op} ${ops.first.table}', 'insert leads');
      expect(ops[1].table, 'interactions');
      tx.applyTo(db, drafts);
      expect(drafts, isEmpty);
      expect(db.leads['D1'], isNotNull);
    });
  });

  group('helpers', () {
    test('phone normalization matches the database', () {
      expect(normalizePhone('98765 43210'), '+919876543210');
      expect(normalizePhone('098765 43210'), '+919876543210');
      expect(normalizePhone('+1 (415) 555-0100'), '+14155550100');
      expect(normalizePhone('0044 20 7946 0958'), '+442079460958');
      expect(normalizeInstagram('https://instagram.com/abc.clinic/'), '@abc.clinic');
      expect(addMonths('2026-01-31', 1), '2026-02-28');
    });

    test('AI reply parsing tolerates fences and wrappers', () {
      expect(parseAiJson('```json\n[{"task_id":"a","recommended_channel":"text"}]\n```')!.single['task_id'], 'a');
      expect(parseAiJson('Sure! {"tasks":[{"task_id":"b"}]} Hope it helps')!.single['task_id'], 'b');
      expect(parseAiJson('nothing here'), isNull);
    });
  });

  group('workspace', () {
    test('runs actions optimistically and saves one changeset per action', () async {
      final repo = MemoryRepository.demo(today: today);
      final messages = <String>[];
      final ws = Workspace(repo: repo, me: repo.me, toast: messages.add)..devDate = today;
      await ws.load();
      final due = ws.dueTasks(scope: 'mine');
      expect(due, isNotEmpty);
      expect(due.every(ws.isMine), isTrue);
      expect(ws.dueTasks(scope: 'team').length, greaterThan(due.length), reason: 'a teammate has an overdue call');
      final aisha = ws.db.leads.values.firstWhere((l) => l.name == 'Dr. Aisha Mehta');
      final before = repo.applied.length;
      await ws.run((e) => e.setLeadStatus(aisha.id, 'not-interested'), success: 'Moved.');
      expect(repo.applied.length, before + 1);
      expect(ws.db.leads[aisha.id]!.status, 'not-interested');
      expect(repo.db.leads[aisha.id]!.status, 'not-interested');
      expect(messages.last, 'Moved.');
      final rejected = await ws.run((e) {
        e.saveConversation(aisha.id, {'summary': ''});
        return true;
      });
      expect(rejected, isNull);
      expect(messages.last, 'Note what was said.');
      ws.dispose();
    });
  });

  group('whatsapp', () {
    Interaction ix(String kind) => Interaction(id: kind, leadId: 'L1', userId: 'me', organizationId: 'org', kind: kind, summary: '', interactionDate: today);

    test('replies, opt-outs and form submissions are not conversations (D11)', () {
      for (final k in ['form_submission', 'whatsapp_reply', 'whatsapp_opt_out']) {
        expect(ix(k).isConversation, isFalse, reason: k);
      }
      for (final k in ['cold_call', 'booked_call', 'follow_up_call', 'message', 'text_sent']) {
        expect(ix(k).isConversation, isTrue, reason: k);
      }
      expect(ix('whatsapp_reply').isMessage, isFalse, reason: 'a reply is inbound');
    });

    final opd = WaTemplate(
      id: 't',
      name: 'opd_offer',
      language: 'en',
      status: 'APPROVED',
      slots: [
        WaSlot(key: 'teammate_name_auto', component: 'body', kind: 'text', fill: 'auto', autoField: 'teammate_name_auto', param: 'teammate_name_auto'),
        WaSlot(key: 'price', component: 'body', kind: 'text', fill: 'manual', param: 'price'),
        WaSlot(key: 'header.media', component: 'header', kind: 'image', fill: 'manual'),
      ],
      defaults: {'price': '4,999', 'header.media': null},
    );

    test('Advanced editor round-trips manual slots only', () {
      final text = advancedText(opd, {'price': '4,999'});
      expect(text, 'price=4,999\nheader.media=');
      final r = parseAdvanced(opd, 'price = 5,499\nheader.media=https://x.test/a.png');
      expect(r.errors, isEmpty);
      expect(r.values, {'price': '5,499', 'header.media': 'https://x.test/a.png'});
      expect(parseAdvanced(opd, text).values, {'price': '4,999', 'header.media': null}, reason: 'empty = no default');
    });

    test('Advanced editor errors', () {
      expect(parseAdvanced(opd, 'pricee=1\nheader.media=').errors, ['opd_offer has no variable pricee', 'Missing price']);
      expect(parseAdvanced(opd, 'teammate_name_auto=Rahul\nprice=1\nheader.media=').errors, ['teammate_name_auto is filled automatically and has no default']);
      expect(parseAdvanced(opd, 'price=teammate_name_auto\nheader.media=').errors, [autoSuffixError]);
      expect(parseAdvanced(opd, 'price=1\nprice=2\nheader.media=').errors, ['price is listed twice']);
      expect(parseAdvanced(opd, 'just text').errors.first, 'Line 1: write it as name=value');
    });

    test('values for a send: all required, no _auto, media is an https link', () {
      expect(checkValues(opd, {'price': '4,999', 'header.media': 'https://x.test/a.png'}), isEmpty);
      expect(checkValues(opd, {'price': ' ', 'header.media': 'http://x.test/a.png'}), [
        'Enter a value for {{price}}',
        'Header image must be a link starting with https://',
      ]);
      expect(checkValues(opd, {'price': 'x_auto', 'header.media': 'https://x'}), [autoSuffixError]);
      expect(startingValues(opd), {'price': '4,999', 'header.media': ''});
      expect(startingValues(opd, {'price': '3,999', 'gone': 'x'}), {'price': '3,999', 'header.media': ''}, reason: 'typed values win; removed slots dropped');
    });

    test('template status tones', () {
      expect(templateStatus(opd).tone, 'green');
      expect(templateStatus(opd.copyWith(status: 'PAUSED')).tone, 'amber');
      expect(templateStatus(opd.copyWith(status: 'REJECTED')).tone, 'red');
      expect(opd.copyWith(hidden: true).isSendable, isFalse);
    });

    Task reply(String lead) => Task(
      id: 'R1',
      organizationId: 'org',
      userId: 'me',
      leadId: lead,
      type: 'whatsapp_reply',
      title: 'WhatsApp reply from Dr. Test',
      note: 'Yes',
      dueDate: today,
    );

    test('logging the conversation closes the WhatsApp reply task', () {
      final db = freshDb()..putTask(reply('L1'));
      final (_, ops) = act(db, (e) => e.saveConversation('L1', {'summary': 'Answered on WhatsApp', 'outcome': 'Will let me know', 'channel': 'WhatsApp'}));
      expect(open(db).map((t) => t.id), isNot(contains('R1')));
      expect(ops.any((o) => o.table == 'tasks' && o.id == 'R1' && o.row?['closed_reason'] == 'replied'), isTrue);
    });

    test('a call closes the WhatsApp reply task', () {
      final db = freshDb()..putTask(reply('L1'));
      final (_, ops) = act(db, (e) => e.saveColdCall('L1', {'good': 'Yes', 'interested': 'Yes', 'outcome': 'Will let me know.'}));
      expect(open(db).map((t) => t.id), isNot(contains('R1')));
      expect(ops.any((o) => o.table == 'tasks' && o.id == 'R1' && o.row?['closed_reason'] == 'spoke'), isTrue);
    });

    test('a reply from a closed lead still shows on Today', () async {
      final repo = MemoryRepository.demo(today: today);
      final ws = Workspace(repo: repo, me: repo.me)..devDate = today;
      await ws.load();
      final maya = ws.db.leads.values.firstWhere((l) => l.name == 'Maya Wellness');
      expect(maya.status, 'not-interested');
      ws.db.putTask(reply(maya.id)..id = 'R-maya');
      ws.db.putTask(Task(id: 'C-maya', organizationId: 'org', userId: 'u-me', leadId: maya.id, type: 'call', title: 'Call', dueDate: today));
      final due = ws.dueTasks(scope: 'team').map((t) => t.id);
      expect(due, contains('R-maya'));
      expect(due, isNot(contains('C-maya')), reason: 'other tasks of closed leads stay hidden');
      ws.dispose();
    });

    test('members can only select their own leads with a phone', () async {
      final repo = MemoryRepository.demo(today: today);
      final member = repo.members.firstWhere((m) => m.id == 'u-mate');
      final ws = Workspace(repo: repo, me: member)..devDate = today;
      await ws.load();
      String? why(String name) => ws.whyNotSelectable(ws.db.leads.values.firstWhere((l) => l.name == name));
      expect(why('Dr. Kavya Rao'), isNull);
      expect(why('Dr. Aisha Mehta'), 'Assigned to Asha');
      expect(why('Maya Wellness'), 'No phone number');
      ws.startSelecting();
      expect(ws.peopleFilter, 'mine');
      ws.selectAllInView();
      expect(ws.selected.map((id) => ws.lead(id)!.name), ['Dr. Kavya Rao']);
      ws.dispose();
    });

    test('demo campaign: dry run counts, then schedules one message per lead', () async {
      final repo = MemoryRepository.demo(today: today);
      final ids = repo.db.leads.values.where((l) => const ['Dr. Aisha Mehta', 'Dr. Isha Gupta', 'Maya Wellness'].contains(l.name)).map((l) => l.id).toList();
      final draft = CampaignDraft(templateId: 'tpl-opd', values: {'price': '4,999'}, leadIds: ids, name: 'Test');
      final dry = await repo.queueCampaign(draft, dryRun: true);
      expect(dry.willSend, 1);
      expect(dry.skipped, {'no_phone': 1, 'do_not_call': 1, 'missing_value': 0});
      expect(dry.previews.single.text, contains('Asha Verma'));
      final before = repo.waMessages.length;
      final r = await repo.queueCampaign(draft, dryRun: false);
      expect(repo.waMessages.length, before + 1);
      expect(await repo.cancelCampaign(r.campaignId!), 1);
      expect((await repo.campaignStats())[r.campaignId]!.status, 'cancelled');
    });
  });
}
