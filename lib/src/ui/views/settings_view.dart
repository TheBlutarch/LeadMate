import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../data/repository.dart';
import '../../domain/templates.dart';
import '../../domain/wa_values.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../../util/contact.dart';
import '../../util/dates.dart';
import '../common.dart';
import '../home_shell.dart';
import '../sheet.dart';
import '../whatsapp/template_sheet.dart';
import '../whatsapp/wa_widgets.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    return PageBody(
      children: [
        const PageTitle(eyebrow: 'SETUP', title: 'Settings'),
        const _AccountCard(),
        const _TeamCard(),
        const _ContextCard(),
        const _TextingCard(),
        const _TemplatesCard(),
        if (ws.isAdmin) const _IntakeCard(),
        _Card(
          title: 'Call scripts',
          text: 'Anything you type into a SAY box during a call is kept for the whole team and reused on every later call.',
          children: [
            Text(
              ws.org!.scripts.isEmpty
                  ? 'No script edits yet.'
                  : '${ws.org!.scripts.length} script block${ws.org!.scripts.length == 1 ? ' has' : 's have'} been edited.',
              style: const TextStyle(fontSize: 13, color: LmColors.muted),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: LmButton.secondary(
                'Reset call scripts',
                onPressed: () async {
                  if (await confirm('Reset every edited SAY box in the call scripts to the original wording?', ok: 'Reset')) ws.resetScripts();
                },
              ),
            ),
          ],
        ),
        if (kDebugMode) const _DevCard(),
        const _Card(
          subtle: true,
          title: 'How LeadMate works',
          text:
              'Your team’s leads, calls and tasks are saved to LeadMate’s cloud database and update live on everyone’s devices. '
              'Overdue tasks stay on Today until they are completed or rescheduled.',
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, this.text, this.children = const [], this.subtle = false});
  final String title;
  final String? text;
  final List<Widget> children;
  final bool subtle;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: subtle ? LmColors.subtleCard : Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: LmColors.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        if (text != null)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 14),
            child: Text(text!, style: const TextStyle(fontSize: 13, color: LmColors.muted, height: 1.45)),
          )
        else
          const SizedBox(height: 14),
        ...children,
      ],
    ),
  );
}

// ----------------------------------------------------------------------------- account

class _AccountCard extends StatefulWidget {
  const _AccountCard();
  @override
  State<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<_AccountCard> {
  TextEditingController? name;

  @override
  void dispose() {
    name?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    name ??= TextEditingController(text: ws.me.fullName);
    return _Card(
      title: 'Your account',
      text: '${ws.me.email} · ${ws.me.isAdmin ? 'Admin' : 'Member'} of ${ws.org!.name}. Your first name is used in the call scripts.',
      children: [
        LmField(
          label: 'Your name',
          child: TextField(controller: name),
        ),
        Row(
          children: [
            Expanded(
              child: LmButton.secondary(
                'Sign out',
                onPressed: () async {
                  if (await confirm('Sign out of LeadMate on this device?', ok: 'Sign out')) ws.signOut();
                },
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: LmButton(
                'Save name',
                onPressed: () {
                  if (name!.text.trim().isEmpty) return showToast('Enter your name.');
                  ws.saveMyName(name!.text);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------------------- team

class _TeamCard extends StatefulWidget {
  const _TeamCard();
  @override
  State<_TeamCard> createState() => _TeamCardState();
}

class _TeamCardState extends State<_TeamCard> {
  List<Invitation> invites = [];
  List<ActivityEntry>? activity;
  final email = TextEditingController();
  String role = 'member';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    email.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final ws = WorkspaceScope.read(context);
    try {
      final a = await ws.repo.activity();
      final i = ws.isAdmin ? await ws.repo.invitations() : <Invitation>[];
      if (mounted) {
        setState(() {
          activity = a;
          invites = i;
        });
      }
    } catch (e) {
      if (mounted) setState(() => activity = const []);
    }
  }

  Future<void> _guard(Future<void> Function() f, String ok) async {
    setState(() => busy = true);
    try {
      await f();
      showToast(ok);
      if (!mounted) return;
      await WorkspaceScope.read(context).reload();
      await _load();
    } catch (e) {
      showToast(describeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final team = ws.members.where((m) => !m.isSystem).toList();
    return _Card(
      title: 'Team',
      text: ws.isAdmin
          ? 'Invite people by email. They join by signing in with that address (Google or email) — no link to click.'
          : 'Everyone in ${ws.org!.name}. Ask an admin to invite someone new.',
      children: [
        for (final m in team)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(
              children: [
                Avatar(m.fullName, size: 32, highlight: m.id == ws.me.id),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${m.fullName}${m.id == ws.me.id ? ' (you)' : ''}',
                        style: TextStyle(fontWeight: FontWeight.w600, color: m.isActive ? LmColors.ink : LmColors.muted),
                      ),
                      Text(
                        '${m.email} · ${m.role == 'admin' ? 'Admin' : 'Member'}${m.isActive ? '' : ' · deactivated'}',
                        style: const TextStyle(fontSize: 12, color: LmColors.muted),
                      ),
                    ],
                  ),
                ),
                if (ws.isAdmin && m.id != ws.me.id)
                  PopupMenuButton<String>(
                    enabled: !busy,
                    onSelected: (v) => _guard(
                      () => ws.repo.updateMember(
                        m.id,
                        role: v == 'admin'
                            ? 'admin'
                            : v == 'member'
                            ? 'member'
                            : m.role,
                        isActive: v == 'deactivate'
                            ? false
                            : v == 'activate'
                            ? true
                            : m.isActive,
                      ),
                      'Saved.',
                    ),
                    itemBuilder: (_) => [
                      if (m.role != 'admin') const PopupMenuItem(value: 'admin', child: Text('Make admin')),
                      if (m.role == 'admin') const PopupMenuItem(value: 'member', child: Text('Make member')),
                      if (m.isActive) const PopupMenuItem(value: 'deactivate', child: Text('Deactivate')),
                      if (!m.isActive) const PopupMenuItem(value: 'activate', child: Text('Reactivate')),
                    ],
                  ),
              ],
            ),
          ),
        if (ws.isAdmin) ...[
          const SubHeading('Invite someone'),
          TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: hint('name@clinic.com')),
          const SizedBox(height: 9),
          OptionRow(options: const ['member', 'admin'], value: role, onChanged: (v) => setState(() => role = v)),
          const SizedBox(height: 9),
          LmButton(
            'Send invite',
            busy: busy,
            onPressed: () {
              final e = email.text.trim();
              if (!looksLikeEmail(e)) return showToast('Enter a valid email address.');
              _guard(() async {
                await ws.repo.invite(e, role);
                email.clear();
              }, 'Invited $e. They can sign in now.');
            },
          ),
          if (invites.isNotEmpty) ...[
            const SubHeading('Pending invitations'),
            for (final i in invites)
              Row(
                children: [
                  Expanded(
                    child: Text('${i.email} · ${i.role} · expires ${ymd(i.expiresAt)}', style: const TextStyle(fontSize: 13, color: LmColors.muted)),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _guard(() => ws.repo.revokeInvitation(i.id), 'Invitation withdrawn.'),
                    child: const Text('Withdraw'),
                  ),
                ],
              ),
          ],
        ],
        const SubHeading('Recent activity'),
        if (activity == null) const Muted('Loading…', size: 13),
        if (activity != null && activity!.isEmpty) const Muted('Nothing yet.', size: 13),
        for (final a in activity ?? const <ActivityEntry>[])
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Avatar(ws.member(a.userId)?.fullName ?? '?', size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: const TextStyle(fontSize: 13, height: 1.35),
                      children: [
                        TextSpan(
                          text: ws.nameOf(a.userId),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        TextSpan(text: ' · ${a.description}\n'),
                        TextSpan(
                          text: relativeTime(a.createdAt, DateTime.now()),
                          style: const TextStyle(fontSize: 11, color: LmColors.muted),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (activity != null)
          Align(
            alignment: Alignment.centerLeft,
            child: LinkAction('Refresh', onTap: _load),
          ),
      ],
    );
  }
}

// ----------------------------------------------------------------------------- business context

class _ContextCard extends StatefulWidget {
  const _ContextCard();
  @override
  State<_ContextCard> createState() => _ContextCardState();
}

class _ContextCardState extends State<_ContextCard> {
  TextEditingController? c;
  @override
  void dispose() {
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    c ??= TextEditingController(text: ws.org!.businessContext);
    return _Card(
      title: 'Your business context',
      text: 'This is included in every AI prompt. It is shared by the whole team.',
      children: [
        TextField(controller: c, minLines: 5, maxLines: 12, decoration: hint('What you sell, ideal customer, your tone, important offers…')),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: LmButton('Save context', onPressed: () => ws.saveBusinessContext(c!.text)),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------------------- texting

class _TextingCard extends StatefulWidget {
  const _TextingCard();
  @override
  State<_TextingCard> createState() => _TextingCardState();
}

class _TextingCardState extends State<_TextingCard> {
  TextEditingController? cc, days;
  final tpl = <String, TextEditingController>{};

  void _fill(Workspace ws) {
    cc = TextEditingController(text: ws.org!.countryCode);
    days = TextEditingController(text: '${ws.org!.reengageDays}');
    for (final k in templateLabels.keys) {
      tpl[k] = TextEditingController(text: templateText(k, ws.org!.templates));
    }
  }

  @override
  void dispose() {
    cc?.dispose();
    days?.dispose();
    for (final c in tpl.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    if (cc == null) _fill(ws);
    return _Card(
      title: 'Texting',
      text:
          'WhatsApp and SMS buttons add the country code to 10-digit numbers. Leads marked Not interested, Can’t afford or No response '
          'get a re-engage text after the set number of days (0 turns it off).',
      children: [
        Row(
          children: [
            Expanded(
              child: LmField(
                label: 'Country code',
                child: TextField(controller: cc, keyboardType: TextInputType.number, decoration: hint('91')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: LmField(
                label: 'Re-engage after (days)',
                child: TextField(controller: days, keyboardType: TextInputType.number),
              ),
            ),
          ],
        ),
        const Text('Message templates', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const Padding(
          padding: EdgeInsets.only(top: 6, bottom: 12),
          child: Text(
            'Use {name}, {product} and {when} (demo date). Each text can still be edited before sending.',
            style: TextStyle(fontSize: 13, color: LmColors.muted),
          ),
        ),
        for (final e in templateLabels.entries)
          LmField(
            label: e.value,
            child: TextField(controller: tpl[e.key], minLines: 2, maxLines: 6, style: const TextStyle(fontSize: 13)),
          ),
        Row(
          children: [
            Expanded(
              child: LmButton.secondary(
                'Reset templates',
                onPressed: () async {
                  if (!await confirm('Reset all message templates to the defaults?', ok: 'Reset')) return;
                  await ws.resetTemplates();
                  setState(() => _fill(ws));
                },
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: LmButton(
                'Save texting settings',
                onPressed: () {
                  final custom = <String, String>{
                    for (final e in tpl.entries)
                      if (e.value.text.trim().isNotEmpty && e.value.text.trim() != defaultTemplates[e.key]) e.key: e.value.text.trim(),
                  };
                  ws.saveTexting(
                    countryCode: cc!.text.replaceAll(RegExp(r'\D'), ''),
                    reengageDays: (int.tryParse(days!.text.trim()) ?? 0).clamp(0, 3650),
                    templates: custom,
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------------------- WhatsApp templates

class _TemplatesCard extends StatefulWidget {
  const _TemplatesCard();
  @override
  State<_TemplatesCard> createState() => _TemplatesCardState();
}

class _TemplatesCardState extends State<_TemplatesCard> {
  bool showAll = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) WorkspaceScope.read(context).loadWhatsApp();
    });
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final all = ws.waTemplates;
    final shown = (all ?? const []).where((t) => showAll || (!t.hidden && t.removedAt == null)).toList();
    final sync = ws.lastSync;
    final syncLine = sync == null
        ? 'Never synced'
        : sync.running
        ? 'Syncing…'
        : sync.error != null
        ? 'Last sync failed ${relativeTime(sync.completedAt!, DateTime.now())}: ${sync.error}'
        : 'Synced ${relativeTime(sync.completedAt!, DateTime.now())}: ${sync.summary}';
    return _Card(
      title: 'WhatsApp templates',
      text: 'The templates approved for your WhatsApp number. They are used for the first message to website leads and for campaigns.',
      children: [
        Row(
          children: [
            Expanded(
              child: Text(syncLine, style: TextStyle(fontSize: 13, color: sync?.error != null && !(sync?.running ?? false) ? LmColors.danger : LmColors.muted)),
            ),
            if (ws.isAdmin) ...[
              const SizedBox(width: 9),
              LmButton.secondary('Sync now', small: true, busy: sync?.running ?? false, onPressed: ws.requestTemplateSync),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (all == null) const Muted('Loading…', size: 13),
        if (ws.waError != null) Notice(title: 'Templates aren’t available', body: ws.waError),
        if (all != null && ws.waError == null && shown.isEmpty)
          Muted(ws.isAdmin ? 'No templates yet. Press Sync now to fetch them.' : 'No templates yet. Ask an admin to sync them.', size: 13),
        for (final t in shown)
          InkWell(
            onTap: () => Sheets.show(ws, TemplateSheet(t.id)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${t.title}${t.hidden ? ' · hidden' : ''}',
                          style: TextStyle(fontWeight: FontWeight.w600, color: t.hidden || t.removedAt != null ? LmColors.muted : LmColors.ink),
                        ),
                        if (t.category != null) Text(categoryLabel(t.category), style: const TextStyle(fontSize: 12, color: LmColors.muted)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  TemplateStatusChip(t, maxWidth: 190),
                ],
              ),
            ),
          ),
        if (all != null && all.any((t) => t.hidden || t.removedAt != null))
          CheckRow('Show hidden and deleted templates', value: showAll, onChanged: (v) => setState(() => showAll = v)),
      ],
    );
  }
}

// ----------------------------------------------------------------------------- website form + WhatsApp (admins)

class _IntakeCard extends StatefulWidget {
  const _IntakeCard();
  @override
  State<_IntakeCard> createState() => _IntakeCardState();
}

class _IntakeCardState extends State<_IntakeCard> {
  bool loaded = false;
  IntakeSettings? s;
  SendPrefs p = SendPrefs();
  final tz = TextEditingController();
  final followDays = TextEditingController(), cc = TextEditingController();
  bool busy = false;

  // The first WhatsApp message (whatsapp_automations, trigger form_lead_created).
  WaAutomation auto = WaAutomation();
  Map<String, String?> values = {};
  final editor = GlobalKey<ValuesEditorState>();
  int revision = 0;
  String? autoError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    for (final c in [tz, followDays, cc]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final ws = WorkspaceScope.read(context);
    try {
      final i = await ws.repo.intakeSettings(ws.org!.id);
      final prefs = await ws.repo.sendPrefs(ws.org!.id);
      await ws.loadWhatsApp();
      WaAutomation? a;
      try {
        a = await ws.repo.automation('form_lead_created');
      } catch (e) {
        autoError = describeError(e); // before migration 10
      }
      final system = ws.members.where((m) => m.isSystem);
      final si =
          i ?? (system.isEmpty ? null : IntakeSettings(defaultAssigneeId: ws.me.id, systemUserId: system.first.id, defaultCountryCode: ws.org!.countryCode));
      if (!mounted) return;
      setState(() {
        s = si;
        p = prefs ?? SendPrefs();
        auto = a ?? WaAutomation(enabled: si?.initialMessageEnabled ?? true);
        _pickTemplate(ws, auto.templateId, keep: auto.variableValues);
        followDays.text = '${si?.followUpDays ?? 0}';
        cc.text = si?.defaultCountryCode ?? '91';
        tz.text = p.timezone;
        loaded = true;
      });
    } catch (e) {
      if (mounted) setState(() => loaded = true);
      showToast('Could not load form settings: ${describeError(e)}');
    }
  }

  /// Chooses the first-message template; its value fields start from the
  /// template's defaults (or what was saved for it).
  void _pickTemplate(Workspace ws, String? id, {Map<String, String>? keep}) {
    auto.templateId = id;
    final t = ws.template(id);
    values = t == null ? {} : Map<String, String?>.from(startingValues(t, keep));
    revision++;
  }

  Future<void> _save(Workspace ws) async {
    final x = s!;
    final t = ws.template(auto.templateId);
    if (t != null && auto.enabled && (editor.currentState?.commit() ?? const []).isNotEmpty) {
      return showToast('Fix the first message’s values first.');
    }
    x
      ..followUpDays = (int.tryParse(followDays.text.trim()) ?? 0).clamp(0, 30)
      ..defaultCountryCode = cc.text.replaceAll(RegExp(r'\D'), '').isEmpty ? '91' : cc.text.replaceAll(RegExp(r'\D'), '');
    p.timezone = tz.text.trim().isEmpty ? 'Asia/Kolkata' : tz.text.trim();
    if (p.startHour >= p.endHour) return showToast('The sending window must start before it ends.');
    setState(() => busy = true);
    try {
      await ws.repo.saveIntakeSettings(ws.org!.id, x);
      await ws.repo.saveSendPrefs(ws.org!.id, p);
      if (autoError == null) {
        auto.variableValues = t == null
            ? {}
            : {
                for (final sl in t.manualSlots)
                  if ((values[sl.key] ?? '').trim().isNotEmpty) sl.key: values[sl.key]!.trim(),
              };
        await ws.repo.saveAutomation(ws.org!.id, auto);
      }
      showToast('Website form settings saved.');
    } catch (e) {
      showToast('Not saved: ${describeError(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// "First WhatsApp message to new website leads" (docs §5.4).
  Widget _firstMessage(Workspace ws) {
    final t = ws.template(auto.templateId);
    final choices = [...ws.sendableTemplates, if (t != null && !t.isSendable) t];
    final formLeads = ws.db.leads.values.where((l) => l.fromWebsiteForm).toList()
      ..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    final legacy = s?.initialTemplateName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('First WhatsApp message to new website leads', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            Switch(
              value: auto.enabled,
              activeThumbColor: Colors.white,
              activeTrackColor: LmColors.brand,
              onChanged: autoError != null ? null : (v) => setState(() => auto.enabled = v),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (autoError != null) Notice(title: 'Not available yet', body: 'WhatsApp templates aren’t set up in the database yet ($autoError).'),
        if (autoError == null) ...[
          LmField(
            label: 'Template',
            child: DropdownButtonFormField<String?>(
              key: ValueKey('first-${auto.templateId}-${choices.length}'),
              initialValue: auto.templateId,
              isExpanded: true,
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('None')),
                for (final c in choices)
                  DropdownMenuItem<String?>(
                    value: c.id,
                    child: Text(c.title, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => _pickTemplate(ws, v)),
            ),
          ),
          if (t == null && auto.enabled && legacy != null)
            Notice(
              body:
                  'Still using the old setting: template $legacy (${s!.initialTemplateLanguage}) with ${s!.initialTemplateParams.join(', ')}. '
                  'Pick a template here to replace it.',
            ),
          if (t == null && auto.enabled && legacy == null) const Notice(body: 'No template chosen, so no first message is sent.'),
          if (t != null && !t.isSendable) Notice(title: 'This template can’t be sent (${templateStatus(t).label})', body: 'No first message is being sent.'),
          if (t != null) ...[
            ValuesEditor(key: editor, template: t, values: values, warnMissing: auto.enabled, onChanged: () => setState(() => revision++)),
            AutoSlotsLine(t),
            WaPreviewBox(template: t, values: values, revision: revision, leads: formLeads.isEmpty ? null : formLeads.take(30).toList()),
          ],
        ],
        const SizedBox(height: 6),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    const days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    return _Card(
      title: 'Website form & WhatsApp',
      text:
          'New enquiries from the website form become leads automatically, get a first call task and — if a template is chosen — '
          'an automatic WhatsApp message straight away. Campaigns go out in the sending window below.',
      children: [
        if (!loaded) const Muted('Loading…', size: 13),
        if (loaded && s == null)
          const Notice(title: 'Not set up yet', body: 'Create the “MedCortico Bot” system user first (docs/production-setup.md, step 3), then come back here.'),
        if (loaded && s != null) ...[
          LmField(
            label: 'New form leads go to',
            child: DropdownButtonFormField<String>(
              initialValue: ws.people.any((m) => m.id == s!.defaultAssigneeId) ? s!.defaultAssigneeId : null,
              isExpanded: true,
              items: [for (final m in ws.people) DropdownMenuItem(value: m.id, child: Text(m.fullName))],
              onChanged: (v) => s!.defaultAssigneeId = v ?? s!.defaultAssigneeId,
            ),
          ),
          Row(
            children: [
              Expanded(
                child: LmField(
                  label: 'First call after (days)',
                  child: TextField(controller: followDays, keyboardType: TextInputType.number),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: LmField(
                  label: 'Default country code',
                  child: TextField(controller: cc, keyboardType: TextInputType.number),
                ),
              ),
            ],
          ),
          _firstMessage(ws),
          const Text('Sending window', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Muted('For campaigns. The first message to a new enquiry is not held for it.', size: 13),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _HourPick('From', p.startHour, (v) => setState(() => p.startHour = v))),
              const SizedBox(width: 10),
              Expanded(child: _HourPick('Until', p.endHour, (v) => setState(() => p.endHour = v))),
            ],
          ),
          LmField(
            label: 'Timezone',
            child: TextField(controller: tz, decoration: hint('Asia/Kolkata')),
          ),
          LmField(
            label: 'Days',
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < 7; i++)
                  OptionChip(
                    days[i],
                    selected: p.allowedDays == null || p.allowedDays!.contains(i),
                    onTap: () => setState(() {
                      final cur = (p.allowedDays ?? List.generate(7, (d) => d)).toSet();
                      cur.contains(i) ? cur.remove(i) : cur.add(i);
                      p.allowedDays = cur.length == 7 || cur.isEmpty ? null : (cur.toList()..sort());
                    }),
                  ),
              ],
            ),
          ),
          LmButton('Save form settings', busy: busy, onPressed: () => _save(ws)),
        ],
      ],
    );
  }
}

class _HourPick extends StatelessWidget {
  const _HourPick(this.label, this.value, this.onChanged);
  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => LmField(
    label: label,
    child: DropdownButtonFormField<int>(
      initialValue: value,
      isExpanded: true,
      items: [for (var h = 0; h < 24; h++) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}:00'))],
      onChanged: (v) => onChanged(v ?? value),
    ),
  );
}

// ----------------------------------------------------------------------------- developer

class _DevCard extends StatelessWidget {
  const _DevCard();
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    return _Card(
      subtle: true,
      title: 'Developer options',
      text: 'Debug builds only. Set a simulated today date to test overdue and upcoming follow-ups. Clear it to use the real date.',
      children: [
        LmField(
          label: 'Simulated today',
          child: DateField(value: ws.devDate, clearable: true, hintText: 'Real date', onChanged: ws.setDevDate),
        ),
      ],
    );
  }
}
