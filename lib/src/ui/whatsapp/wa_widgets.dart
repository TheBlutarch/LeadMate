import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/repository.dart';
import '../../domain/wa_values.dart';
import '../../models.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../common.dart';

/// Green / amber / red chip for a template's state (docs §5.3).
class TemplateStatusChip extends StatelessWidget {
  const TemplateStatusChip(this.t, {super.key, this.maxWidth = 260});
  final WaTemplate t;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final s = templateStatus(t);
    final (bg, fg) = switch (s.tone) {
      'green' => (const Color(0xFFE6F6EC), const Color(0xFF1F7A44)),
      'amber' => (const Color(0xFFFFF3DF), const Color(0xFF9B651D)),
      _ => (LmColors.dangerBg, LmColors.danger),
    };
    return Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(
        '● ${s.label}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: fg, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// The approved text in a light box.
class TemplateTextBox extends StatelessWidget {
  const TemplateTextBox(this.t, {super.key});
  final WaTemplate t;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: LmColors.bg,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: LmColors.line),
    ),
    child: Text(t.fullText.isEmpty ? '(This template has no text.)' : t.fullText, style: const TextStyle(fontSize: 14, height: 1.45)),
  );
}

/// "Filled automatically: {{teammate_name_auto}} ← Teammate's name"
class AutoSlotsLine extends StatelessWidget {
  const AutoSlotsLine(this.t, {super.key});
  final WaTemplate t;
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    if (t.autoSlots.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        'Filled automatically: ${t.autoSlots.map((s) => '${s.label} ← ${ws.autoField(s.autoField)?.label ?? s.autoField}').join(', ')}',
        style: const TextStyle(fontSize: 13, color: LmColors.muted),
      ),
    );
  }
}

/// One text field per manual slot, or (Advanced) every manual slot as
/// `key=value` lines. Edits [values] in place. Call [ValuesEditorState.commit]
/// before saving: it parses the Advanced text and returns the problems.
class ValuesEditor extends StatefulWidget {
  const ValuesEditor({
    super.key,
    required this.template,
    required this.values,
    this.onChanged,
    this.optional = false,
    this.enabled = true,
    this.warnMissing = false,
  });
  final WaTemplate template;
  final Map<String, String?> values;
  final VoidCallback? onChanged;

  /// Defaults (Settings) may be left empty; values for a send may not.
  final bool optional;
  final bool enabled;

  /// Show missing or invalid values as you go, not only on save. For a saved
  /// setup (the first message), where a re-sync can add a variable (docs §5.4).
  final bool warnMissing;

  @override
  State<ValuesEditor> createState() => ValuesEditorState();
}

class ValuesEditorState extends State<ValuesEditor> {
  bool advanced = false;
  final _fields = <String, TextEditingController>{};
  final _advanced = TextEditingController();
  List<String> errors = [];

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(ValuesEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.template.id != widget.template.id || oldWidget.values != widget.values) {
      errors = [];
      _sync();
    }
  }

  void _sync() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _fields
      ..clear()
      ..addAll({for (final s in widget.template.manualSlots) s.key: TextEditingController(text: widget.values[s.key] ?? '')});
    _advanced.text = advancedText(widget.template, widget.values);
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _advanced.dispose();
    super.dispose();
  }

  /// Applies the Advanced text (if shown). Returns the problems; empty = fine.
  List<String> commit() {
    if (advanced && !_applyAdvanced()) return errors;
    setState(() => errors = _check());
    return errors;
  }

  /// Parses the Advanced text into [ValuesEditor.values]; false (and shows why) if it can't.
  bool _applyAdvanced() {
    final r = parseAdvanced(widget.template, _advanced.text);
    if (r.errors.isNotEmpty) {
      setState(() => errors = r.errors);
      return false;
    }
    widget.values
      ..clear()
      ..addAll(r.values);
    for (final e in r.values.entries) {
      _fields[e.key]?.text = e.value ?? '';
    }
    widget.onChanged?.call();
    return true;
  }

  List<String> _check() {
    if (widget.optional) {
      return widget.template.manualSlots.any((s) => endsInAuto(widget.values[s.key])) ? [autoSuffixError] : [];
    }
    return checkValues(widget.template, widget.values);
  }

  void _setMode(bool adv) {
    if (adv == advanced) return;
    if (!adv && !_applyAdvanced()) return; // stay in Advanced until it parses
    setState(() {
      advanced = adv;
      if (adv) _advanced.text = advancedText(widget.template, widget.values);
      errors = [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = widget.template;
    if (t.slots.isEmpty) return const Muted('This template has no variables.', size: 13);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Variables', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            if (t.manualSlots.isNotEmpty)
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: false, label: Text('Simple')),
                  ButtonSegment(value: true, label: Text('Advanced')),
                ],
                selected: {advanced},
                onSelectionChanged: widget.enabled ? (v) => _setMode(v.first) : null,
              ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.only(top: 6, bottom: 10),
          child: Text(
            'Variables ending in _auto are filled automatically. All others are typed when sending. '
            'This comes from the template’s approved text and can’t be changed here.',
            style: TextStyle(fontSize: 12, color: LmColors.muted),
          ),
        ),
        if (!advanced)
          for (final s in t.slots)
            if (s.isAuto)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    Text('⚡ Automatically: ${ws.autoField(s.autoField)?.label ?? s.autoField}', style: const TextStyle(fontSize: 13)),
                    if (ws.autoField(s.autoField) != null) Muted(ws.autoField(s.autoField)!.description, size: 12),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(s.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    Text('✎ Typed when sending${widget.optional ? ' · default value (optional)' : ''}', style: const TextStyle(fontSize: 13)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _fields[s.key],
                      enabled: widget.enabled,
                      decoration: hint(s.example != null ? 'e.g. ${s.example}' : (s.isMedia ? 'https://…' : null)),
                      onChanged: (v) {
                        widget.values[s.key] = v.trim().isEmpty ? null : v;
                        if (errors.isNotEmpty) setState(() => errors = _check());
                        widget.onChanged?.call();
                      },
                    ),
                  ],
                ),
              )
        else ...[
          TextField(
            controller: _advanced,
            enabled: widget.enabled,
            minLines: 3,
            maxLines: 12,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: hint('price=4,999'),
          ),
          const SizedBox(height: 6),
          Muted(
            'One line per typed variable, as name=value. ${widget.optional ? 'Leave the value empty for no default. ' : ''}'
            'Variables filled automatically aren’t listed.',
            size: 12,
          ),
          const SizedBox(height: 10),
        ],
        for (final e in errors)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(e, style: const TextStyle(color: LmColors.danger, fontSize: 13)),
          ),
        if (errors.isEmpty && widget.warnMissing && !widget.optional)
          for (final e in checkValues(t, widget.values))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                e,
                style: const TextStyle(color: LmColors.overdueFg, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
      ],
    );
  }
}

/// "Preview for [lead ▾]" with the text WhatsApp would show, refreshed 500 ms
/// after the last edit. [values] is read on every refresh; bump [revision] when it changes.
class WaPreviewBox extends StatefulWidget {
  const WaPreviewBox({super.key, required this.template, required this.values, required this.revision, this.leads, this.initialLeadId});
  final WaTemplate template;
  final Map<String, String?> values;
  final int revision;

  /// Leads to pick from (default: the 30 newest).
  final List<Lead>? leads;
  final String? initialLeadId;

  @override
  State<WaPreviewBox> createState() => _WaPreviewBoxState();
}

class _WaPreviewBoxState extends State<WaPreviewBox> {
  String? leadId;
  WaPreview? preview;
  String? error;
  bool loading = false;
  Timer? _debounce;
  int _seq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (leadId != null) return;
    leadId = widget.initialLeadId ?? _leads(WorkspaceScope.read(context)).firstOrNull?.id;
    _refresh(now: true);
  }

  @override
  void didUpdateWidget(WaPreviewBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision || oldWidget.template.id != widget.template.id) _refresh();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  List<Lead> _leads(Workspace ws) {
    if (widget.leads != null) return widget.leads!;
    final all = ws.db.leads.values.toList()..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    return all.take(30).toList();
  }

  void _refresh({bool now = false}) {
    _debounce?.cancel();
    _debounce = Timer(now ? Duration.zero : const Duration(milliseconds: 500), () async {
      final id = leadId;
      if (id == null || !mounted) return;
      final seq = ++_seq;
      setState(() => loading = true);
      try {
        final p = await WorkspaceScope.read(context).repo.preview(widget.template.id, Map.of(widget.values), id);
        if (mounted && seq == _seq) {
          setState(() {
            preview = p;
            error = null;
          });
        }
      } catch (e) {
        if (mounted && seq == _seq) setState(() => error = describeError(e));
      } finally {
        if (mounted && seq == _seq) setState(() => loading = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final leads = _leads(ws);
    if (leads.isEmpty) return const Muted('Add a lead to see a preview.', size: 13);
    final p = preview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LmField(
          label: 'Preview for',
          child: DropdownButtonFormField<String>(
            initialValue: leads.any((l) => l.id == leadId) ? leadId : null,
            isExpanded: true,
            items: [
              for (final l in leads)
                DropdownMenuItem(
                  value: l.id,
                  child: Text(l.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) {
              leadId = v;
              _refresh(now: true);
            },
          ),
        ),
        Notice(
          ai: true,
          child: Opacity(
            opacity: loading ? 0.55 : 1,
            child: Text(
              error ??
                  (p == null
                      ? 'Loading…'
                      : p.ok
                      ? (p.previewText ?? '')
                      : p.errors.join('\n')),
              style: TextStyle(color: error != null || (p != null && !p.ok) ? LmColors.danger : null),
            ),
          ),
        ),
      ],
    );
  }
}

/// Checkbox + label (a CheckboxListTile can't sit on the cards' painted background).
class CheckRow extends StatelessWidget {
  const CheckRow(this.label, {super.key, required this.value, required this.onChanged, this.subtitle});
  final String label;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => onChanged(!value),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Checkbox(value: value, onChanged: (v) => onChanged(v ?? false)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 14)),
                if (subtitle != null) Muted(subtitle!, size: 12),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
