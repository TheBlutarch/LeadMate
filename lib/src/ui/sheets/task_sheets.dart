import 'package:flutter/material.dart';

import '../../domain/engine.dart';
import '../../domain/templates.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../util/contact.dart';
import '../common.dart';
import '../sheet.dart';
import 'conversation.dart';
import 'profile.dart';
import 'start.dart';

/// Runs an engine action, closes the sheet and shows [toast] (or the message
/// the action returned). Returns false if the action was rejected or not saved.
Future<bool> act(Workspace ws, dynamic Function(Engine e) f, {String? toast, bool close = true}) async {
  final r = await ws.run((e) => (f(e),));
  if (r == null) return false;
  if (close) Sheets.close();
  final msg = toast ?? (r.$1 is String ? r.$1 as String : null);
  if (msg != null && msg.isNotEmpty) showToast(msg);
  return true;
}

/// The round check on Today: texts/to-dos are marked done right away.
Future<void> quickComplete(Workspace ws, String taskId) => act(ws, (e) => e.completeTask(taskId), close: false);

void openTask(Workspace ws, String taskId) {
  final t = ws.db.tasks[taskId];
  if (t == null) return;
  final l = ws.lead(t.leadId);
  if (t.type == 'call' && l != null) return Sheets.show(ws, _CallTaskSheet(taskId));
  if (t.type == 'text' && l != null) return Sheets.show(ws, _TextTaskSheet(taskId));
  if (t.type == 'reply_check' && l != null) return Sheets.show(ws, _ReplyCheckSheet(taskId));
  if (t.type == 'whatsapp_reply' && l != null) return Sheets.show(ws, _WhatsAppReplySheet(taskId));
  Sheets.show(ws, _GenericTaskSheet(taskId));
}

List<Widget> _taskLinks(Workspace ws, Task t, {String? skipLabel}) => [
  LinkAction('Reschedule', onTap: () => Sheets.show(ws, RescheduleSheet(t.id))),
  if (skipLabel != null) LinkAction(skipLabel, onTap: () => act(ws, (e) => e.skipTask(t.id), toast: 'Skipped.')),
];

class _CallTaskSheet extends StatelessWidget {
  const _CallTaskSheet(this.taskId);
  final String taskId;
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = ws.db.tasks[taskId];
    if (t == null) return const _Gone();
    final l = ws.lead(t.leadId)!;
    final ai = t.ai ?? const {};
    final hasAi = [ai['pre_call_brief'], ai['call_goal'], ai['next_best_action']].any((x) => (x ?? '').toString().isNotEmpty);
    return SheetPage(
      title: t.title,
      intro: '${ws.contactLine(l)} · ${ws.taskWhen(t)}',
      children: [
        if (hasAi)
          Notice(
            ai: true,
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: 'AI brief\n',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: '${(ai['pre_call_brief'] ?? '').toString().isEmpty ? '—' : ai['pre_call_brief']}\n\n'),
                  const TextSpan(
                    text: 'Goal\n',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: (ai['call_goal'] ?? '').toString().isEmpty ? '—' : ai['call_goal'].toString()),
                  if ((ai['next_best_action'] ?? '').toString().isNotEmpty) ...[
                    const TextSpan(
                      text: '\n\nNext best action\n',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(text: ai['next_best_action'].toString()),
                  ],
                ],
              ),
            ),
          ),
        if (t.note != null) Notice(body: t.note),
      ],
      after: _taskLinks(ws, t, skipLabel: 'Skip this call'),
      footer: [
        LmButton.secondary('Profile', onPressed: () => showProfile(ws, l.id)),
        LmButton('Start call', onPressed: () => startCall(ws, l.id)),
      ],
    );
  }
}

/// Where a text can be sent from: WhatsApp, SMS, Instagram (copy + open chat), email.
List<({String label, String Function(String msg) url, bool copy})> sendTargets(Workspace ws, Lead l) {
  final p = ws.phoneDigitsOf(l);
  final ig = igHandle(l.instagram ?? ((l.contact ?? '').startsWith('@') ? l.contact : null));
  final em = l.email;
  return [
    if (p.isNotEmpty) (label: 'WhatsApp', url: (m) => 'https://wa.me/$p?text=${Uri.encodeComponent(m)}', copy: false),
    if (p.isNotEmpty) (label: 'SMS', url: (m) => 'sms:+$p?body=${Uri.encodeComponent(m)}', copy: false),
    if (ig.isNotEmpty) (label: 'Instagram', url: (_) => 'https://ig.me/m/${Uri.encodeComponent(ig)}', copy: true),
    if (em != null) (label: 'Email', url: (m) => 'mailto:$em?body=${Uri.encodeComponent(m)}', copy: false),
  ];
}

class _TextTaskSheet extends StatefulWidget {
  const _TextTaskSheet(this.taskId);
  final String taskId;
  @override
  State<_TextTaskSheet> createState() => _TextTaskSheetState();
}

class _TextTaskSheetState extends State<_TextTaskSheet> {
  late final TextEditingController msg;
  String? template; // null = AI draft

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ws = WorkspaceScope.read(context);
    final t = ws.db.tasks[widget.taskId];
    if (t == null) return;
    final hasAi = (t.ai?['exact_message'] ?? '').toString().isNotEmpty;
    template ??= hasAi ? null : (t.template ?? 'checkin');
    if (!_init) msg = TextEditingController(text: taskMessage(t, ws.lead(t.leadId), ws.org!.templates));
    _init = true;
  }

  bool _init = false;

  @override
  void dispose() {
    if (_init) msg.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = ws.db.tasks[widget.taskId];
    if (t == null) return const _Gone();
    final l = ws.lead(t.leadId)!;
    final aiDraft = (t.ai?['exact_message'] ?? '').toString();
    final targets = sendTargets(ws, l);
    return SheetPage(
      title: t.title,
      intro: '${ws.contactLine(l)} · ${t.isReengage ? 'Re-engage text. ' : ''}Open it in an app, send it, then tap Mark sent.',
      children: [
        if ((t.ai?['next_best_action'] ?? '').toString().isNotEmpty) Notice(ai: true, title: 'AI suggests', body: t.ai!['next_best_action'].toString()),
        LmField(
          label: 'Template',
          child: DropdownButtonFormField<String?>(
            initialValue: template,
            isExpanded: true,
            items: [
              if (aiDraft.isNotEmpty) const DropdownMenuItem(value: null, child: Text('AI draft')),
              for (final e in templateLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (k) => setState(() {
              template = k;
              msg.text = k == null ? aiDraft : fillTemplate(k, l, ws.org!.templates, t.vars);
            }),
          ),
        ),
        LmField(
          label: 'Message',
          child: TextField(controller: msg, minLines: 5, maxLines: 12),
        ),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final x in targets)
              OptionChip(
                x.label,
                selected: false,
                pill: true,
                onTap: () async {
                  final m = msg.text;
                  if (x.copy) await copyText(m, toast: 'Message copied — paste it in the Instagram chat, then tap Mark sent.');
                  await openExternal(x.url(m));
                  if (!x.copy) showToast('Sent it? Tap Mark sent to log it.');
                },
              ),
            OptionChip('Copy', selected: false, pill: true, onTap: () => copyText(msg.text, toast: 'Message copied.')),
          ],
        ),
        if (targets.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 6), child: Muted('No phone, Instagram or email saved — edit the contact to send from here.', size: 12)),
      ],
      after: _taskLinks(ws, t, skipLabel: 'Skip this text'),
      footer: [
        LmButton.secondary('Close', onPressed: Sheets.close),
        LmButton(
          'Mark sent',
          onPressed: () {
            final m = msg.text.trim();
            if (m.isEmpty) return showToast('Write the message first.');
            act(ws, (e) => e.completeTask(t.id, message: m, template: template));
          },
        ),
      ],
    );
  }
}

class _ReplyCheckSheet extends StatelessWidget {
  const _ReplyCheckSheet(this.taskId);
  final String taskId;
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = ws.db.tasks[taskId];
    if (t == null) return const _Gone();
    final l = ws.lead(t.leadId)!;
    final n = t.attempt;
    final sent = t.meta['sent_message']?.toString();
    return SheetPage(
      title: t.title,
      intro: '${ws.contactLine(l)} · Text ${t.isReengage ? '(re-engage)' : '$n of 3'} sent ${t.meta['sent_on'] ?? ''}',
      children: [
        if (sent != null) Notice(title: 'You sent', body: sent),
        const SizedBox(height: 6),
        LmButton('Yes — log what they said', onPressed: () => Sheets.show(ws, ConversationSheet(l.id))),
        const SizedBox(height: 9),
        LmButton.secondary('We spoke on a call', onPressed: () => startCall(ws, l.id)),
        const SizedBox(height: 9),
        LmButton.secondary(
          t.isReengage
              ? 'No reply — leave them closed'
              : n < 3
              ? 'No reply — send nudge ${n + 1} of 3 tomorrow'
              : 'No reply — mark No response',
          onPressed: () => act(ws, (e) => e.replyNone(t.id)),
        ),
      ],
      after: _taskLinks(ws, t),
    );
  }
}

/// The lead answered a WhatsApp message (record_whatsapp_inbound). Several
/// replies before it's handled are collected in the note.
class _WhatsAppReplySheet extends StatelessWidget {
  const _WhatsAppReplySheet(this.taskId);
  final String taskId;
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = ws.db.tasks[taskId];
    if (t == null) return const _Gone();
    final l = ws.lead(t.leadId)!;
    final p = ws.phoneDigitsOf(l);
    return SheetPage(
      title: t.title,
      intro: '${ws.contactLine(l)} · ${ws.taskWhen(t)}',
      children: [
        Notice(title: 'They wrote', body: t.note ?? 'Open WhatsApp to read it.'),
        const SizedBox(height: 6),
        if (p.isNotEmpty) ...[LmButton('Open WhatsApp', onPressed: () => openExternal('https://wa.me/$p')), const SizedBox(height: 9)],
        LmButton.secondary('Log conversation', onPressed: () => Sheets.show(ws, ConversationSheet(l.id))),
        const SizedBox(height: 9),
        LmButton.secondary('We spoke on a call', onPressed: () => startCall(ws, l.id)),
      ],
      after: [
        LinkAction('Open ${l.name}', onTap: () => showProfile(ws, l.id)),
        ..._taskLinks(ws, t),
      ],
      footer: [LmButton('Mark done', onPressed: () => act(ws, (e) => e.completeTask(t.id), toast: 'Done.'))],
    );
  }
}

class _GenericTaskSheet extends StatefulWidget {
  const _GenericTaskSheet(this.taskId);
  final String taskId;
  @override
  State<_GenericTaskSheet> createState() => _GenericTaskSheetState();
}

class _GenericTaskSheetState extends State<_GenericTaskSheet> {
  TextEditingController? note;

  @override
  void dispose() {
    note?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = ws.db.tasks[widget.taskId];
    if (t == null) return const _Gone();
    final l = ws.lead(t.leadId);
    note ??= TextEditingController(text: t.note ?? '');
    return SheetPage(
      title: t.title,
      intro: '${ws.taskWhen(t)}${l != null ? ' · ${l.name}' : ''}',
      children: [
        LmField(
          label: 'Notes',
          child: TextField(controller: note, minLines: 3, maxLines: 8),
        ),
      ],
      after: [
        if (l != null && t.isRenewal)
          LinkAction(
            'Text a renewal reminder',
            onTap: () async {
              final id = await ws.run((e) => e.renewalText(l.id));
              if (id != null) openTask(ws, id);
            },
          ),
        if (l != null) LinkAction('Open ${l.name}', onTap: () => showProfile(ws, l.id)),
        LinkAction('Reschedule', onTap: () => Sheets.show(ws, RescheduleSheet(t.id))),
        LinkAction(
          'Delete task',
          danger: true,
          onTap: () async {
            if (!await confirm('Delete “${t.title}”?', ok: 'Delete', danger: true)) return;
            act(ws, (e) => e.deleteTask(t.id), toast: 'Task deleted.');
          },
        ),
      ],
      footer: [
        LmButton.secondary('Save notes', onPressed: () => act(ws, (e) => e.saveTaskNote(t.id, note!.text), toast: 'Notes saved.')),
        LmButton(t.type == 'deliver_demo' ? 'Mark demo delivered' : 'Mark done', onPressed: () => act(ws, (e) => e.completeTask(t.id, note: note!.text))),
      ],
    );
  }
}

class RescheduleSheet extends StatefulWidget {
  const RescheduleSheet(this.taskId, {super.key});
  final String taskId;
  @override
  State<RescheduleSheet> createState() => _RescheduleSheetState();
}

class _RescheduleSheetState extends State<RescheduleSheet> {
  final d = <String, dynamic>{};
  bool _init = false;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = ws.db.tasks[widget.taskId];
    if (t == null) return const _Gone();
    if (!_init) {
      d['date'] = t.dueDate.compareTo(ws.today) < 0 ? ws.today : t.dueDate;
      d['time'] = t.dueTime;
      _init = true;
    }
    return SheetPage(
      title: 'Reschedule',
      children: [
        LmField(
          label: 'New date',
          child: DateField(value: d['date'], first: ws.today, onChanged: (v) => setState(() => d['date'] = v)),
        ),
        LmField(
          label: 'Time (optional)',
          child: TimeField(value: d['time'], onChanged: (v) => setState(() => d['time'] = v)),
        ),
        LmField(
          label: 'Reason',
          child: MapTextField(d, 'reason', hint: 'Optional'),
        ),
      ],
      footer: [
        LmButton.secondary('Cancel', onPressed: () => openTask(ws, t.id)),
        LmButton(
          'Save',
          onPressed: () {
            final date = d['date'] as String?;
            if (date == null) return showToast('Choose today or a future date.');
            act(ws, (e) => e.reschedule(t.id, date, d['time'], d['reason']), toast: 'Task rescheduled.');
          },
        ),
      ],
    );
  }
}

void addPersonalTodo(Workspace ws) => Sheets.show(ws, const _TodoSheet());

class _TodoSheet extends StatefulWidget {
  const _TodoSheet();
  @override
  State<_TodoSheet> createState() => _TodoSheetState();
}

class _TodoSheetState extends State<_TodoSheet> {
  final d = <String, dynamic>{};
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    d['date'] ??= ws.today;
    return SheetPage(
      title: 'Personal to-do',
      children: [
        LmField(label: 'What?', child: MapTextField(d, 'title', autofocus: true)),
        LmField(
          label: 'When?',
          child: DateField(value: d['date'], first: ws.today, onChanged: (v) => setState(() => d['date'] = v ?? ws.today)),
        ),
        LmField(label: 'Notes', child: MapTextField(d, 'note', lines: 3)),
      ],
      footer: [
        LmButton.secondary('Cancel', onPressed: Sheets.close),
        LmButton('Add', onPressed: () => act(ws, (e) => e.addPersonalTodo((d['title'] ?? '').toString(), d['date'], d['note']), toast: '')),
      ],
    );
  }
}

class _Gone extends StatelessWidget {
  const _Gone();
  @override
  Widget build(BuildContext context) => const SheetPage(
    title: 'Already handled',
    intro: 'This task was completed or changed.',
    children: [],
    footer: [LmButton.secondary('Close', onPressed: Sheets.close)],
  );
}
