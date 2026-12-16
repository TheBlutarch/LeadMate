import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../domain/statuses.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../common.dart';
import '../home_shell.dart';
import '../sheet.dart';
import '../sheets/profile.dart';
import '../sheets/start.dart';

class PeopleView extends StatelessWidget {
  const PeopleView({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final leads = ws.filteredLeads();
    final f = ws.peopleFilter;
    final multi = ws.people.length > 1;
    return PageBody(
      children: [
        PageTitle(
          eyebrow: 'YOUR PIPELINE',
          title: 'People',
          action: LmButton('+ Lead', small: true, onPressed: () => Sheets.show(ws, const NewContactSheet())),
        ),
        TextField(
          decoration: const InputDecoration(
            hintText: 'Search name, number, @handle…',
            prefixIcon: Icon(Icons.search, color: LmColors.muted, size: 20),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(13)),
              borderSide: BorderSide(color: LmColors.line),
            ),
          ),
          style: const TextStyle(fontSize: 16),
          onChanged: (v) => ws.setView(() => ws.peopleQuery = v),
        ),
        const SizedBox(height: 13),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (k, label) in peopleFilters)
                if (k != 'mine' || multi) FilterChipLm(label, active: f == k, onTap: () => ws.setView(() => ws.peopleFilter = k)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (leads.isEmpty) const EmptyBox('No leads match this view.'),
        for (final l in leads)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: LeadTile(lead: l, quickActions: f == 'active' || f == 'mine', showOwner: multi),
          ),
      ],
    );
  }
}

class LeadTile extends StatelessWidget {
  const LeadTile({super.key, required this.lead, this.quickActions = false, this.showOwner = false});
  final Lead lead;
  final bool quickActions, showOwner;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = lead;
    final hist = ws.interactionsOf(l.id);
    final calls = hist.where((i) => i.isCall).length, texts = hist.where((i) => i.isMessage).length;
    final meta = [calls > 0 ? '$calls call${calls == 1 ? '' : 's'}' : 'No calls yet', if (texts > 0) '$texts message${texts == 1 ? '' : 's'}'].join(' · ');
    final next = ws.openTasksFor(l.id);
    const small = TextStyle(fontSize: 12, color: LmColors.muted);
    return CardBox(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      onTap: () => showProfile(ws, l.id),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Avatar(l.name),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(
                  '${ws.contactLine(l)} · $meta',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: LmColors.muted),
                ),
                if (next.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('Next: ${ws.taskWhen(next.first)}${next.first.isReengage ? ' · re-engage' : ''}', style: small),
                  ),
                if (isClosedStatus(l.status) && l.statusChangedAt != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('${statusLabel(l.status)} on ${DateFormat('yyyy-MM-dd').format(l.statusChangedAt!)}', style: small),
                  ),
                if (showOwner)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('${l.assignedTo == ws.me.id ? 'Yours' : ws.nameOf(l.assignedTo)}${l.fromWebsiteForm ? ' · website form' : ''}', style: small),
                  ),
                if (quickActions)
                  Padding(
                    padding: const EdgeInsets.only(top: 9),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final (s, label) in const [('demo', 'Demo'), ('not-interested', 'Not interested'), ('no-response', 'No response')])
                          OptionChip(label, selected: false, compact: true, pill: true, onTap: () => quickStatus(ws, l, s)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          StatusBadge(l.status),
        ],
      ),
    );
  }
}
