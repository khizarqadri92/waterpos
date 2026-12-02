import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';
import 'counter_tab.dart';
import 'customers_tab.dart';
import 'dashboard_tab.dart';
import 'deliveries_tab.dart';
import 'more_tab.dart';
import 'settings_screen.dart';

/// Top bar (shop, branch, golden bell) and bottom tabs chosen by what the person may do
class Shell extends StatefulWidget {
  const Shell({super.key, required this.state});
  final StaffState state;

  @override
  State<Shell> createState() => _ShellState();
}

class _Tab {
  const _Tab(this.id, this.label, this.icon, this.selected, this.perms);
  final String id;
  final String label;
  final IconData icon;
  final IconData selected;
  final List<String> perms;
}

const _all = [
  _Tab('home', 'Home', Icons.space_dashboard_outlined, Icons.space_dashboard_rounded, ['dashboard.view']),
  _Tab('counter', 'Counter', Icons.point_of_sale_outlined, Icons.point_of_sale_rounded, ['sales.create']),
  _Tab('deliveries', 'Deliveries', Icons.local_shipping_outlined, Icons.local_shipping_rounded, ['deliveries.view']),
  _Tab('customers', 'Customers', Icons.people_outline_rounded, Icons.people_rounded, ['customers.view']),
];

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  String _tab = '';
  Timer? _timer;
  StaffState get s => widget.state;

  List<_Tab> get tabs => _all.where((t) => s.can(t.perms)).toList();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    s.addListener(_changed);
    _tab = tabs.isEmpty ? '' : tabs.first.id;
    s.pollBell();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => s.pollBell());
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
    if (st == AppLifecycleState.resumed) s.changed();
  }

  void _changed() {
    if (!mounted) return;
    final n = s.takeNotice();
    if (n != null) toast(context, n);
    setState(() {});
  }

  void go(String id) => setState(() => _tab = id);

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
          const Text('Notifications', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          if (items.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('Nothing yet. Rider deliveries, app orders and payments appear here.')),
          for (final n in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                color: n['unread'] == true ? Theme.of(context).colorScheme.primaryContainer.withOpacity(.4) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  if (n['kind'] == 'PAYMENT_CLAIM') {
                    Navigator.push(context, MaterialPageRoute(builder: (_) => KhataScreen(state: s)));
                  } else if (tabs.any((t) => t.id == 'deliveries')) {
                    go('deliveries');
                  }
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
    Navigator.pop(context);                       // close the drawer
    Navigator.push(context, MaterialPageRoute(builder: (_) => w));
  }

  Widget _drawer() {
    final u = s.user ?? const {};
    final role = {'OWNER': 'Owner', 'MANAGER': 'Manager', 'CASHIER': 'Cashier'}[u['role']] ?? '${u['profile_name'] ?? ''}';
    final branches = (u['branches'] as List?) ?? const [];
    Widget item(IconData i, String label, VoidCallback onTap, {bool selected = false, Color? color, String? sub}) =>
        MenuItem(icon: i, label: label, onTap: onTap, selected: selected, color: color, sub: sub);
    return Drawer(
      child: SafeArea(
        child: ListView(padding: EdgeInsets.zero, children: [
          MenuHeader(name: '${u['full_name'] ?? ''}', subtitle: '$role · ${s.branch?['name'] ?? ''}'),
          const SizedBox(height: 6),
          for (final t in tabs) item(t.icon, t.label, () { Navigator.pop(context); go(t.id); }, selected: _tab == t.id),
          if (tabs.isNotEmpty) const Divider(indent: 20, endIndent: 20),
          if (s.can(['billing.view', 'payments.receive']))
            item(Icons.receipt_long_outlined, 'Khata & bills', () => _open(KhataScreen(state: s)), sub: 'App payments to confirm, unpaid bills'),
          if (s.can(['sales.view', 'sales.create'])) item(Icons.list_alt_outlined, "Today's sales", () => _open(SalesScreen(state: s))),
          if (s.can(['day.close'])) item(Icons.lock_clock_outlined, 'Close the day', () => _open(CloseDayScreen(state: s)), sub: 'Count the cash drawer'),
          const Divider(indent: 20, endIndent: 20),
          item(Icons.settings_outlined, 'Settings', () => _open(SettingsScreen(state: s)), sub: 'Profile, password, light or dark'),
          if (branches.length > 1) item(Icons.swap_horiz, 'Switch branch', () { Navigator.pop(context); s.switchBranch(); }),
          item(Icons.logout_rounded, 'Sign out', () { Navigator.pop(context); s.signOut(); }, color: kBad),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(18, 12, 18, 18),
            child: Text('Reports, stock, expenses and shop settings: on the Water POS website.',
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = tabs;
    final ids = t.map((x) => x.id).toList();
    final index = ids.indexOf(_tab) < 0 ? 0 : ids.indexOf(_tab);
    Widget page(String id) {
      switch (id) {
        case 'home':
          return DashboardTab(state: s);
        case 'counter':
          return CounterTab(state: s);
        case 'deliveries':
          return DeliveriesTab(state: s);
        default:
          return CustomersTab(state: s);
      }
    }

    return Scaffold(
      drawer: _drawer(),
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${s.shop?['name'] ?? 'Water POS'}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.2)),
          Text('${s.branch?['name'] ?? ''}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Theme.of(context).hintColor)),
        ]),
        actions: [
          if (s.can(['deliveries.view', 'riders.settle', 'billing.view']))
            IconButton(
              tooltip: tr('Notifications'),
              onPressed: _bell,
              icon: Badge(isLabelVisible: s.unread > 0, label: Text('${s.unread}'), child: const Icon(Icons.notifications_none_rounded)),
            ),
        ],
      ),
      body: ids.isEmpty
          ? const StateView(empty: 'Open the menu (top left) to choose what to do.')
          : IndexedStack(index: index, children: [for (final id in ids) page(id)]),
      // the main screens only; everything else is in the menu
      bottomNavigationBar: ids.length < 2
          ? null
          : NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (i) => go(ids[i]),
              destinations: [for (final x in t) NavigationDestination(icon: Icon(x.icon), selectedIcon: Icon(x.selected), label: x.label == 'Home' && Lang.isUrdu ? 'ہوم' : tr(x.label))],
            ),
    );
  }
}
