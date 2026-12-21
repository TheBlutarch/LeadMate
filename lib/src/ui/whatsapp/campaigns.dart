import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../data/repository.dart';
import '../../domain/wa_values.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../common.dart';
import '../sheet.dart';
import '../sheets/profile.dart';
import 'wa_widgets.dart';

final _when = DateFormat('EEE d MMM, h:mm a');

String _hour(int h) => DateFormat('h:mm a').format(DateTime(2000, 1, 1, h));

// ============================================================================= wizard

/// Send one WhatsApp template to the selected leads (docs §5.6):
/// template → values → when → review.
class CampaignWizard extends StatefulWidget {
  const CampaignWizard(this.leadIds, {super.key, this.filters = const {}});
  final List<String> leadIds;
  final Map<String, dynamic> filters;
  @override
  State<CampaignWizard> createState() => _CampaignWizardState();
}

class _CampaignWizardState extends State<CampaignWizard> {
  int step = 0;
  String? templateId;
  Map<String, String?> values = {};
  final editor = GlobalKey<ValuesEditorState>();
  int revision = 0;
  String sendMode = 'next_window';
  final at = <String, dynamic>{};
  final name = TextEditingController();
  SendPrefs? prefs;
  CampaignQueueResult? review;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final ws = WorkspaceScope.read(context);
      await ws.loadWhatsApp();
      try {
        final p = await ws.repo.sendPrefs(ws.org!.id);
        if (mounted) setState(() => prefs = p ?? SendPrefs());
      } catch (_) {
        if (mounted) setState(() => prefs = SendPrefs());
      }
    });
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  CampaignDraft _draft(Workspace ws) => CampaignDraft(
    templateId: templateId!,
    values: {for (final e in values.entries) e.key: (e.value ?? '').trim()},
    leadIds: widget.leadIds,
    name: name.text,
    sendMode: sendMode,
    sendAtLocal: sendMode == 'at_time' && at['date'] != null && at['time'] != null ? '${at['date']} ${at['time']}' : null,
    timezone: prefs?.timezone ?? 'Asia/Kolkata',
    filters: widget.filters,
  );

  Future<void> _next(Workspace ws) async {
    setState(() => error = null);
    final t = ws.template(templateId);
    switch (step) {
      case 0:
        if (t == null) return setState(() => error = 'Pick a template.');
        if (name.text.trim().isEmpty) name.text = '${t.name} · ${DateFormat('d MMM').format(DateTime.now())}';
      case 1:
        if ((editor.currentState?.commit() ?? const []).isNotEmpty) return;
      case 2:
        if (sendMode == 'at_time' && (at['date'] == null || at['time'] == null)) return setState(() => error = 'Pick a date and a time.');
        if (name.text.trim().isEmpty) return setState(() => error = 'Give the campaign a name.');
        setState(() {
          busy = true;
          review = null;
        });
        try {
          review = await ws.repo.queueCampaign(_draft(ws), dryRun: true);
        } catch (e) {
          error = describeError(e);
        }
        if (mounted) setState(() => busy = false);
        if (review == null) return;
      case 3:
        return _schedule(ws);
    }
    if (mounted) setState(() => step++);
  }

  Future<void> _schedule(Workspace ws) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await ws.repo.queueCampaign(_draft(ws), dryRun: false);
      showToast('Campaign scheduled.');
      ws.stopSelecting();
      if (r.campaignId != null) Sheets.show(ws, CampaignDetailSheet(r.campaignId!));
    } catch (e) {
      if (mounted) setState(() => error = describeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = ws.template(templateId);
    final n = widget.leadIds.length;
    const titles = ['Choose a template', 'Values', 'When', 'Review'];
    return SheetPage(
      title: titles[step],
      intro: 'Send WhatsApp to $n lead${n == 1 ? '' : 's'} · step ${step + 1} of 4',
      children: [
        ...switch (step) {
          0 => _templates(ws),
          1 => _values(ws, t!),
          2 => _whenStep(),
          _ => _review(ws),
        },
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error!, style: const TextStyle(color: LmColors.danger)),
          ),
      ],
      footer: [
        LmButton.secondary(step == 0 ? 'Cancel' : 'Back', onPressed: () => step == 0 ? Sheets.close() : setState(() => step--)),
        LmButton(
          step == 3 ? 'Schedule ${review?.willSend ?? 0} message${review?.willSend == 1 ? '' : 's'}' : 'Next',
          busy: busy,
          onPressed: step == 3 && (review?.willSend ?? 0) == 0 ? null : () => _next(ws),
        ),
      ],
    );
  }

  List<Widget> _templates(Workspace ws) {
    final list = ws.sendableTemplates;
    if (ws.waTemplates == null) return const [Muted('Loading…')];
    if (list.isEmpty) {
      return [Notice(title: 'No approved templates', body: ws.waError ?? 'Ask an admin to sync templates in Settings → WhatsApp templates.')];
    }
    return [
      RadioGroup<String>(
        groupValue: templateId,
        onChanged: (v) => setState(() {
          templateId = v;
          final t = ws.template(v)!;
          values = Map<String, String?>.from(startingValues(t));
          revision++;
        }),
        child: Column(
          children: [
            for (final t in list) ...[
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                value: t.id,
                title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(categoryLabel(t.category), style: const TextStyle(fontSize: 12)),
              ),
              if (t.id == templateId) TemplateTextBox(t),
            ],
          ],
        ),
      ),
    ];
  }

  List<Widget> _values(Workspace ws, WaTemplate t) {
    final leads = [for (final id in widget.leadIds) ?ws.lead(id)];
    return [
      ValuesEditor(key: editor, template: t, values: values, onChanged: () => setState(() => revision++)),
      AutoSlotsLine(t),
      WaPreviewBox(template: t, values: values, revision: revision, leads: leads.take(30).toList()),
    ];
  }

  List<Widget> _whenStep() {
    final p = prefs;
    final window = p == null ? '' : ' (${_hour(p.startHour)}–${_hour(p.endHour)}, ${p.timezone})';
    return [
      RadioGroup<String>(
        groupValue: sendMode,
        onChanged: (v) => setState(() => sendMode = v ?? sendMode),
        child: Column(
          children: [
            RadioListTile<String>(contentPadding: EdgeInsets.zero, value: 'next_window', title: Text('Next sending window$window')),
            RadioListTile<String>(contentPadding: EdgeInsets.zero, value: 'at_time', title: Text('Pick date and time${p == null ? '' : ' (${p.timezone})'}')),
          ],
        ),
      ),
      if (sendMode == 'at_time')
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: DateTimeFields(data: at, dateKey: 'date', timeKey: 'time', first: WorkspaceScope.read(context).today, onChanged: () => setState(() {})),
        ),
      LmField(
        label: 'Campaign name',
        child: TextField(controller: name, maxLength: 120),
      ),
    ];
  }

  List<Widget> _review(Workspace ws) {
    final r = review;
    if (r == null) return const [Muted('Checking…')];
    final sk = r.skipped;
    return [
      Text(
        '${r.willSend} message${r.willSend == 1 ? '' : 's'} will be sent ${sendMode == 'next_window' ? 'from' : 'at'} ${_when.format(r.sendAt)}',
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      Muted('Skipped: ${sk['no_phone'] ?? 0} no phone number · ${sk['do_not_call'] ?? 0} do not call · ${sk['missing_value'] ?? 0} missing values', size: 13),
      if (sendMode == 'next_window') const Muted('Times are shown in this device’s timezone.', size: 12),
      const SubHeading('Preview'),
      if (r.previews.isEmpty) const Muted('Nobody can be messaged.', size: 13),
      for (final p in r.previews)
        Notice(
          ai: true,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${p.leadName}\n',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(text: p.text),
              ],
            ),
          ),
        ),
    ];
  }
}

// ============================================================================= list

String campaignStatusLabel(String s) => switch (s) {
  'scheduled' => 'Scheduled',
  'sending' => 'Sending',
  'completed' => 'Completed',
  'cancelled' => 'Cancelled',
  _ => s,
};

String statsLine(WaCampaignStats? s) =>
    s == null ? '' : '${s.sent} sent · ${s.delivered} delivered · ${s.read} read · ${s.replied} replied · ${s.failed} failed';

/// Every campaign, newest first (docs §5.7). Everyone sees all campaigns.
class CampaignsSheet extends StatefulWidget {
  const CampaignsSheet({super.key});
  @override
  State<CampaignsSheet> createState() => _CampaignsSheetState();
}

class _CampaignsSheetState extends State<CampaignsSheet> {
  List<WaCampaign>? list;
  Map<String, WaCampaignStats> stats = {};
  String? error;
  int _version = -1;

  Future<void> _load(Workspace ws) async {
    try {
      await ws.loadWhatsApp();
      final r = await Future.wait<dynamic>([ws.repo.campaigns(), ws.repo.campaignStats()]);
      if (!mounted) return;
      setState(() {
        list = r[0] as List<WaCampaign>;
        stats = r[1] as Map<String, WaCampaignStats>;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    if (_version != ws.waVersion) {
      _version = ws.waVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load(ws));
    }
    return SheetPage(
      title: 'WhatsApp campaigns',
      intro: 'To send one, tap Select on People, pick leads and press Send WhatsApp.',
      children: [
        if (error != null) Notice(title: 'Couldn’t load campaigns', body: error),
        if (list == null && error == null) const Muted('Loading…'),
        if (list != null && list!.isEmpty) const EmptyBox('No campaigns yet.'),
        for (final c in list ?? const <WaCampaign>[])
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: CardBox(
              onTap: () => Sheets.show(ws, CampaignDetailSheet(c.id)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      Pill(campaignStatusLabel(stats[c.id]?.status ?? (c.cancelledAt != null ? 'cancelled' : 'scheduled'))),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Muted('${ws.template(c.templateId)?.name ?? 'Template'} · by ${ws.nameOf(c.createdBy)} · ${_when.format(c.sendAt)}', size: 12),
                  Muted(statsLine(stats[c.id]), size: 12),
                ],
              ),
            ),
          ),
      ],
      footer: const [LmButton.secondary('Close', onPressed: Sheets.close)],
    );
  }
}

// ============================================================================= detail

class CampaignDetailSheet extends StatefulWidget {
  const CampaignDetailSheet(this.campaignId, {super.key});
  final String campaignId;
  @override
  State<CampaignDetailSheet> createState() => _CampaignDetailSheetState();
}

class _CampaignDetailSheetState extends State<CampaignDetailSheet> {
  WaCampaign? c;
  WaCampaignStats? stats;
  List<WaMessage> messages = [];
  String? error;
  bool busy = false;
  int _version = -1;

  Future<void> _load(Workspace ws) async {
    try {
      await ws.loadWhatsApp();
      final r = await Future.wait<dynamic>([ws.repo.campaigns(), ws.repo.campaignStats(), ws.repo.campaignMessages(widget.campaignId)]);
      if (!mounted) return;
      setState(() {
        c = (r[0] as List<WaCampaign>).where((x) => x.id == widget.campaignId).firstOrNull;
        stats = (r[1] as Map<String, WaCampaignStats>)[widget.campaignId];
        messages = (r[2] as List<WaMessage>)..sort((a, b) => (ws.lead(a.leadId)?.name ?? '').compareTo(ws.lead(b.leadId)?.name ?? ''));
        error = c == null ? 'Campaign not found.' : null;
      });
    } catch (e) {
      if (mounted) setState(() => error = describeError(e));
    }
  }

  Future<void> _cancel(Workspace ws) async {
    final n = stats?.scheduled ?? 0;
    if (!await confirm('Cancel $n scheduled message${n == 1 ? '' : 's'}?', ok: 'Cancel messages', danger: true)) return;
    setState(() => busy = true);
    try {
      final done = await ws.repo.cancelCampaign(widget.campaignId);
      showToast('$done message${done == 1 ? '' : 's'} cancelled.');
      await _load(ws);
    } catch (e) {
      showToast(describeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    if (_version != ws.waVersion) {
      _version = ws.waVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load(ws));
    }
    final c = this.c;
    final canCancel = c != null && (stats?.scheduled ?? 0) > 0 && (c.createdBy == ws.me.id || ws.isAdmin);
    return SheetPage(
      title: c?.name ?? 'Campaign',
      intro: c == null
          ? null
          : '${ws.template(c.templateId)?.name ?? 'Template'} · by ${ws.nameOf(c.createdBy)} · ${_when.format(c.sendAt)}'
                '${stats != null ? ' · ${campaignStatusLabel(stats!.status)}' : ''}',
      children: [
        if (error != null) Notice(body: error),
        if (c == null && error == null) const Muted('Loading…'),
        if (c != null) ...[
          Notice(
            title: statsLine(stats),
            body: [
              if (c.variableValues.isNotEmpty) 'Values: ${c.variableValues.entries.map((e) => '${e.key}: ${e.value}').join(', ')}',
              if (c.skipped.values.any((v) => v > 0))
                'Skipped when scheduled: ${c.skipped['no_phone'] ?? 0} no phone · ${c.skipped['do_not_call'] ?? 0} do not call · ${c.skipped['missing_value'] ?? 0} missing values',
            ].join('\n'),
          ),
          const SubHeading('Messages'),
          for (final m in messages)
            InkWell(
              onTap: () => showProfile(ws, m.leadId),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(ws.lead(m.leadId)?.name ?? 'Deleted lead', style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        Text(
                          '${waStatusLabel(m.status)}${m.repliedAt != null ? ' · replied' : ''}',
                          style: TextStyle(fontSize: 12, color: m.status == 'failed' ? LmColors.danger : LmColors.muted),
                        ),
                      ],
                    ),
                    if (m.rendered != null && m.valuesShown.isNotEmpty) Muted(m.valuesShown.entries.map((e) => '${e.key}: ${e.value}').join(' · '), size: 12),
                    if (m.errorMessage != null && m.status == 'failed') Text(m.errorMessage!, style: const TextStyle(fontSize: 12, color: LmColors.danger)),
                  ],
                ),
              ),
            ),
        ],
      ],
      footer: [
        LmButton.secondary('All campaigns', onPressed: () => Sheets.show(ws, const CampaignsSheet())),
        if (canCancel) LmButton('Cancel remaining', busy: busy, kind: BtnKind.danger, onPressed: () => _cancel(ws)),
      ],
    );
  }
}

String waStatusLabel(String s) => switch (s) {
  'scheduled' => 'Scheduled',
  'pending' => 'Sending',
  'sent' => 'Sent',
  'delivered' => 'Delivered',
  'read' => 'Read',
  'failed' => 'Failed',
  'cancelled' => 'Cancelled',
  _ => s,
};
