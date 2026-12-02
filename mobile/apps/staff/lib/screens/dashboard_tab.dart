import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';
import 'more_tab.dart';

/// Today at a glance: sales, money, expenses, deliveries, bottles, khata, stock; plus the last days
class DashboardTab extends StatefulWidget {
  const DashboardTab({super.key, required this.state});
  final StaffState state;

  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  Map<String, dynamic>? d;
  String? error;
  int days = 7;
  int _seen = -1;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_maybeReload);
    _load();
  }

  @override
  void dispose() {
    widget.state.removeListener(_maybeReload);
    super.dispose();
  }

  void _maybeReload() {
    if (_seen != widget.state.dataVersion) _load();
  }

  Future<void> _load() async {
    final s = widget.state;
    _seen = s.dataVersion;
    try {
      final r = await s.api.get('/branches/${s.branchId}/dashboard', query: {'days': days});
      if (mounted) setState(() { d = Map<String, dynamic>.from(r as Map); error = null; });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dd = d;
    if (dd == null) return StateView(error: error, onRetry: _load);
    final k = Map<String, dynamic>.from((dd['kpi'] as Map?) ?? const {});
    final money = dd['full_access'] == true;
    final hint = Theme.of(context).hintColor;
    final primary = Theme.of(context).colorScheme.primary;
    final u = widget.state.user ?? const {};
    final hour = DateTime.now().hour;
    final first = '${u['full_name'] ?? ''}'.split(' ').first;
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

    final tiles = <Widget>[
      if (money) KpiTile(icon: Icons.payments_outlined, label: 'Money received', value: rs(k['collected_today']),
          sub: num0(k['credit_today']) > 0 ? '${rs(k['credit_today'])} on khata' : 'Nothing on credit', tone: kOk),
      if (money) KpiTile(icon: Icons.receipt_outlined, label: 'Expenses today', value: rs(k['expenses_today']), tone: kWarn),
      KpiTile(icon: Icons.water_drop_outlined, label: 'Bottles out today', value: '${k['refills_today'] ?? 0}',
          sub: '${k['filled_in_shop'] ?? 0} filled · ${k['empty_in_shop'] ?? 0} empty in shop'),
      KpiTile(icon: Icons.local_shipping_outlined, label: 'Deliveries today', value: '${k['deliveries_done'] ?? 0} done',
          sub: '${k['deliveries_open'] ?? 0} still open', tone: const Color(0xFF7C3AED)),
      KpiTile(icon: Icons.inventory_2_outlined, label: 'Our bottles with customers', value: '${k['bottles_with_customers'] ?? 0}', tone: const Color(0xFF0891B2)),
      if (money) KpiTile(icon: Icons.account_balance_wallet_outlined, label: 'Customers owe', value: rs(k['money_owed']),
          sub: '${k['customers_owing'] ?? 0} customers', tone: kBad),
      KpiTile(icon: Icons.warning_amber_rounded, label: 'Low stock', value: '${k['low_stock_items'] ?? 0} items',
          tone: int0(k['low_stock_items']) > 0 ? kBad : kOk),
    ];
    final daily = ((dd['daily'] as List?) ?? const []).cast<Map>();
    final shown = daily.reversed.take(days).toList().reversed.toList();
    final maxSales = shown.fold<num>(1, (a, x) => num0(x['sales']) > a ? num0(x['sales']) : a);
    final period = shown.fold<num>(0, (a, x) => a + num0(x['sales']));

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 28), children: [
        HeroCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Good ${hour < 12 ? 'morning' : hour < 17 ? 'afternoon' : 'evening'}, $first',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -.3)),
            const SizedBox(height: 2),
            Text('${weekdays[now.weekday - 1]}, ${now.day} ${months[now.month - 1]}', style: TextStyle(color: Colors.white.withOpacity(.8))),
            if (money) ...[
              const SizedBox(height: 18),
              Text('Sales today', style: TextStyle(color: Colors.white.withOpacity(.8), fontSize: 13)),
              Text(rs(k['sales_today']), style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: -.8)),
              Text('${k['invoices_today'] ?? 0} sales · ${num0(k['profit_today']) >= 0 ? '' : '− '}${rs(num0(k['profit_today']).abs())} after expenses',
                  style: TextStyle(color: Colors.white.withOpacity(.85), fontSize: 13)),
            ],
            if (widget.state.can(['day.close'])) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withOpacity(.5)),
                  minimumSize: const Size(0, 42),
                ),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CloseDayScreen(state: widget.state))),
                icon: const Icon(Icons.lock_clock_outlined, size: 18),
                label: const Text('Close the day'),
              ),
            ],
          ]),
        ),
        const SectionHeader('Today'),
        for (var i = 0; i < tiles.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: tiles[i]),
                const SizedBox(width: 10),
                Expanded(child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox()),
              ]),
            ),
          ),
        if (money && shown.isNotEmpty) ...[
          SectionHeader(
            'Sales by day',
            subtitle: '${rs(period)} in $days days',
            trailing: SegmentedButton<int>(
              segments: const [ButtonSegment(value: 7, label: Text('7 d')), ButtonSegment(value: 30, label: Text('30 d'))],
              selected: {days},
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              onSelectionChanged: (v) { setState(() => days = v.first); _load(); },
            ),
          ),
          Panel(
            child: SizedBox(
              height: 170,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (final x in shown)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: days == 7 ? 6 : 1.5),
                      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                        Tooltip(
                          message: '${dayShort(x['day'])}: ${rs(x['sales'])}',
                          child: Container(
                            height: 130 * (num0(x['sales']) / maxSales).clamp(0.03, 1.0).toDouble(),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(days == 7 ? 8 : 3),
                              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter,
                                  colors: [primary.withOpacity(.55), primary]),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 16,
                          child: days == 7
                              ? Text(dayShort(x['day']).split(' ').first, style: TextStyle(fontSize: 11, color: hint))
                              : const SizedBox(),
                        ),
                      ]),
                    ),
                  ),
              ]),
            ),
          ),
        ],
      ]),
    );
  }
}
