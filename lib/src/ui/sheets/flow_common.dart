import 'package:flutter/material.dart';

import '../../domain/engine.dart';
import '../../domain/statuses.dart';
import '../../state/workspace.dart';
import '../common.dart';
import '../sheet.dart';
import 'task_sheets.dart';

/// Save a recorded call/conversation, then show the "Interaction saved" review.
Future<void> saveAndReview(Workspace ws, String leadId, void Function(Engine e) save) async {
  if (await act(ws, save, close: false)) Sheets.show(ws, InteractionReview(leadId));
}

/// "Text them tomorrow": added next to the outcome of every call form; it only
/// takes effect when the call is saved.
class TextTomorrowToggle extends StatelessWidget {
  const TextTomorrowToggle({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 7),
    child: Align(
      alignment: Alignment.centerLeft,
      child: OptionChip(
        '${value ? '✓ ' : ''}Text them tomorrow',
        selected: value,
        onTap: () {
          onChanged(!value);
          showToast(!value ? 'A check-in text will be added for tomorrow when you save.' : 'Tomorrow’s check-in text removed.');
        },
      ),
    ),
  );
}

/// Labelled option row bound to a map entry.
class MapOptions extends StatelessWidget {
  const MapOptions(this.label, this.data, this.keyName, this.options, {super.key, required this.onChanged, this.trailing});
  final String? label;
  final Map<String, dynamic> data;
  final String keyName;
  final List<String> options;
  final VoidCallback onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final row = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionRow(
          options: options,
          value: data[keyName] as String?,
          onChanged: (v) {
            data[keyName] = v;
            onChanged();
          },
        ),
        ?trailing,
      ],
    );
    return label == null ? Padding(padding: const EdgeInsets.only(bottom: 13), child: row) : LmField(label: label!, child: row);
  }
}

class NotesField extends StatelessWidget {
  const NotesField(this.data, {super.key, this.keyName = 'notes'});
  final Map<String, dynamic> data;
  final String keyName;
  @override
  Widget build(BuildContext context) => LmField(
    label: 'Additional Notes',
    child: MapTextField(data, keyName, lines: 3, hint: 'Requirements, objections, preferences, or context'),
  );
}

class InteractionReview extends StatefulWidget {
  const InteractionReview(this.leadId, {super.key});
  final String leadId;
  @override
  State<InteractionReview> createState() => _InteractionReviewState();
}

class _InteractionReviewState extends State<InteractionReview> {
  TextEditingController? notes;

  @override
  void dispose() {
    notes?.dispose();
    super.dispose();
  }

  Future<void> _saveNotes(Workspace ws, String id, String original) async {
    if (notes!.text.trim() == original.trim()) return;
    await ws.run((e) => e.editInteractionSummary(widget.leadId, id, notes!.text));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final l = ws.lead(widget.leadId);
    final hist = ws.interactionsOf(widget.leadId);
    if (l == null || hist.isEmpty) return const SizedBox.shrink();
    final x = hist.last;
    notes ??= TextEditingController(text: x.summary);
    final next = ws.openTasksFor(l.id);
    return SheetPage(
      title: 'Interaction saved',
      intro: 'Review or edit the notes, then return to Today.',
      children: [
        LmField(
          label: 'Notes',
          child: TextField(controller: notes, minLines: 3, maxLines: 10),
        ),
        Notice(
          title: x.label,
          body:
              '${x.outcome ?? 'No outcome recorded'}\nStatus: ${statusLabel(l.status)}'
              '${next.isNotEmpty ? '\nNext: ${ws.taskWhen(next.first)} · ${next.first.title}' : ''}',
        ),
      ],
      footer: [
        LmButton.secondary(
          'Text them tomorrow',
          onPressed: () async {
            await _saveNotes(ws, x.id, x.summary);
            final msg = await ws.run((e) => e.textTomorrow(l.id));
            if (msg != null) showToast(msg);
          },
        ),
        LmButton(
          'Done',
          onPressed: () async {
            await _saveNotes(ws, x.id, x.summary);
            Sheets.close();
            showToast('Interaction saved.');
          },
        ),
      ],
    );
  }
}
