import 'package:flutter/material.dart';

import '../../domain/statuses.dart';
import '../../domain/templates.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../../util/dates.dart';
import '../common.dart';
import '../home_shell.dart';
import '../sheets/ai_sheets.dart';
import '../sheets/task_sheets.dart';

class TodayView extends StatelessWidget {
  const TodayView({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final all = ws.dueTasks();
    bool isText(Task t) => t.type == 'text' || t.type == 'reply_check' || t.type == 'whatsapp_reply';
    final tab = ws.todayTab;
    final shown = all.where(
      (t) => switch (tab) {
        'all' => true,
        'text' => isText(t),
        'general' => !const ['call', 'text', 'reply_check', 'whatsapp_reply'].contains(t.type),
        _ => t.type == tab,
      },
    );
    final over = all.where((t) => t.dueDate.compareTo(ws.today) < 0).length;
    final multi = ws.people.length > 1;

    return PageBody(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${longDayLabel(ws.today)}${ws.devDate != null ? ' (test date)' : ''}'.toUpperCase(),
                style: const TextStyle(color: LmColors.brand, fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: 0.7),
              ),
              const SizedBox(height: 4),
              const Text('Make today count.', style: TextStyle(fontSize: 31, height: 1.1, letterSpacing: -1.2, fontWeight: FontWeight.w700)),
              const SizedBox(height: 7),
              const Muted('Your follow-ups, in one calm place.', size: 15),
            ],
          ),
        ),
        const _AiCard(),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              const Expanded(
                child: Text('Today’s focus', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              Text(
                '${shown.length} item${shown.length == 1 ? '' : 's'}${over > 0 ? ' · $over overdue' : ''}',
                style: const TextStyle(fontSize: 12, color: LmColors.muted, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
        if (multi) _ScopeToggle(value: ws.todayScope, onChanged: (v) => ws.setView(() => ws.todayScope = v)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Pill(_count(all.where((t) => t.type == 'call').length, 'call')),
              Pill(_count(all.where(isText).length, 'text')),
              if (over > 0) Pill('$over overdue', urgent: true),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (k, label) in const [('all', 'All'), ('call', 'Calls'), ('text', 'Texts'), ('general', 'To-dos')])
                FilterChipLm(label, active: tab == k, onTap: () => ws.setView(() => ws.todayTab = k)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          EmptyBox(all.isEmpty ? 'Nothing is due today.' : 'Nothing due in this tab.')
        else
          for (final t in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TaskTile(task: t, showOwner: ws.todayScope == 'team'),
            ),
        Align(
          alignment: Alignment.centerLeft,
          child: LinkAction('+ Add a personal to-do', onTap: () => addPersonalTodo(ws)),
        ),
      ],
    );
  }
}

String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

class _ScopeToggle extends StatelessWidget {
  const _ScopeToggle({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: const Color(0xFFECEBF5), borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (k, label) in const [('mine', 'My work'), ('team', 'Whole team')])
            GestureDetector(
              onTap: () => onChanged(k),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: value == k ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  boxShadow: value == k ? const [BoxShadow(color: Color(0x1A182036), blurRadius: 4, offset: Offset(0, 1))] : null,
                ),
                child: Text(
                  label,
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: value == k ? LmColors.ink : LmColors.muted),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _AiCard extends StatelessWidget {
  const _AiCard();
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: const [
        Text(
          'DAILY AI BRIEF',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1, color: Color(0xFFBDB9FF)),
        ),
        SizedBox(height: 4),
        Text(
          'Plan your conversations',
          style: TextStyle(fontSize: 19, color: Colors.white, fontWeight: FontWeight.w700),
        ),
        SizedBox(height: 4),
        Text('Copy a ready prompt with today’s calls and texts.', style: TextStyle(fontSize: 13, color: Color(0xFFD8D6EF), height: 1.45)),
      ],
    );
    final buttons = [
      LmButton('Copy prompt', kind: BtnKind.light, small: true, onPressed: () => copyDailyPrompt(ws)),
      LmButton('Paste AI JSON', kind: BtnKind.light, small: true, onPressed: () => aiJsonSheet(ws)),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 22),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF282450), Color(0xFF4A43B2)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(18),
      ),
      child: wide
          ? Row(
              children: [
                Expanded(child: text),
                const SizedBox(width: 15),
                buttons[0],
                const SizedBox(width: 8),
                buttons[1],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                text,
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(child: buttons[0]),
                    const SizedBox(width: 8),
                    Expanded(child: buttons[1]),
                  ],
                ),
              ],
            ),
    );
  }
}

class TaskTile extends StatelessWidget {
  const TaskTile({super.key, required this.task, this.showOwner = false});
  final Task task;
  final bool showOwner;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = task;
    final l = ws.lead(t.leadId);
    final overdue = t.dueDate.compareTo(ws.today) < 0;
    final interactive = (t.type == 'call' || t.type == 'reply_check' || t.type == 'whatsapp_reply') && l != null;
    final aiMsg = (t.ai?['exact_message'] ?? '').toString();
    final aiGoal = (t.ai?['call_goal'] ?? '').toString();
    final (bool aiTag, String detail) = switch (t.type) {
      'text' => (aiMsg.isNotEmpty, taskMessage(t, l, ws.org!.templates)),
      'call' when aiGoal.isNotEmpty => (true, aiGoal),
      'reply_check' => (false, 'Text ${t.attempt} of 3 sent${t.meta['sent_on'] != null ? ' on ${t.meta['sent_on']}' : ''} — did they reply?'),
      _ => (false, t.note ?? (l != null ? ws.contactLine(l) : 'Personal to-do')),
    };
    final owner = showOwner ? (l != null ? l.assignedTo : t.userId) : null;
    return CardBox(
      padding: const EdgeInsets.fromLTRB(10, 12, 4, 12),
      leftAccent: overdue ? LmColors.overdue : null,
      gradient: overdue ? const LinearGradient(colors: [Color(0xFFFFF7EC), Colors.white], stops: [0, 0.4]) : null,
      onTap: () => openTask(ws, t.id),
      child: Row(
        children: [
          Tooltip(
            message: interactive ? 'Record what happened' : 'Mark done',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => interactive ? openTask(ws, t.id) : quickComplete(ws, t.id),
              child: Container(
                width: 24,
                height: 24,
                margin: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  border: Border.all(color: LmColors.checkBorder, width: 2),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${taskTypeLabel(t.type, reengage: t.isReengage)}${overdue ? ' · overdue since ${t.dueDate}' : ''}${t.dueTime != null ? ' · ${t.dueTime}' : ''}'
                      .toUpperCase(),
                  style: TextStyle(fontSize: 11, letterSpacing: 0.7, fontWeight: FontWeight.w800, color: overdue ? LmColors.overdueFg : LmColors.brand),
                ),
                const SizedBox(height: 2),
                Text(
                  t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    if (aiTag)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(color: LmColors.optionSelBg, borderRadius: BorderRadius.circular(5)),
                        child: const Text(
                          'AI',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: LmColors.activeTabFg),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: LmColors.muted),
                      ),
                    ),
                  ],
                ),
                if (owner != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(ws.nameOf(owner) == 'You' ? 'Yours' : ws.nameOf(owner), style: const TextStyle(fontSize: 12, color: LmColors.muted)),
                  ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Text('›', style: TextStyle(fontSize: 18, color: LmColors.muted)),
          ),
        ],
      ),
    );
  }
}
