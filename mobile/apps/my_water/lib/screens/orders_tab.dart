import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';

const _kind = {'REFILL': 'Water order', 'BOTTLE_PICKUP': 'Bottle pickup', 'COMPLAINT': 'Complaint', 'MESSAGE': 'Message'};

/// Everything the customer ordered (app, phone or at the shop), grouped by day
class OrdersTab extends StatelessWidget {
  const OrdersTab({super.key, required this.state});
  final AppState state;

  ({int step, String label}) _orderProgress(Map o) {
    switch (o['status']) {
      case 'DELIVERED':
        return (step: 3, label: 'Delivered ${when(o['delivered_at'])}');
      case 'ASSIGNED':
        return (step: 2, label: 'On the way${o['rider'] != null ? ' with ${o['rider']}' : ''}');
      case 'FAILED':
        return (step: 1, label: 'Rider could not deliver${o['reason'] != null ? ': ${o['reason']}' : ''}');
      case 'CANCELLED':
        return (step: -1, label: 'Cancelled');
      default:
        return (step: 1, label: 'Confirmed by the shop');
    }
  }

  Future<void> _cancel(BuildContext context, Map r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancel this request?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cancel it')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await state.api.post('/customer/requests/${r['request_id']}/cancel');
      await state.refresh();
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final primary = Theme.of(context).colorScheme.primary;
    final items = <({DateTime at, Widget Function(BuildContext) card})>[];

    // requests still waiting, answered, or not refills (accepted refills show as their order)
    for (final r in state.list('requests').where((r) => !(r['kind'] == 'REFILL' && r['status'] == 'ACCEPTED'))) {
      items.add((
        at: parseTime(r['created_at']) ?? DateTime.now(),
        card: (c) => Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(_kind[r['kind']] ?? 'Request', style: const TextStyle(fontWeight: FontWeight.w700))),
                  Text(when(r['created_at']), style: TextStyle(fontSize: 12, color: hint)),
                ]),
                const SizedBox(height: 4),
                if (r['kind'] == 'REFILL')
                  Text(((r['lines'] as List?) ?? const []).map((l) => '${l['qty']} × ${l['name']}').join(', '))
                else if (r['kind'] == 'BOTTLE_PICKUP')
                  Text('${r['bottles']} empty bottles to collect')
                else if (r['notes'] != null)
                  Text('${r['notes']}', style: TextStyle(color: hint)),
                const SizedBox(height: 6),
                Text(
                    {'NEW': 'Sent: waiting for the shop', 'REJECTED': 'Not possible', 'DONE': 'Answered', 'CANCELLED': 'Cancelled by you'}[r['status']] ?? '',
                    style: TextStyle(fontWeight: FontWeight.w700, color: r['status'] == 'REJECTED' || r['status'] == 'CANCELLED' ? hint : primary)),
                if (r['reply'] != null && r['status'] != 'NEW') ...[
                  const SizedBox(height: 6),
                  Text('Shop: ${r['reply']}'),
                ],
                if (r['status'] == 'NEW') TextButton(onPressed: () => _cancel(c, r), child: const Text('Cancel request')),
              ]),
            ),
      ));
    }
    for (final o in state.list('orders')) {
      final p = _orderProgress(o);
      items.add((
        at: parseTime(o['created_at']) ?? DateTime.now(),
        card: (c) => Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Expanded(child: Text('Water delivery', style: TextStyle(fontWeight: FontWeight.w700))),
                  Text(when(o['created_at']), style: TextStyle(fontSize: 12, color: hint)),
                ]),
                const SizedBox(height: 4),
                Text('${o['items'] ?? ''}${o['total'] != null ? ' · ${rs(o['total'])}' : ''}'),
                const SizedBox(height: 6),
                Tag(o['source'] == 'APP' ? 'Ordered in the app' : 'Ordered by phone or at the shop', color: o['source'] == 'APP' ? primary : hint),
                if (p.step >= 0) ...[const SizedBox(height: 10), ProgressSteps(step: p.step)],
                const SizedBox(height: 6),
                Text(p.label, style: TextStyle(fontWeight: FontWeight.w700, color: p.step < 0 ? hint : primary)),
              ]),
            ),
      ));
    }
    for (final s in state.list('purchases')) {
      final unpaid = num0(s['total']) - num0(s['paid']);
      items.add((
        at: parseTime(s['at']) ?? DateTime.now(),
        card: (c) => Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Expanded(child: Text('Bought at the shop', style: TextStyle(fontWeight: FontWeight.w700))),
                  Text(when(s['at']), style: TextStyle(fontSize: 12, color: hint)),
                ]),
                const SizedBox(height: 4),
                Text('${s['items'] ?? ''}'),
                const SizedBox(height: 4),
                Text(s['status'] == 'VOIDED' ? 'Cancelled' : '${rs(s['total'])}${unpaid > 0.5 ? ' · ${rs(unpaid)} on khata' : ' · paid'}',
                    style: TextStyle(color: hint)),
              ]),
            ),
      ));
    }
    items.sort((a, b) => b.at.compareTo(a.at));
    if (items.isEmpty) {
      return ListView(children: const [SizedBox(height: 80), StateView(empty: 'Nothing yet. Tap Order water on Home to start.')]);
    }
    return DayGroupedList<({DateTime at, Widget Function(BuildContext) card})>(
      items: items,
      dateOf: (x) => x.at,
      itemBuilder: (c, x) => x.card(c),
      header: [
        const Padding(padding: EdgeInsetsDirectional.fromSTEB(4, 6, 4, 0), child: Text('My orders', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 2, 4, 0),
            child: Text('Everything you ordered: in the app, by phone or at the shop.', style: TextStyle(color: hint))),
      ],
    );
  }
}
