import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';
import 'bill_screen.dart';

/// Monthly bills: open one to see it and pay
class BillsTab extends StatelessWidget {
  const BillsTab({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final bills = state.list('bills');
    final claims = state.list('claims');
    final hint = Theme.of(context).hintColor;
    return ListView(padding: const EdgeInsetsDirectional.fromSTEB(14, 14, 14, 24), children: [
      const Text('My bills', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      Text('Your monthly bills from the shop. Open one to see it and pay.', style: TextStyle(color: hint)),
      const SizedBox(height: 12),
      if (bills.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No bills yet. They appear here at the end of the month.')),
      for (final b in bills)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Panel(
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BillScreen(state: state, billId: int0(b['bill_id'])))),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${dayShort(b['from'])} to ${dayShort(b['to'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${b['bill_no']}${b['due_date'] != null ? ' · pay by ${dayShort(b['due_date'])}' : ''}',
                      style: TextStyle(fontSize: 12.5, color: hint)),
                  if (claims.any((c) => c['bill_id'] == b['bill_id'] && c['status'] == 'PENDING'))
                    const Text('Your payment is waiting to be confirmed', style: TextStyle(fontSize: 12.5, color: kWarn, fontWeight: FontWeight.w600)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(rs(num0(b['remaining']) > 0.5 ? b['remaining'] : b['amount_due']), style: const TextStyle(fontWeight: FontWeight.w700)),
                _status(b),
              ]),
            ]),
          ),
        ),
    ]);
  }

  Widget _status(Map b) {
    final left = num0(b['remaining']);
    if (left <= 0.5) return const Text('Paid', style: TextStyle(color: kOk, fontWeight: FontWeight.w700, fontSize: 12.5));
    if (b['overdue'] == true) return const Text('Overdue', style: TextStyle(color: kBad, fontWeight: FontWeight.w700, fontSize: 12.5));
    return const Text('To pay', style: TextStyle(color: kWarn, fontWeight: FontWeight.w700, fontSize: 12.5));
  }
}
