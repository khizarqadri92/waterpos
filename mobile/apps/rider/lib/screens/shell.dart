import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../rider_state.dart';
import 'done_tab.dart';
import 'history_tab.dart';
import 'settings_screen.dart';
import 'today_tab.dart';

/// Top bar (shop, golden bell, refresh) and the tabs: Today, Done, History, Me
class Shell extends StatefulWidget {
  const Shell({super.key, required this.state});
  final RiderState state;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = 0;
  Timer? _timer;
  RiderState get s => widget.state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    s.addListener(_changed);
    s.refresh();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => s.refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    s.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st == AppLifecycleState.resumed) s.refresh();
  }

  void _changed() {
    if (!mounted) return;
    final n = s.takeNotice();
    if (n != null) toast(context, n);
    setState(() {});
  }

  Future<void> _bell() async {
    s.markRead();
    final items = ((s.notes?['items'] as List?) ?? const []).cast<Map>();
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 24), children: [
          const Text('Messages and updates', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          if (items.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No messages yet. New orders and messages from the shop appear here.')),
          for (final n in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                color: n['unread'] == true ? Theme.of(context).colorScheme.primaryContainer.withOpacity(.4) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  if (n['order_id'] != null && n['kind'] != 'ORDER_CANCELLED' && n['kind'] != 'ORDER_TAKEN_BACK') setState(() => _tab = 0);
                },
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${n['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (n['body'] != null) Text('${n['body']}'),
                  const SizedBox(height: 4),
                  Text(when(n['at']), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }

  void _open(Widget w) {
    Navigator.pop(context);
    Navigator.push(context, MaterialPageRoute(builder: (_) => w));
  }

  Widget _drawer() {
    final u = s.user ?? const {};
    final branches = (u['branches'] as List?) ?? const [];
    const tabs = [(Icons.local_shipping_outlined, 'Today'), (Icons.task_alt_outlined, 'Done'), (Icons.bar_chart_rounded, 'History')];
    return Drawer(
      child: SafeArea(
        child: ListView(padding: EdgeInsets.zero, children: [
          MenuHeader(name: '${u['full_name'] ?? ''}', subtitle: 'Rider · ${s.branch?['name'] ?? ''}'),
          const SizedBox(height: 6),
          for (var i = 0; i < tabs.length; i++)
            MenuItem(icon: tabs[i].$1, label: tabs[i].$2, selected: _tab == i, badge: i == 0 ? s.todo.length : null,
                onTap: () { Navigator.pop(context); setState(() => _tab = i); }),
          const Divider(indent: 20, endIndent: 20),
          if (s.shop?['phone'] != null)
            MenuItem(icon: Icons.call_outlined, label: 'Call the shop', sub: '${s.shop?['phone']}', onTap: () { Navigator.pop(context); callNumber('${s.shop?['phone']}'); }),
          MenuItem(icon: Icons.notifications_none_rounded, label: 'Messages and updates', badge: s.unread, onTap: () { Navigator.pop(context); _bell(); }),
          const Divider(indent: 20, endIndent: 20),
          MenuItem(icon: Icons.settings_outlined, label: 'Settings', sub: 'Profile, password, light or dark', onTap: () => _open(SettingsScreen(state: s))),
          if (branches.length > 1) MenuItem(icon: Icons.swap_horiz, label: 'Switch branch', onTap: () { Navigator.pop(context); s.switchBranch(); }),
          MenuItem(icon: Icons.logout_rounded, label: 'Sign out', color: kBad, onTap: () { Navigator.pop(context); s.signOut(); }),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final todo = s.todo.length;
    return Scaffold(
      drawer: _drawer(),
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${s.shop?['name'] ?? 'Water POS'}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.2)),
          Text('Rider · ${s.branch?['name'] ?? ''}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Theme.of(context).hintColor)),
        ]),
        actions: [
          IconButton(
            tooltip: tr('Messages'),
            onPressed: _bell,
            icon: Badge(isLabelVisible: s.unread > 0, label: Text('${s.unread}'), child: const Icon(Icons.notifications_none_rounded)),
          ),
          IconButton(tooltip: tr('Refresh'), onPressed: s.refresh, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: !s.loaded
          ? StateView(error: s.error, onRetry: s.refresh)
          : RefreshIndicator(
              onRefresh: s.refresh,
              child: IndexedStack(index: _tab, children: [
                TodayTab(state: s),
                DoneTab(state: s),
                HistoryTab(state: s),
              ]),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
              icon: Badge(isLabelVisible: todo > 0, label: Text('$todo'), child: const Icon(Icons.local_shipping_outlined)),
              selectedIcon: const Icon(Icons.local_shipping_rounded),
              label: tr('Today')),
          NavigationDestination(icon: Icon(Icons.task_alt_outlined), selectedIcon: Icon(Icons.task_alt_rounded), label: tr('Done')),
          NavigationDestination(icon: Icon(Icons.bar_chart_outlined), selectedIcon: Icon(Icons.bar_chart_rounded), label: tr('History')),
        ],
      ),
    );
  }
}
