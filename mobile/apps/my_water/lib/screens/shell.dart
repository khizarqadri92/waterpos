import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';
import 'account_tab.dart';
import 'bills_tab.dart';
import 'home_tab.dart';
import 'orders_tab.dart';
import 'order_screen.dart';
import 'request_screen.dart';
import 'settings_screen.dart';

/// Top bar (shop, bell, call) and the five tabs: Home, Orders, Bills, Account, Me
class Shell extends StatefulWidget {
  const Shell({super.key, required this.state});
  final AppState state;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = 0;
  Timer? _timer;

  AppState get s => widget.state;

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
    if (st == AppLifecycleState.resumed) s.refresh();      // back in the app: fresh data
  }

  void _changed() {
    if (!mounted) return;
    final n = s.takeNotice();
    if (n != null) toast(context, n);
    setState(() {});
  }

  void go(int i) => setState(() => _tab = i);

  Future<void> _openBell() async {
    s.markNotificationsRead();
    final items = ((s.home?['notifications']?['items'] as List?) ?? const []).cast<Map>();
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
          if (items.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No notifications yet. Order updates and bills appear here.')),
          for (final n in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                color: n['unread'] == true ? Theme.of(context).colorScheme.primaryContainer.withOpacity(.4) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  if (n['order_id'] != null) go(1);
                },
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${n['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (n['body'] != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('${n['body']}')),
                  const SizedBox(height: 4),
                  Text(when(n['at']), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }

  Future<void> _push(Widget w) async {
    Navigator.pop(context);                     // close the menu
    final msg = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => w));
    if (msg != null && mounted) {
      toast(context, msg);
      go(1);
    }
  }

  Widget _drawer(int unpaid) {
    final c = s.customer;
    final shop = s.shopInfo;
    const tabs = [
      (Icons.home_outlined, 'Home'),
      (Icons.local_shipping_outlined, 'Orders'),
      (Icons.receipt_long_outlined, 'Bills'),
      (Icons.account_balance_wallet_outlined, 'Account'),
    ];
    return Drawer(
      child: SafeArea(
        child: ListView(padding: EdgeInsets.zero, children: [
          MenuHeader(name: '${c['name'] ?? ''}', subtitle: '${c['phone'] ?? ''}\n${shop['name'] ?? ''}'),
          const SizedBox(height: 6),
          for (var i = 0; i < tabs.length; i++)
            MenuItem(icon: tabs[i].$1, label: tabs[i].$2, selected: _tab == i, badge: i == 2 ? unpaid : null,
                onTap: () { Navigator.pop(context); go(i); }),
          const Divider(indent: 20, endIndent: 20),
          if (s.list('products').isNotEmpty)
            MenuItem(icon: Icons.water_drop_outlined, label: 'Order water', onTap: () => _push(OrderScreen(state: s))),
          MenuItem(icon: Icons.recycling_outlined, label: 'Collect my empties', onTap: () => _push(RequestScreen(state: s, kind: 'BOTTLE_PICKUP'))),
          MenuItem(icon: Icons.report_problem_outlined, label: 'Complaint', onTap: () => _push(RequestScreen(state: s, kind: 'COMPLAINT'))),
          MenuItem(icon: Icons.chat_bubble_outline, label: 'Message the shop', onTap: () => _push(RequestScreen(state: s, kind: 'MESSAGE'))),
          if (shop['phone'] != null) ...[
            MenuItem(icon: Icons.call_outlined, label: 'Call the shop', sub: '${shop['phone']}', onTap: () { Navigator.pop(context); callNumber('${shop['phone']}'); }),
            MenuItem(icon: Icons.chat_outlined, label: 'WhatsApp the shop', onTap: () { Navigator.pop(context); openWhatsApp('${shop['phone']}'); }),
          ],
          const Divider(indent: 20, endIndent: 20),
          MenuItem(icon: Icons.settings_outlined, label: 'Settings', sub: 'Profile, PIN, light or dark', onTap: () {
            Navigator.pop(context);
            Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(state: s)));
          }),
          MenuItem(icon: Icons.logout_rounded, label: 'Sign out', color: kBad, onTap: () { Navigator.pop(context); s.signOut(); }),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final home = s.home;
    final shop = s.shopInfo;
    final unpaid = s.list('bills').where((b) => num0(b['remaining']) > 0.5).length;
    final tabs = [
      HomeTab(state: s, go: go),
      OrdersTab(state: s),
      BillsTab(state: s),
      AccountTab(state: s),
    ];
    if (_tab > 3) _tab = 0;
    return Scaffold(
      drawer: home == null ? null : _drawer(unpaid),
      appBar: AppBar(
        titleSpacing: home == null ? 16 : 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${shop['name'] ?? s.shop?['name'] ?? 'My Water'}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.2)),
          if (shop['branch'] != null)
            Text('${shop['branch']}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Theme.of(context).hintColor)),
        ]),
        actions: [
          IconButton(
            tooltip: tr('Notifications'),
            onPressed: home == null ? null : _openBell,
            icon: Badge(isLabelVisible: s.unread > 0, label: Text('${s.unread}'), child: const Icon(Icons.notifications_none_rounded)),
          ),
          if (shop['phone'] != null) IconButton(tooltip: tr('Call the shop'), onPressed: () => callNumber('${shop['phone']}'), icon: const Icon(Icons.call_outlined)),
        ],
      ),
      body: home == null
          ? StateView(error: s.error, onRetry: s.refresh)
          : RefreshIndicator(onRefresh: s.refresh, child: IndexedStack(index: _tab, children: tabs)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: go,
        destinations: [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: Lang.isUrdu ? 'ہوم' : 'Home'),
          NavigationDestination(icon: Icon(Icons.local_shipping_outlined), selectedIcon: Icon(Icons.local_shipping_rounded), label: tr('Orders')),
          NavigationDestination(
              icon: Badge(isLabelVisible: unpaid > 0, label: Text('$unpaid'), child: const Icon(Icons.receipt_long_outlined)),
              selectedIcon: const Icon(Icons.receipt_long_rounded),
              label: tr('Bills')),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet_rounded), label: tr('Account')),
        ],
      ),
    );
  }
}
