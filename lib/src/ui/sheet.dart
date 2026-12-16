import 'package:flutter/material.dart';

import '../state/workspace.dart';
import '../theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final messengerKey = GlobalKey<ScaffoldMessengerState>();

void showToast(String message) {
  final m = messengerKey.currentState;
  if (m == null) return;
  m
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message, textAlign: TextAlign.center),
        duration: const Duration(milliseconds: 2400),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 90),
      ),
    );
}

Future<bool> confirm(String message, {String ok = 'OK', bool danger = false}) async {
  final ctx = navigatorKey.currentContext;
  if (ctx == null) return false;
  final r = await showDialog<bool>(
    context: ctx,
    builder: (c) => AlertDialog(
      content: Text(message, style: const TextStyle(fontSize: 15, height: 1.4)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text(
            ok,
            style: TextStyle(color: danger ? LmColors.danger : LmColors.brand, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
  return r == true;
}

/// One bottom sheet whose content is swapped as you move through a flow
/// (profile → record call → review), like the prototype's sheet(html).
class Sheets {
  static final _content = ValueNotifier<Widget?>(null);
  static bool _open = false;
  static Workspace? _ws;
  static int _seq = 0;

  static bool get isOpen => _open;

  static void show(Workspace ws, Widget page) {
    _ws = ws;
    _content.value = KeyedSubtree(key: ValueKey(++_seq), child: page);
    if (_open) return;
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    _open = true;
    showModalBottomSheet<void>(
      context: ctx,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x5915192D),
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (_) => const _SheetHost(),
    ).whenComplete(() {
      _open = false;
      _content.value = null;
      _ws?.discardDrafts();
    });
  }

  /// Tests: forget a sheet whose widget tree was thrown away.
  @visibleForTesting
  static void reset() {
    _open = false;
    _content.value = null;
  }

  static void close() {
    if (_open) navigatorKey.currentState?.pop();
  }
}

class _SheetHost extends StatelessWidget {
  const _SheetHost();

  @override
  Widget build(BuildContext context) {
    final ws = Sheets._ws!;
    final media = MediaQuery.of(context);
    return WorkspaceScope(
      workspace: ws,
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: media.size.height * 0.93),
          child: Material(
            color: Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: ValueListenableBuilder<Widget?>(
              valueListenable: Sheets._content,
              builder: (_, page, _) => AnimatedSwitcher(duration: const Duration(milliseconds: 150), child: page ?? const SizedBox.shrink()),
            ),
          ),
        ),
      ),
    );
  }
}

/// Standard sheet layout: handle, title, intro, scrolling body, sticky footer.
class SheetPage extends StatelessWidget {
  const SheetPage({super.key, required this.title, this.intro, required this.children, this.footer = const [], this.after = const []});

  final String title;
  final String? intro;
  final List<Widget> children;
  final List<Widget> footer;

  /// Secondary links shown under the content (Reschedule, Skip, Delete…).
  final List<Widget> after;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            margin: const EdgeInsets.fromLTRB(0, 12, 0, 18),
            width: 38,
            height: 4,
            decoration: BoxDecoration(color: const Color(0xFFD9DBE6), borderRadius: BorderRadius.circular(3)),
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.6)),
                if (intro != null && intro!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 5, bottom: 4),
                    child: Text(intro!, style: const TextStyle(color: LmColors.muted, fontSize: 14)),
                  ),
                const SizedBox(height: 16),
                ...children,
                if (after.isNotEmpty) ...[const SizedBox(height: 6), Wrap(spacing: 18, children: after)],
              ],
            ),
          ),
        ),
        if (footer.isNotEmpty)
          Container(
            color: Colors.white,
            padding: EdgeInsets.fromLTRB(18, 10, 18, 16 + bottomPad),
            child: Row(
              children: [
                for (var i = 0; i < footer.length; i++) ...[if (i > 0) const SizedBox(width: 9), Expanded(child: footer[i])],
              ],
            ),
          )
        else
          SizedBox(height: 16 + bottomPad),
      ],
    );
  }
}
