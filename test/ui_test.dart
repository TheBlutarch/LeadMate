// Visual + interaction checks on demo data.
//   flutter test test/ui_test.dart                    # compare with goldens
//   flutter test test/ui_test.dart --update-goldens   # re-render the screenshots in test/goldens/
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadmate/src/data/memory_repository.dart';
import 'package:leadmate/src/models.dart';
import 'package:leadmate/src/state/workspace.dart';
import 'package:leadmate/src/theme.dart';
import 'package:leadmate/src/ui/home_shell.dart';
import 'package:leadmate/src/ui/sheet.dart';
import 'package:leadmate/src/ui/sheets/profile.dart';
import 'package:leadmate/src/ui/sheets/start.dart';
import 'package:leadmate/src/ui/sheets/task_sheets.dart';
import 'package:leadmate/src/ui/whatsapp/template_sheet.dart';

const today = '2026-12-15';

Future<void> _loadFonts() async {
  final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/home/tanuj/Development/flutter';
  final dir = '$sdk/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File('$dir/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await loader.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

Future<(Workspace, MemoryRepository)> _pump(WidgetTester tester, {Size size = const Size(420, 900)}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repo = MemoryRepository.demo(today: today);
  final ws = Workspace(repo: repo, me: repo.me, toast: showToast)..devDate = today;
  await ws.load();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(fontFamily: 'Roboto'),
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: messengerKey,
      home: WorkspaceScope(workspace: ws, child: const HomeShell()),
    ),
  );
  await tester.pumpAndSettle();
  return (ws, repo);
}

/// Unmount the app and stop the workspace's timers before the test ends.
Future<void> _done(WidgetTester tester, Workspace ws) async {
  await tester.pumpWidget(const SizedBox());
  Sheets.reset();
  ws.dispose();
}

/// Screenshots for visual review, written with `--update-goldens`. Demo data
/// contains "now"-relative times, so normal runs don't compare pixels.
Future<void> _shot(String name) async {
  if (!autoUpdateGoldenFiles) return;
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
}

Future<void> _tab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(of: find.byType(Row).last, matching: find.text(label)).last);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('Today (phone)', (tester) async {
    final (ws, _) = await _pump(tester);
    expect(find.text('Make today count.'), findsOneWidget);
    expect(find.text('Call Dr. Aisha Mehta'), findsOneWidget);
    expect(find.text('Follow up with Dr. Kavya Rao'), findsNothing, reason: 'My work hides a teammate’s call');
    await _shot('today_phone');
    await tester.tap(find.text('Whole team'));
    await tester.pumpAndSettle();
    expect(find.text('Follow up with Dr. Kavya Rao'), findsOneWidget);
    await _done(tester, ws);
  });

  testWidgets('Today (desktop)', (tester) async {
    final (ws, _) = await _pump(tester, size: const Size(1280, 860));
    await _shot('today_desktop');
    await _done(tester, ws);
  });

  testWidgets('People, Demos, Clients, Settings', (tester) async {
    final (ws, _) = await _pump(tester);
    await _tab(tester, 'People');
    expect(find.text('Dr. Aisha Mehta'), findsOneWidget);
    await _shot('people');
    await _tab(tester, 'Demos');
    expect(find.text('Dr. Rohan Kapoor'), findsOneWidget);
    await _shot('demos');
    await _tab(tester, 'Clients');
    expect(find.text('₹17,500'), findsOneWidget, reason: '15000 one-time + 2500 × 1 month');
    await _shot('clients');
    await _tab(tester, 'Settings');
    await tester.pumpAndSettle();
    await _shot('settings');
    await _done(tester, ws);
  });

  testWidgets('Profile of a website-form lead', (tester) async {
    final (ws, _) = await _pump(tester);
    final lead = ws.db.leads.values.firstWhere((l) => l.name == 'Rao Skin Clinic');
    showProfile(ws, lead.id);
    await tester.pumpAndSettle();
    expect(find.textContaining('Automatic WhatsApp welcome'), findsOneWidget);
    expect(find.textContaining('Website form'), findsWidgets);
    await _shot('profile_form_lead');
    await _done(tester, ws);
  });

  testWidgets('Text task → Mark sent logs it and adds a reply check', (tester) async {
    final (ws, repo) = await _pump(tester);
    final text = ws.db.tasks.values.firstWhere((t) => t.type == 'text' && t.dueDate == today);
    openTask(ws, text.id);
    await tester.pumpAndSettle();
    await _shot('text_task');
    await tester.tap(find.text('Mark sent'));
    await tester.pumpAndSettle();
    expect(ws.db.tasks.containsKey(text.id), isFalse);
    expect(ws.openTasksFor(text.leadId!).any((t) => t.type == 'reply_check'), isTrue);
    expect(repo.applied.last.any((o) => o.table == 'interactions'), isTrue);
    await _done(tester, ws);
  });

  testWidgets('Existing contact: choose a cold call instead of a follow-up', (tester) async {
    final (ws, _) = await _pump(tester);
    final aisha = ws.db.leads.values.firstWhere((l) => l.name == 'Dr. Aisha Mehta');
    expect(ws.interactionsOf(aisha.id), isNotEmpty, reason: 'she has history');
    await tester.tap(find.text('Call Dr. Aisha Mehta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start call'));
    await tester.pumpAndSettle();
    expect(find.text('How did you connect?'), findsOneWidget);
    for (final t in ['Follow-up Call', 'Cold Call', 'Booked Call', 'Message conversation']) {
      expect(find.text(t), findsOneWidget);
    }
    await _shot('choose_type_existing');
    await tester.tap(find.text('Cold Call'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Cold call'), findsOneWidget);
    await tester.tap(find.text('No')); // not a good time → callback screen
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save interaction'));
    await tester.pumpAndSettle();
    expect(find.text('Interaction saved'), findsOneWidget);
    expect(ws.interactionsOf(aisha.id).last.kind, 'cold_call');
    await _done(tester, ws);
  });

  testWidgets('Existing contact: Follow-up Call is pre-selected and opens the history review', (tester) async {
    final (ws, _) = await _pump(tester);
    await tester.tap(find.text('Call Dr. Aisha Mehta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start call'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Follow-up call'), findsOneWidget);
    expect(find.text('Start Follow-up Call'), findsOneWidget);
    await _done(tester, ws);
  });

  testWidgets('Record a booked call from Today', (tester) async {
    final (ws, _) = await _pump(tester);
    await tester.ensureVisible(find.text('Call Rao Skin Clinic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call Rao Skin Clinic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start call'));
    await tester.pumpAndSettle();
    expect(find.text('How did you connect?'), findsOneWidget);
    await tester.tap(find.text('Booked Call'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('SAY'), findsOneWidget);
    expect(find.textContaining('Online OPD form you filled out'), findsOneWidget, reason: 'form leads get the enquiry opening');
    await _shot('booked_call_opening');
    await tester.tap(find.text('No')); // not a good time → callback screen (auto-advance)
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tomorrow'));
    await tester.pumpAndSettle();
    expect(find.text('Time'), findsWidgets);
    await tester.tap(find.text('Save interaction'));
    await tester.pumpAndSettle();
    expect(find.text('Please record the time.'), findsOneWidget, reason: 'validation blocks a callback without a time');
    await tester.tap(find.text('When should I call back?'.toUpperCase()));
    await tester.tap(find.text('No date given'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save interaction'));
    await tester.pumpAndSettle();
    expect(find.text('Interaction saved'), findsOneWidget);
    await _shot('interaction_review');
    final lead = ws.db.leads.values.firstWhere((l) => l.name == 'Rao Skin Clinic');
    expect(ws.interactionsOf(lead.id).last.kind, 'booked_call');
    expect(ws.openTasksFor(lead.id).single.dueDate, '2026-12-17', reason: 'no date given → call again in 2 days');
    await _done(tester, ws);
  });

  testWidgets('A WhatsApp reply is not a conversation: the first call is still a first call (D11)', (tester) async {
    final (ws, _) = await _pump(tester);
    final rao = ws.db.leads.values.firstWhere((l) => l.name == 'Rao Skin Clinic');
    expect(ws.interactionsOf(rao.id).map((i) => i.kind), containsAll(['form_submission', 'whatsapp_reply']));
    await startCall(ws, rao.id);
    await tester.pumpAndSettle();
    expect(find.text('How did you connect?'), findsOneWidget);
    expect(find.text('Booked Call'), findsOneWidget);
    expect(find.text('Follow-up Call'), findsNothing);
    Sheets.close();
    await tester.pumpAndSettle();
    ws.db.putInteraction(
      Interaction(id: 'booked', leadId: rao.id, userId: ws.me.id, organizationId: 'org', kind: 'booked_call', summary: 'Talked', interactionDate: today),
    );
    await startCall(ws, rao.id);
    await tester.pumpAndSettle();
    expect(find.text('Follow-up Call'), findsOneWidget, reason: 'after a real call, Follow-up Call is offered');
    await _done(tester, ws);
  });

  testWidgets('WhatsApp reply task: shown on Today, profile shows the reply, Mark done', (tester) async {
    final (ws, _) = await _pump(tester);
    await tester.ensureVisible(find.text('WhatsApp reply from Rao Skin Clinic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WhatsApp reply from Rao Skin Clinic'));
    await tester.pumpAndSettle();
    expect(find.text('They wrote'), findsOneWidget);
    expect(find.text('Open WhatsApp'), findsOneWidget);
    await _shot('whatsapp_reply_task');
    await tester.tap(find.text('Open Rao Skin Clinic'));
    await tester.pumpAndSettle();
    expect(find.textContaining('WhatsApp reply: Yes please'), findsOneWidget);
    expect(find.textContaining('Replied'), findsOneWidget, reason: 'the welcome shows it was answered');
    expect(find.textContaining('price: 4,999'), findsOneWidget, reason: 'values sent');
    Sheets.close();
    await tester.pumpAndSettle();
    final task = ws.db.tasks.values.firstWhere((t) => t.type == 'whatsapp_reply');
    openTask(ws, task.id);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark done'));
    await tester.pumpAndSettle();
    expect(ws.db.tasks.containsKey(task.id), isFalse);
    await _done(tester, ws);
  });

  testWidgets('People → Select → Send WhatsApp → campaign scheduled', (tester) async {
    final (ws, repo) = await _pump(tester);
    await _tab(tester, 'People');
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Select all'), findsOneWidget);
    await tester.tap(find.text('Dr. Aisha Mehta'));
    await tester.tap(find.text('Rao Skin Clinic'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await _shot('people_select');
    await tester.tap(find.text('Send WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a template'), findsOneWidget);
    expect(find.text('diwali_offer · en'), findsNothing, reason: 'paused templates can’t be picked');
    await tester.tap(find.text('opd_offer · en'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('4,999'), findsOneWidget, reason: 'value starts from the admin default');
    expect(find.textContaining('Filled automatically'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await _shot('campaign_values');
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Next sending window'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 messages will be sent'), findsOneWidget);
    await _shot('campaign_review');
    await tester.tap(find.text('Schedule 2 messages'));
    await tester.pumpAndSettle();
    expect(repo.waCampaigns.length, 2);
    expect(ws.selecting, isFalse);
    expect(find.text('Cancel remaining'), findsOneWidget);
    await tester.tap(find.text('Cancel remaining'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel messages'));
    await tester.pumpAndSettle();
    expect(repo.waMessages.where((m) => m.campaignId == repo.waCampaigns.first.id && m.status == 'cancelled').length, 2);
    await _done(tester, ws);
  });

  testWidgets('Settings: templates, auto variables and the Advanced editor', (tester) async {
    final (ws, _) = await _pump(tester);
    await _tab(tester, 'Settings');
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp templates'), findsOneWidget);
    expect(find.textContaining('Paused'), findsOneWidget);
    expect(find.text('appointment_confirmation_patient · en'), findsNothing, reason: 'hidden until "Show hidden"');
    final row = find.text('opd_offer · en').first;
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    Finder inSheet(Finder f) => find.descendant(of: find.byType(TemplateSheet), matching: f);
    expect(inSheet(find.textContaining('⚡ Automatically: Teammate’s name')), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await _shot('template_sheet');
    await tester.tap(inSheet(find.text('Advanced')));
    await tester.pumpAndSettle();
    await tester.enterText(inSheet(find.widgetWithText(TextField, 'price=4,999')), 'pricee=1');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('opd_offer has no variable pricee'), findsOneWidget);
    expect(find.text('Missing price'), findsOneWidget);
    await tester.enterText(inSheet(find.widgetWithText(TextField, 'pricee=1')), 'price=5,499');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(ws.template('tpl-opd')!.defaults['price'], '5,499');
    await tester.pump(const Duration(seconds: 1));
    await _done(tester, ws);
  });

  testWidgets('First message: a missing value is flagged before saving (docs §5.4)', (tester) async {
    final (ws, _) = await _pump(tester);
    await _tab(tester, 'Settings');
    await tester.pumpAndSettle();
    final price = find.widgetWithText(TextField, '4,999');
    await tester.ensureVisible(price);
    await tester.pumpAndSettle();
    expect(find.text('Enter a value for {{price}}'), findsNothing);
    await tester.enterText(price, '');
    await tester.pumpAndSettle();
    expect(find.text('Enter a value for {{price}}'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await _done(tester, ws);
  });
}
