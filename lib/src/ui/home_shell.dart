import 'package:flutter/material.dart';

import '../state/workspace.dart';
import '../theme.dart';
import 'sheets/start.dart';
import 'views/clients_view.dart';
import 'views/demos_view.dart';
import 'views/people_view.dart';
import 'views/settings_view.dart';
import 'views/today_view.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int tab = 0;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed && _pausedAt != null) {
      WorkspaceScope.read(context).resumed(DateTime.now().difference(_pausedAt!));
      _pausedAt = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final views = const [TodayView(), PeopleView(), DemosView(), ClientsView(), SettingsView()];
    return Scaffold(
      backgroundColor: wide ? const Color(0xFFF5F5FA) : LmColors.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _TopBar(onAdd: () => startNewInteraction(ws), saving: ws.saving),
            Expanded(
              child: ws.loading
                  ? const Center(child: CircularProgressIndicator())
                  : ws.loadError != null
                  ? _LoadError(message: ws.loadError!, onRetry: ws.reload)
                  : IndexedStack(index: tab, children: views),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _BottomNav(index: tab, onTap: (i) => setState(() => tab = i), wide: wide),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onAdd, required this.saving});
  final VoidCallback onAdd;
  final bool saving;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: SizedBox(
        height: 64,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Container(
                width: 27,
                height: 27,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: LmColors.brand, borderRadius: BorderRadius.circular(9)),
                child: const Text(
                  'L',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 9),
              const Text('LeadMate', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19, letterSpacing: -0.6)),
              const Spacer(),
              if (saving)
                const Padding(
                  padding: EdgeInsets.only(right: 12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 8,
                        height: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: LmColors.overdue, shape: BoxShape.circle),
                        ),
                      ),
                      SizedBox(width: 6),
                      Text('Saving…', style: TextStyle(fontSize: 12, color: LmColors.muted)),
                    ],
                  ),
                ),
              Tooltip(
                message: 'New interaction',
                child: Material(
                  color: LmColors.ink,
                  shape: const CircleBorder(),
                  elevation: 3,
                  shadowColor: const Color(0x2E182036),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onAdd,
                    child: const SizedBox(width: 40, height: 40, child: Icon(Icons.add, color: Colors.white, size: 22)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.index, required this.onTap, required this.wide});
  final int index;
  final ValueChanged<int> onTap;
  final bool wide;

  static const items = [
    (Icons.home_outlined, Icons.home_rounded, 'Today'),
    (Icons.person_outline, Icons.person_rounded, 'People'),
    (Icons.desktop_windows_outlined, Icons.desktop_windows_rounded, 'Demos'),
    (Icons.work_outline, Icons.work_rounded, 'Clients'),
    (Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    final bar = Container(
      height: 66 + bottom,
      padding: EdgeInsets.only(bottom: bottom),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.97),
        border: const Border(
          top: BorderSide(color: LmColors.line),
          left: BorderSide(color: LmColors.line),
          right: BorderSide(color: LmColors.line),
        ),
        borderRadius: wide ? const BorderRadius.vertical(top: Radius.circular(18)) : null,
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: InkWell(
                onTap: () => onTap(i),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(i == index ? items[i].$2 : items[i].$1, size: 23, color: i == index ? LmColors.brand : LmColors.navIdle),
                    const SizedBox(height: 3),
                    Text(
                      items[i].$3,
                      style: TextStyle(
                        fontSize: 11,
                        color: i == index ? LmColors.brand : LmColors.navIdle,
                        fontWeight: i == index ? FontWeight.w800 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (!wide) return bar;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [SizedBox(width: 480, child: bar)],
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Could not load your workspace', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: LmColors.muted),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}

/// Centered, max 720 wide, scrollable page body with pull-to-refresh.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.read(context);
    return RefreshIndicator(
      onRefresh: ws.reload,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
