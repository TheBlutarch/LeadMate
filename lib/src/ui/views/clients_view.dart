import 'package:flutter/material.dart';

import '../../state/workspace.dart';
import '../../theme.dart';
import '../../util/dates.dart';
import '../common.dart';
import '../home_shell.dart';
import '../sheet.dart';
import '../sheets/lead_sheets.dart';
import '../sheets/profile.dart';

/// Every paying lead. Billing can be added or updated at any time.
class ClientsView extends StatelessWidget {
  const ClientsView({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final cs = ws.clientLeads();
    final total = cs.fold<num>(0, (n, l) => n + (l.oneTimeAmount ?? 0) + (l.monthlyAmount ?? 0) * (l.monthsPaid ?? 0));
    final mrr = cs.fold<num>(0, (n, l) => n + (l.monthlyAmount ?? 0));
    Widget metric(String label, num v, String note) => Expanded(
      child: CardBox(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: LmColors.muted)),
            const SizedBox(height: 5),
            Text(
              formatInr(v),
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
            ),
            const SizedBox(height: 3),
            Text(note, style: const TextStyle(fontSize: 10, color: LmColors.muted)),
          ],
        ),
      ),
    );
    return PageBody(
      children: [
        const PageTitle(eyebrow: 'ACTIVE CLIENTS', title: 'Clients'),
        Row(
          children: [
            metric('Total collected', total, 'one-time + monthly payments received'),
            const SizedBox(width: 10),
            metric('MRR', mrr, 'monthly recurring revenue'),
          ],
        ),
        const SizedBox(height: 14),
        if (cs.isEmpty) const EmptyBox('No clients yet. Leads marked Paying appear here.'),
        for (final l in cs)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: CardBox(
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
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
                          '${ws.contactLine(l)} · ${l.services ?? 'Services not recorded'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: LmColors.muted),
                        ),
                      ],
                    ),
                  ),
                  OptionChip(
                    l.hasBilling ? ((l.monthlyAmount ?? 0) > 0 ? '${formatInr(l.monthlyAmount!)}/mo' : 'Billing') : 'Add billing',
                    selected: false,
                    onTap: () => Sheets.show(ws, BillingSheet(l.id)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
