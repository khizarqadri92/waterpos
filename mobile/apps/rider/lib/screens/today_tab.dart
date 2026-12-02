import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../rider_state.dart';
import 'deliver_screen.dart';
import 'pickup_screen.dart';

/// Vehicle figures and today's stops
class TodayTab extends StatelessWidget {
  const TodayTab({super.key, required this.state});
  final RiderState state;

  String _address(Map o) => [o['address_line'], o['area']].where((x) => x != null && '$x'.isNotEmpty).join(', ');

  @override
  Widget build(BuildContext context) {
    final me = state.me;
    final todo = state.todo;
    final hint = Theme.of(context).hintColor;
    final first = '${state.user?['full_name'] ?? ''}'.split(' ').first;
    Widget hfig(String label, String value) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            decoration: BoxDecoration(color: Colors.white.withOpacity(.14), borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(.8))),
              FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
            ]),
          ),
        );
    return ListView(padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 28), children: [
      HeroCard(
        color: const Color(0xFFD97706),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Assalam-o-Alaikum, $first', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(todo.isEmpty ? 'No stops right now' : '${todo.length} stop${todo.length == 1 ? '' : 's'} to go today',
              style: TextStyle(color: Colors.white.withOpacity(.85))),
          if (me != null) ...[
            const SizedBox(height: 14),
            Row(children: [
              hfig('Full on vehicle', '${int0(me['filled_on_vehicle'])}'),
              const SizedBox(width: 8),
              hfig('Empties', '${int0(me['empty_on_vehicle'])}'),
              const SizedBox(width: 8),
              hfig('Cash with you', rs(me['cash_to_hand_in'])),
            ]),
          ],
        ]),
      ),
      SectionHeader('To deliver', trailing: Tag('${todo.length}')),
      if (todo.isEmpty)
        Panel(
          padding: const EdgeInsets.all(28),
          child: Column(children: [
            Icon(Icons.check_circle_outline_rounded, size: 40, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 8),
            const Text('All done for now', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 2),
            Text('New orders appear here by themselves.', textAlign: TextAlign.center, style: TextStyle(color: hint)),
          ]),
        ),
      for (var i = 0; i < todo.length; i++) _stop(context, todo[i], i + 1),
    ]);
  }

  Widget _stop(BuildContext context, Map<String, dynamic> o, int n) {
    final hint = Theme.of(context).hintColor;
    final collectFirst = o['pickup_first'] == true && int0(o['empties_picked']) == 0;
    final refills = ((o['lines'] as List?) ?? const []).where((l) => l['kind'] == 'WATER_RETURNABLE').fold<int>(0, (a, l) => a + int0(l['qty']));
    final items = ((o['lines'] as List?) ?? const []).where((l) => l['kind'] != 'SERVICE').map((l) => '${l['qty']} × ${l['product']}').join(', ');
    final plan = o['payment_plan'] == 'KHATA' ? 'On khata' : o['payment_plan'] == 'PAID' ? 'Paid at shop' : 'Collect money';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 15, child: Text('$n', style: const TextStyle(fontWeight: FontWeight.w700))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${o['customer_name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text(_address(o).isEmpty ? 'No address saved' : _address(o)),
                if (o['landmark'] != null) Text('Near ${o['landmark']}', style: TextStyle(color: hint)),
              ]),
            ),
            if (o['time_slot'] != null) Tag('${o['time_slot']}', color: hint),
          ]),
          const SizedBox(height: 8),
          Text(items, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (collectFirst) Tag('Collect $refills empt${refills == 1 ? 'y' : 'ies'} first', color: kWarn),
            if (int0(o['empties_picked']) > 0) Tag('${o['empties_picked']} empties already collected', color: kOk),
            Tag(plan, color: o['payment_plan'] == 'COLLECT' || o['payment_plan'] == null ? null : kOk),
            if (num0(o['paid_in_advance']) > 0) Tag('Paid ${rs(o['paid_in_advance'])}', color: kOk),
            if (num0(o['customer_balance']) > 0.5) Tag('Owes ${rs(o['customer_balance'])}', color: kWarn),
            if (int0(o['bottles_held']) > 0) Tag('Has ${o['bottles_held']} of our bottles', color: hint),
          ]),
          if (o['notes'] != null && '${o['notes']}'.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${o['notes']}', style: TextStyle(color: hint)),
          ],
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: () => callNumber('${o['phone'] ?? ''}'), icon: const Icon(Icons.call), label: const Text('Call'))),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => o['latitude'] != null && o['longitude'] != null
                    ? openMap('${o['latitude']},${o['longitude']}')
                    : openMap([o['address_line'], o['area'], o['landmark']].where((x) => x != null).join(', ')),
                icon: const Icon(Icons.place_outlined),
                label: const Text('Map'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: () async {
                  final done = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute(builder: (_) => collectFirst ? PickupScreen(state: state, order: o) : DeliverScreen(state: state, order: o)),
                  );
                  if (done == true) state.refresh();
                },
                icon: Icon(collectFirst ? Icons.water_drop_outlined : Icons.local_shipping),
                label: Text(collectFirst ? 'Picked up' : 'Deliver'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
