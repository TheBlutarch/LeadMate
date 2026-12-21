import 'package:flutter/material.dart';

import '../../data/repository.dart';
import '../../domain/wa_values.dart';
import '../../state/workspace.dart';
import '../../theme.dart';
import '../common.dart';
import '../sheet.dart';
import 'wa_widgets.dart';

/// One template: its approved text, which variables are filled automatically,
/// the admins' defaults for the others, a preview, and "Hide from LeadMate" (docs §5.3).
class TemplateSheet extends StatefulWidget {
  const TemplateSheet(this.templateId, {super.key});
  final String templateId;
  @override
  State<TemplateSheet> createState() => _TemplateSheetState();
}

class _TemplateSheetState extends State<TemplateSheet> {
  final editor = GlobalKey<ValuesEditorState>();
  Map<String, String?>? defaults;
  bool hidden = false;
  int revision = 0;
  bool busy = false;
  String? error;

  Future<void> _save(Workspace ws) async {
    final t = ws.template(widget.templateId)!;
    if ((editor.currentState?.commit() ?? const []).isNotEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ws.repo.saveTemplateSettings(t.id, {for (final s in t.manualSlots) s.key: defaults![s.key]}, hidden: hidden);
      await ws.loadWhatsApp(force: true);
      showToast('Template settings saved.');
      Sheets.close();
    } catch (e) {
      if (mounted) setState(() => error = describeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final t = ws.template(widget.templateId);
    if (t == null) {
      return const SheetPage(
        title: 'Template not found',
        children: [Muted('It may have been removed by the last sync.')],
        footer: [LmButton.secondary('Close', onPressed: Sheets.close)],
      );
    }
    if (defaults == null) {
      defaults = {for (final s in t.manualSlots) s.key: t.defaults[s.key]};
      hidden = t.hidden;
    }
    final admin = ws.isAdmin;
    return SheetPage(
      title: t.name,
      intro: [t.language, categoryLabel(t.category)].where((x) => x.isNotEmpty).join(' · '),
      children: [
        Align(alignment: Alignment.centerLeft, child: TemplateStatusChip(t, maxWidth: 520)),
        const SizedBox(height: 12),
        if (!t.supported) Notice(title: 'Can’t be sent from LeadMate', body: t.unsupportedReason),
        TemplateTextBox(t),
        ValuesEditor(key: editor, template: t, values: defaults!, optional: true, enabled: admin, onChanged: () => setState(() => revision++)),
        const SizedBox(height: 8),
        if (t.fullText.isNotEmpty) WaPreviewBox(template: t, values: defaults!, revision: revision),
        if (admin)
          CheckRow(
            'Hide from LeadMate',
            subtitle: 'For templates LeadMate shouldn’t send, like booking confirmations.',
            value: hidden,
            onChanged: (v) => setState(() => hidden = v),
          ),
        if (!admin) const Muted('Only admins can change defaults.', size: 13),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(error!, style: const TextStyle(color: LmColors.danger)),
          ),
      ],
      footer: [
        const LmButton.secondary('Close', onPressed: Sheets.close),
        if (admin) LmButton('Save', busy: busy, onPressed: () => _save(ws)),
      ],
    );
  }
}
