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
import '../whatsapp/campaigns.dart';

class PeopleView extends StatelessWidget {
  const PeopleView({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final leads = ws.filteredLeads();
    final f = ws.peopleFilter;
    final multi = ws.people.length > 1;
    final selectable = ws.selecting ? ws.selectableInView : const <Lead>[];
    final page = PageBody(
      children: [
        PageTitle(
          eyebrow: 'YOUR PIPELINE',
          title: 'People',
          action: Wrap(
            spacing: 6,
            children: [
              LmButton.secondary('Campaigns', small: true, onPressed: () => Sheets.show(ws, const CampaignsSheet())),
              LmButton.secondary(ws.selecting ? 'Done' : 'Select', small: true, onPressed: ws.selecting ? ws.stopSelecting : ws.startSelecting),
              if (!ws.selecting) LmButton('+ Lead', small: true, onPressed: () => Sheets.show(ws, const NewContactSheet())),
            ],
          ),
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
        if (ws.selecting && selectable.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: LinkAction('Select all (${selectable.length})', onTap: ws.selectAllInView),
          ),
        if (leads.isEmpty) const EmptyBox('No leads match this view.'),
        for (final l in leads)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ws.selecting ? _SelectableRow(lead: l, showOwner: multi) : LeadTile(lead: l, quickActions: f == 'active' || f == 'mine', showOwner: multi),
          ),
      ],
    );
    if (!ws.selecting) return page;
    return Column(
      children: [
        Expanded(child: page),
        _SelectionBar(count: ws.selected.length),
      ],
    );
  }
}

/// A lead with a checkbox (People → Select). Leads that can't be messaged
/// show a disabled checkbox and the reason.
class _SelectableRow extends StatelessWidget {
  const _SelectableRow({required this.lead, required this.showOwner});
  final Lead lead;
  final bool showOwner;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final why = ws.whyNotSelectable(lead);
    final on = ws.selected.contains(lead.id);
    return CardBox(
      padding: const EdgeInsets.fromLTRB(4, 8, 10, 8),
      onTap: why == null ? () => ws.toggleSelected(lead.id) : null,
      child: Row(
        children: [
          Checkbox(value: on && why == null, onChanged: why == null ? (_) => ws.toggleSelected(lead.id) : null),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lead.name,
                  style: TextStyle(fontWeight: FontWeight.w700, color: why == null ? LmColors.ink : LmColors.muted),
                ),
                Text(
                  why ?? '${ws.contactLine(lead)}${showOwner ? ' · ${lead.assignedTo == ws.me.id ? 'Yours' : ws.nameOf(lead.assignedTo)}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: LmColors.muted),
                ),
              ],
            ),
          ),
          StatusBadge(lead.status),
        ],
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.count});
  final int count;
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: LmColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text('$count selected', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  if (count > 0) LinkAction('Clear', onTap: () => ws.setView(ws.selected.clear)),
                  const SizedBox(width: 12),
                  LmButton(
                    'Send WhatsApp',
                    small: true,
                    onPressed: count == 0
                        ? null
                        : () => Sheets.show(
                            ws,
                            CampaignWizard(
                              ws.selected.toList(),
                              filters: {'filter': ws.peopleFilter, if (ws.peopleQuery.trim().isNotEmpty) 'search': ws.peopleQuery.trim()},
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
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
