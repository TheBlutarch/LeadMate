import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../domain/scripts.dart';
import '../domain/statuses.dart';
import '../state/workspace.dart';
import '../theme.dart';
import '../util/contact.dart';
import '../util/dates.dart';
import 'sheet.dart';

// ----------------------------------------------------------------------------- buttons

enum BtnKind { primary, secondary, danger, light }

class LmButton extends StatelessWidget {
  const LmButton(this.label, {super.key, this.onPressed, this.kind = BtnKind.primary, this.small = false, this.busy = false});
  const LmButton.secondary(this.label, {super.key, this.onPressed, this.small = false, this.busy = false}) : kind = BtnKind.secondary;

  final String label;
  final VoidCallback? onPressed;
  final BtnKind kind;
  final bool small, busy;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (kind) {
      BtnKind.primary => (LmColors.brand, Colors.white),
      BtnKind.secondary => (LmColors.secondaryBg, LmColors.secondaryFg),
      BtnKind.danger => (LmColors.dangerBg, LmColors.danger),
      BtnKind.light => (Colors.white, const Color(0xFF39317E)),
    };
    return FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        disabledBackgroundColor: bg.withValues(alpha: 0.6),
        disabledForegroundColor: fg.withValues(alpha: 0.8),
        minimumSize: Size(0, small ? 40 : 46),
        padding: EdgeInsets.symmetric(horizontal: small ? 12 : 16, vertical: small ? 10 : 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(fontWeight: FontWeight.w700, fontSize: small ? 13 : 15),
      ).copyWith(overlayColor: WidgetStatePropertyAll(kind == BtnKind.primary ? LmColors.brandDark : null)),
      child: busy ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: fg)) : Text(label, textAlign: TextAlign.center),
    );
  }
}

/// The prototype's ".add-general": a plain brand-coloured text action.
class LinkAction extends StatelessWidget {
  const LinkAction(this.label, {super.key, required this.onTap, this.danger = false});
  final String label;
  final VoidCallback onTap;
  final bool danger;
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      foregroundColor: danger ? LmColors.danger : LmColors.brand,
      padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 10),
      textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(fontWeight: FontWeight.w700, fontSize: 15),
    ),
    child: Text(label),
  );
}

// ----------------------------------------------------------------------------- options

class OptionChip extends StatelessWidget {
  const OptionChip(this.label, {super.key, required this.selected, required this.onTap, this.compact = false, this.pill = false});
  final String label;
  final bool selected, compact, pill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? LmColors.optionSelBg : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(pill ? 999 : 10),
        side: BorderSide(color: selected ? LmColors.optionSelBorder : LmColors.inputBorder),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(pill ? 999 : 10),
        child: Container(
          constraints: BoxConstraints(minHeight: compact ? 30 : 44),
          padding: EdgeInsets.symmetric(horizontal: compact ? 11 : 10, vertical: compact ? 4 : 9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: compact ? 12 : 13,
                  color: selected ? LmColors.optionSelFg : LmColors.optionFg,
                  fontWeight: selected || compact ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row of single-choice options (the prototype's .option-row).
class OptionRow extends StatelessWidget {
  const OptionRow({super.key, required this.options, required this.value, required this.onChanged});
  final List<String> options;
  final String? value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 7,
    runSpacing: 7,
    children: [for (final o in options) OptionChip(o, selected: o == value, onTap: () => onChanged(o))],
  );
}

// ----------------------------------------------------------------------------- fields

class LmField extends StatelessWidget {
  const LmField({super.key, required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            label.toUpperCase(),
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: LmColors.label, letterSpacing: 0.5),
          ),
        ),
        child,
      ],
    ),
  );
}

/// Text input bound to a map entry (keeps flow state in plain maps like the prototype).
class MapTextField extends StatefulWidget {
  const MapTextField(this.data, this.keyName, {super.key, this.hint, this.lines = 1, this.keyboard, this.onChanged, this.autofocus = false});
  final Map<String, dynamic> data;
  final String keyName;
  final String? hint;
  final int lines;
  final TextInputType? keyboard;
  final ValueChanged<String>? onChanged;
  final bool autofocus;

  @override
  State<MapTextField> createState() => _MapTextFieldState();
}

class _MapTextFieldState extends State<MapTextField> {
  late final c = TextEditingController(text: (widget.data[widget.keyName] ?? '').toString());

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: c,
    autofocus: widget.autofocus,
    minLines: widget.lines,
    maxLines: widget.lines == 1 ? 1 : 8,
    keyboardType: widget.lines > 1 ? TextInputType.multiline : widget.keyboard,
    decoration: InputDecoration(hintText: widget.hint),
    onChanged: (v) {
      widget.data[widget.keyName] = v;
      widget.onChanged?.call(v);
    },
  );
}

InputDecoration hint(String? h) => InputDecoration(hintText: h);

/// Date picker field holding 'yyyy-MM-dd'.
class DateField extends StatelessWidget {
  const DateField({super.key, required this.value, required this.onChanged, this.first, this.hintText = 'Choose a date', this.clearable = false});
  final String? value;
  final ValueChanged<String?> onChanged;
  final String? first;
  final String hintText;
  final bool clearable;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    return _PickerBox(
      text: value == null ? null : DateFormat(value!.substring(0, 4) == ws.today.substring(0, 4) ? 'EEE, d MMM' : 'EEE, d MMM yyyy').format(parseYmd(value!)),
      hintText: hintText,
      icon: Icons.calendar_today_outlined,
      onClear: clearable && value != null ? () => onChanged(null) : null,
      onTap: () async {
        final today = parseYmd(ws.today);
        final firstDay = first == null ? DateTime(today.year - 2) : parseYmd(first!);
        var initial = value == null ? today : parseYmd(value!);
        if (initial.isBefore(firstDay)) initial = firstDay;
        final d = await showDatePicker(context: context, initialDate: initial, firstDate: firstDay, lastDate: DateTime(today.year + 5));
        if (d != null) onChanged(ymd(d));
      },
    );
  }
}

/// Time picker field holding 'HH:mm'.
class TimeField extends StatelessWidget {
  const TimeField({super.key, required this.value, required this.onChanged, this.hintText = 'Time'});
  final String? value;
  final ValueChanged<String?> onChanged;
  final String hintText;

  @override
  Widget build(BuildContext context) => _PickerBox(
    text: value,
    hintText: hintText,
    icon: Icons.schedule,
    onClear: value != null ? () => onChanged(null) : null,
    onTap: () async {
      final parts = (value ?? '').split(':');
      final init = parts.length == 2 ? TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])) : const TimeOfDay(hour: 11, minute: 0);
      final t = await showTimePicker(context: context, initialTime: init);
      if (t != null) onChanged('${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
    },
  );
}

class _PickerBox extends StatelessWidget {
  const _PickerBox({required this.text, required this.hintText, required this.icon, required this.onTap, this.onClear});
  final String? text;
  final String hintText;
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(11),
      side: const BorderSide(color: LmColors.inputBorder),
    ),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(icon, size: 18, color: LmColors.muted),
            const SizedBox(width: 9),
            Expanded(
              child: Text(text ?? hintText, style: TextStyle(fontSize: 15, color: text == null ? LmColors.muted : LmColors.ink)),
            ),
            if (onClear != null)
              IconButton(
                onPressed: onClear,
                icon: const Icon(Icons.close, size: 18, color: LmColors.muted),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
      ),
    ),
  );
}

/// Date + optional time side by side ("datetime-local").
class DateTimeFields extends StatelessWidget {
  const DateTimeFields({super.key, required this.data, required this.dateKey, required this.timeKey, required this.onChanged, this.first});
  final Map<String, dynamic> data;
  final String dateKey, timeKey;
  final VoidCallback onChanged;
  final String? first;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        flex: 3,
        child: DateField(
          value: data[dateKey] as String?,
          first: first,
          onChanged: (v) {
            data[dateKey] = v;
            onChanged();
          },
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        flex: 2,
        child: TimeField(
          value: data[timeKey] as String?,
          onChanged: (v) {
            data[timeKey] = v;
            onChanged();
          },
        ),
      ),
    ],
  );
}

// ----------------------------------------------------------------------------- notices

class Notice extends StatelessWidget {
  const Notice({super.key, this.title, this.body, this.child, this.ai = false});
  final String? title, body;
  final Widget? child;
  final bool ai;

  @override
  Widget build(BuildContext context) {
    final fg = ai ? LmColors.aiNoteFg : LmColors.noticeFg;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(color: ai ? LmColors.aiNoteBg : LmColors.noticeBg, borderRadius: BorderRadius.circular(10)),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: fg, fontSize: 13, height: 1.4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null) Text(title!, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (body != null && body!.isNotEmpty) Text(body!),
            ?child,
          ],
        ),
      ),
    );
  }
}

/// An editable SAY block. Edits are kept for the whole team and reused on
/// every later call ({name} and {caller} are filled in for each call).
class SayBlock extends StatefulWidget {
  const SayBlock(this.scriptKey, {super.key, required this.name, this.extra});
  final String scriptKey;
  final String name;
  final String? extra;

  @override
  State<SayBlock> createState() => _SayBlockState();
}

class _SayBlockState extends State<SayBlock> {
  TextEditingController? c;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (c != null) return;
    final ws = WorkspaceScope.read(context);
    final text = fillScript(scriptTemplate(widget.scriptKey, ws.org!.scripts), name: widget.name, caller: ws.callerFirstName);
    c = TextEditingController(text: widget.extra == null ? text : '$text${widget.extra}');
  }

  @override
  void dispose() {
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFDCD8FB)),
        boxShadow: const [BoxShadow(color: Color(0x0F4338BD), blurRadius: 12, offset: Offset(0, 3))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 14, 15, 14),
          decoration: const BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xFFF3F1FF), Color(0xFFFAF9FF)]),
            border: Border(left: BorderSide(color: LmColors.brand, width: 4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'SAY',
                style: TextStyle(color: LmColors.brand, fontSize: 11, letterSpacing: 1, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: c,
                minLines: 3,
                maxLines: 14,
                style: const TextStyle(fontSize: 14, height: 1.5, color: LmColors.ink),
                decoration: const InputDecoration(
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(10)),
                    borderSide: BorderSide(color: Color(0xFFD8D5F4)),
                  ),
                ),
                onChanged: (v) => ws.saveScript(widget.scriptKey, normalizeScript(v, name: widget.name, caller: ws.callerFirstName)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------------------- bits

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});
  final String status;
  @override
  Widget build(BuildContext context) {
    final c = statusColors(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(999)),
      child: Text(
        statusLabel(status).toUpperCase(),
        style: TextStyle(fontSize: 10, color: c.fg, fontWeight: FontWeight.w800, letterSpacing: 0.3),
      ),
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.size = 40, this.highlight = false});
  final String name;
  final double size;
  final bool highlight;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: highlight ? LmColors.brand : LmColors.avatarBg, shape: BoxShape.circle),
    child: Text(
      initials(name),
      style: TextStyle(color: highlight ? Colors.white : LmColors.avatarFg, fontWeight: FontWeight.w800, fontSize: size * 0.35, letterSpacing: 0.3),
    ),
  );
}

class EmptyBox extends StatelessWidget {
  const EmptyBox(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: LmColors.empty),
    ),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: LmColors.muted),
    ),
  );
}

class Muted extends StatelessWidget {
  const Muted(this.text, {super.key, this.size = 14});
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(color: LmColors.muted, fontSize: size),
  );
}

class SubHeading extends StatelessWidget {
  const SubHeading(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 10),
    child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
  );
}

class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(14), this.leftAccent, this.gradient});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final Color? leftAccent;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: gradient == null ? Colors.white : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: LmColors.line),
        boxShadow: leftAccent == null ? null : [BoxShadow(color: leftAccent!, offset: const Offset(-3, 0), spreadRadius: -0.5)],
      ),
      child: child,
    );
    if (onTap == null) return box;
    return Material(
      color: Colors.transparent,
      child: InkWell(borderRadius: BorderRadius.circular(15), onTap: onTap, child: box),
    );
  }
}

class PageTitle extends StatelessWidget {
  const PageTitle({super.key, required this.eyebrow, required this.title, this.action});
  final String eyebrow, title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 4, 0, 18),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                eyebrow,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1, color: LmColors.brand),
              ),
              const SizedBox(height: 2),
              Text(title, style: const TextStyle(fontSize: 30, height: 1.1, letterSpacing: -1.2, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
        ?action,
      ],
    ),
  );
}

/// Tab / chip used for the Today tabs and People filters.
class FilterChipLm extends StatelessWidget {
  const FilterChipLm(this.label, {super.key, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 7),
    child: Material(
      color: active ? LmColors.activeTabBg : Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: active ? LmColors.activeTabFg : LmColors.muted),
          ),
        ),
      ),
    ),
  );
}

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.urgent = false});
  final String text;
  final bool urgent;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(right: 7),
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(color: urgent ? const Color(0xFFFFF0DD) : LmColors.pill, borderRadius: BorderRadius.circular(999)),
    child: Text(text, style: TextStyle(fontSize: 12, color: urgent ? const Color(0xFF9B651D) : LmColors.muted)),
  );
}

// ----------------------------------------------------------------------------- links

Future<void> openExternal(String url) async {
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  if (!ok) showToast('Could not open $url');
}

Future<void> copyText(String text, {String toast = 'Copied.'}) async {
  await Clipboard.setData(ClipboardData(text: text));
  showToast(toast);
}
