import 'package:flutter/material.dart';

import '../../state/workspace.dart';
import '../../theme.dart';
import '../common.dart';
import '../home_shell.dart';
import '../sheet.dart';
import '../sheets/lead_sheets.dart';
import '../sheets/profile.dart';
import '../sheets/task_sheets.dart';

/// People currently trying a product. When the feedback date arrives, a
/// feedback call is added to Today automatically.
class DemosView extends StatelessWidget {
  const DemosView({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final demos = ws.demoLeads();
    return PageBody(
      children: [
        const PageTitle(eyebrow: 'ACTIVE DEMOS', title: 'Demos'),
        const Padding(
          padding: EdgeInsets.only(bottom: 14),
          child: Muted('People currently trying a product. When a demo ends, feedback is added to Today automatically.'),
        ),
        if (demos.isEmpty) const EmptyBox('No active demos. Leads marked Demo (from a call, the People list or their profile) appear here.'),
        for (final l in demos)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: CardBox(
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    onTap: () => showProfile(ws, l.id),
                    child: Row(
                      children: [
                        Avatar(l.name),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text(
                                '${ws.contactLine(l)}${l.demoStatus == 'feedback_due'
                                    ? ' · feedback due'
                                    : l.demoStatus == 'feedback_done'
                                    ? ' · feedback recorded'
                                    : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, color: LmColors.muted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 51, top: 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      children: [
                        _Labelled(
                          'Stage',
                          Container(
                            height: 46,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(color: LmColors.inputBorder),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: l.demoStage ?? 'requested',
                                style: Theme.of(context).textTheme.bodyMedium!.copyWith(fontSize: 13, color: LmColors.ink),
                                items: [
                                  for (final s in const ['requested', 'delivered', 'approved', 'production']) DropdownMenuItem(value: s, child: Text(s)),
                                ],
                                onChanged: (v) {
                                  if (v != null) act(ws, (e) => e.setDemoStage(l.id, v), toast: '${l.name}: $v.', close: false);
                                },
                              ),
                            ),
                          ),
                        ),
                        _Labelled(
                          'Feedback on',
                          SizedBox(
                            width: 170,
                            child: DateField(
                              value: l.demoDate,
                              hintText: 'Set date',
                              clearable: true,
                              onChanged: (v) => act(
                                ws,
                                (e) => e.updateDemoDate(l.id, v),
                                toast: v != null ? 'Feedback call will appear on $v.' : 'Feedback date cleared.',
                                close: false,
                              ),
                            ),
                          ),
                        ),
                        OptionChip('Paid', selected: false, pill: true, onTap: () => Sheets.show(ws, BillingSheet(l.id))),
                        OptionChip(
                          'Not interested',
                          selected: false,
                          pill: true,
                          onTap: () => act(ws, (e) => e.demoNotInterested(l.id), toast: '${l.name} moved to Not interested.', close: false),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Labelled extends StatelessWidget {
  const _Labelled(this.label, this.child);
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 11, color: LmColors.muted)),
      const SizedBox(height: 3),
      child,
    ],
  );
}
