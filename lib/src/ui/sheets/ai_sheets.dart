import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/ai_brief.dart';
import '../../domain/statuses.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../common.dart';
import '../sheet.dart';
import 'task_sheets.dart';

/// Today's calls and texts for open leads (what the AI prompt covers).
List<Task> _promptTasks(Workspace ws) =>
    ws.dueTasks().where((t) => (t.type == 'call' || t.type == 'text') && t.leadId != null && isOpenStatus(ws.lead(t.leadId)?.status ?? 'paid')).toList();

String _prompt(Workspace ws, List<Task> tasks) =>
    buildAiPrompt(today: ws.today, businessContext: ws.org!.businessContext, tasks: tasks, leadOf: (id) => ws.lead(id)!, historyOf: ws.interactionsOf);

Future<void> copyDailyPrompt(Workspace ws) async {
  final tasks = _promptTasks(ws);
  if (tasks.isEmpty) return showToast('No calls or texts are due today.');
  final p = _prompt(ws, tasks);
  try {
    await Clipboard.setData(ClipboardData(text: p));
    showToast('Prompt copied for ${tasks.length} task${tasks.length == 1 ? '' : 's'}. Paste the AI’s JSON when ready.');
  } catch (_) {
    Sheets.show(ws, _PromptSheet(p));
  }
}

class _PromptSheet extends StatelessWidget {
  const _PromptSheet(this.prompt);
  final String prompt;
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    return SheetPage(
      title: 'Daily AI prompt',
      intro: 'Copying was blocked, so the prompt is shown below. Copy it, paste it into your AI, then paste the JSON reply back here.',
      children: [
        LmField(
          label: 'Prompt',
          child: SelectableText(prompt, style: const TextStyle(fontSize: 13)),
        ),
      ],
      footer: [
        LmButton.secondary('Close', onPressed: Sheets.close),
        LmButton('Paste AI JSON', onPressed: () => aiJsonSheet(ws)),
      ],
    );
  }
}

void aiJsonSheet(Workspace ws) => Sheets.show(ws, const _PasteSheet());

class _PasteSheet extends StatefulWidget {
  const _PasteSheet();
  @override
  State<_PasteSheet> createState() => _PasteSheetState();
}

class _PasteSheetState extends State<_PasteSheet> {
  final c = TextEditingController();

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  void _review(Workspace ws) {
    final a = parseAiJson(c.text);
    if (a == null) return showToast('Could not find a JSON array in that reply.');
    final allowed = _promptTasks(ws).map((t) => t.id).toSet();
    String ch(Map x) => (x['recommended_channel'] ?? '').toString().trim().toLowerCase();
    final changes = [
      for (final x in a)
        if (allowed.contains((x['task_id'] ?? '').toString().trim()) && (ch(x) == 'call' || ch(x) == 'text'))
          {...x, 'task_id': x['task_id'].toString().trim(), 'recommended_channel': ch(x)},
    ];
    if (changes.isEmpty) return showToast('None of those task IDs are due today. Copy a fresh prompt first.');
    Sheets.show(ws, _ReviewSheet(changes, a.length - changes.length));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    return SheetPage(
      title: 'Apply AI guidance',
      intro: 'Paste the AI’s reply. Only tasks from today’s prompt are updated, and nothing is sent automatically.',
      children: [
        LmField(
          label: 'AI reply (JSON)',
          child: TextField(controller: c, minLines: 8, maxLines: 16, decoration: hint('[{"task_id":"…","recommended_channel":"text", …}]')),
        ),
      ],
      footer: [
        LmButton.secondary('Cancel', onPressed: Sheets.close),
        LmButton('Review', onPressed: () => _review(ws)),
      ],
    );
  }
}

class _ReviewSheet extends StatelessWidget {
  const _ReviewSheet(this.changes, this.skipped);
  final List<Map<String, dynamic>> changes;
  final int skipped;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final n = changes.length;
    return SheetPage(
      title: 'Review guidance',
      intro:
          '$n task${n == 1 ? '' : 's'} will be updated'
          '${skipped > 0 ? ' · $skipped item${skipped == 1 ? '' : 's'} ignored (unknown or finished task)' : ''}.',
      children: [
        for (final x in changes)
          () {
            final t = ws.db.tasks[x['task_id']];
            final l = ws.lead(t?.leadId);
            if (t == null || l == null) return const SizedBox.shrink();
            final ch = x['recommended_channel'];
            final body = ch == 'text'
                ? ((x['exact_message'] ?? '').toString().isEmpty ? '(no message — the default check-in text will be used)' : x['exact_message'])
                : [
                    x['pre_call_brief'],
                    if ((x['call_goal'] ?? '').toString().isNotEmpty) 'Goal: ${x['call_goal']}',
                  ].where((s) => (s ?? '').toString().isNotEmpty).join('\n');
            return Notice(
              title: '${l.name} · ${t.type == ch ? ch : '${t.type} → $ch'}',
              body: '$body${(x['next_best_action'] ?? '').toString().isNotEmpty ? '\nNext: ${x['next_best_action']}' : ''}',
            );
          }(),
      ],
      footer: [
        LmButton.secondary('Back', onPressed: () => aiJsonSheet(ws)),
        LmButton(
          'Apply',
          onPressed: () => act(ws, (e) {
            final k = e.applyAiGuidance(changes);
            return 'AI guidance applied to $k task${k == 1 ? '' : 's'}.';
          }),
        ),
      ],
    );
  }
}
