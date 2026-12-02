import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../rider_state.dart';

/// Today's delivered and not-delivered orders
class DoneTab extends StatelessWidget {
  const DoneTab({super.key, required this.state});
  final RiderState state;

  @override
  Widget build(BuildContext context) {
    final done = state.done;
    final hint = Theme.of(context).hintColor;
    final collected = done.fold<num>(0, (a, o) => a + num0(o['paid_amount']));
    return ListView(padding: const EdgeInsetsDirectional.fromSTEB(14, 14, 14, 24), children: [
      Row(children: [
        const Text('Done today', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        Tag('${done.length}', color: hint),
      ]),
      Text('${rs(collected)} collected on these deliveries', style: TextStyle(color: hint)),
      const SizedBox(height: 10),
      if (done.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nothing delivered yet today.')),
      for (final o in done)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Panel(
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${o['customer_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text([o['address_line'], o['area']].where((x) => x != null).join(', '), style: TextStyle(fontSize: 13, color: hint)),
                ]),
              ),
              Text(
                o['status'] == 'DELIVERED'
                    ? (num0(o['paid_amount']) > 0 ? '${rs(o['paid_amount'])} collected' : o['payment_plan'] == 'KHATA' ? 'On khata' : 'Delivered')
                    : 'Not delivered${o['failure_reason'] != null ? ': ${o['failure_reason']}' : ''}',
                textAlign: TextAlign.end,
                style: TextStyle(fontWeight: FontWeight.w700, color: o['status'] == 'DELIVERED' ? kOk : kWarn, fontSize: 13),
              ),
            ]),
          ),
        ),
    ]);
  }
}
