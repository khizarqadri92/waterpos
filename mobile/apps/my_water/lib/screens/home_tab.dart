import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';
import 'bill_screen.dart';
import 'order_screen.dart';
import 'request_screen.dart';

class HomeTab extends StatelessWidget {
  const HomeTab({super.key, required this.state, required this.go});
  final AppState state;
  final void Function(int tab) go;

  @override
  Widget build(BuildContext context) {
    final c = state.customer;
    final bal = balanceText(state.home?['balance']);
    final due = state.list('bills').where((b) => num0(b['remaining']) > 0.5).toList();
    final hint = Theme.of(context).hintColor;
    final open = [
      ...state.list('requests').where((r) => r['status'] == 'NEW'),
      ...state.list('orders').where((o) => o['status'] == 'PENDING' || o['status'] == 'ASSIGNED'),
    ];
    Future<void> order() async {
      final msg = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => OrderScreen(state: state)));
      if (msg != null && context.mounted) { toast(context, msg); go(1); }
    }
    return ListView(padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 28), children: [
      HeroCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Hello, ${'${c['name'] ?? ''}'.split(' ').first}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -.3)),
          const SizedBox(height: 14),
          Text('Your account', style: TextStyle(color: Colors.white.withOpacity(.8), fontSize: 13)),
          Text(bal.text, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: -.6)),
          if (c['khata'] == 'CREDIT' && num0(c['credit_limit']) > 0)
            Text('Khata limit ${rs(c['credit_limit'])}', style: TextStyle(color: Colors.white.withOpacity(.85), fontSize: 13)),
          if (c['khata'] == 'MONTHLY') Text('You pay by monthly bill', style: TextStyle(color: Colors.white.withOpacity(.85), fontSize: 13)),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Theme.of(context).colorScheme.primary),
              onPressed: state.list('products').isEmpty ? null : order,
              icon: const Icon(Icons.water_drop_rounded),
              label: const Text('Order water'),
            ),
          ),
        ]),
      ),
      if (due.isNotEmpty) ...[
        const SizedBox(height: 10),
        Panel(
          color: (due.first['overdue'] == true ? kBad : kWarn).withOpacity(.08),
          borderColor: (due.first['overdue'] == true ? kBad : kWarn).withOpacity(.4),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BillScreen(state: state, billId: int0(due.first['bill_id'])))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Bill to pay: ${rs(due.first['remaining'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                Text('${dayShort(due.first['from'])} to ${dayShort(due.first['to'])} · '
                    '${due.first['overdue'] == true ? 'overdue' : 'pay by ${dayShort(due.first['due_date'])}'}'),
              ]),
            ),
            Text('View and pay', style: TextStyle(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
          ]),
        ),
      ],
      const SectionHeader('Bottles'),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: KpiTile(icon: Icons.water_drop_outlined, label: 'Our bottles with you', value: '${int0(state.home?['bottles_held'])}')),
          const SizedBox(width: 8),
          Expanded(child: KpiTile(icon: Icons.inventory_2_outlined, label: 'Your own bottles', value: '${int0(state.home?['bottles_owned'])}', tone: const Color(0xFF7C3AED))),
          const SizedBox(width: 8),
          Expanded(child: KpiTile(icon: Icons.savings_outlined, label: 'Deposit with shop', value: rs(state.home?['deposit_held']), tone: kOk)),
        ]),
      ),
      const SectionHeader('Need something?'),
      Row(children: [
        _action(context, Icons.water_drop_outlined, 'Collect my empties', 'BOTTLE_PICKUP'),
        const SizedBox(width: 8),
        _action(context, Icons.report_problem_outlined, 'Complaint', 'COMPLAINT'),
        const SizedBox(width: 8),
        _action(context, Icons.chat_bubble_outline, 'Message the shop', 'MESSAGE'),
      ]),
      if (open.isNotEmpty) ...[
        const SectionHeader('On the way and waiting'),
        for (final o in open.take(3))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Panel(
              onTap: () => go(1),
              child: Row(children: [
                const Icon(Icons.local_shipping_outlined),
                const SizedBox(width: 10),
                Expanded(child: Text(o['items'] != null ? '${o['items']}' : 'Water order', maxLines: 2)),
                Text(o['status'] == 'ASSIGNED' ? 'On the way' : o['status'] == 'NEW' ? 'Sent' : 'Confirmed',
                    style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
      ],
    ]);
  }

  Widget _action(BuildContext context, IconData icon, String label, String kind) => Expanded(
        child: Panel(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          onTap: () async {
            final msg = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => RequestScreen(state: state, kind: kind)));
            if (msg != null && context.mounted) { toast(context, msg); go(1); }
          },
          child: Column(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withOpacity(.10), shape: BoxShape.circle),
              child: Icon(icon, color: Theme.of(context).colorScheme.primary, size: 21),
            ),
            const SizedBox(height: 8),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
}
