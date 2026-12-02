import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';
import 'pay_screen.dart';

const methodName = {'CASH': 'Cash', 'JAZZCASH': 'JazzCash', 'EASYPAISA': 'Easypaisa', 'BANK': 'Bank transfer', 'CARD': 'Card'};
const claimState = {
  'PENDING': 'Waiting for the shop to confirm',
  'CONFIRMED': 'Confirmed by the shop',
  'REJECTED': 'Not found by the shop',
  'CANCELLED': 'Cancelled',
};

/// One monthly bill, like the printed one, with "Pay this bill"
class BillScreen extends StatefulWidget {
  const BillScreen({super.key, required this.state, required this.billId});
  final AppState state;
  final int billId;

  @override
  State<BillScreen> createState() => _BillScreenState();
}

class _BillScreenState extends State<BillScreen> {
  Map<String, dynamic>? b;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.state.api.get('/customer/bills/${widget.billId}');
      if (mounted) setState(() { b = Map<String, dynamic>.from(r as Map); error = null; });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Widget _row(String a, String v, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(a, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
          Text(v, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final bill = b;
    return Scaffold(
      appBar: AppBar(title: Text(bill == null ? 'Bill' : 'Bill ${bill['bill_no']}')),
      body: bill == null
          ? StateView(error: error, onRetry: _load)
          : ListView(padding: const EdgeInsets.all(14), children: [
              Panel(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${bill['company']?['name'] ?? ''}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  Text('${bill['branch']?['name'] ?? ''}${bill['branch']?['phone'] != null ? ' · ${bill['branch']['phone']}' : ''}',
                      style: TextStyle(color: hint)),
                  const Divider(height: 22),
                  Row(children: [
                    Expanded(child: Text('${dayShort(bill['period_from'])} to ${dayShort(bill['period_to'])}', style: const TextStyle(fontWeight: FontWeight.w700))),
                    Text(
                      num0(bill['remaining']) <= 0.5 ? 'Paid' : bill['overdue'] == true ? 'Overdue' : 'Pay by ${dayShort(bill['due_date'])}',
                      style: TextStyle(fontWeight: FontWeight.w700, color: num0(bill['remaining']) <= 0.5 ? kOk : bill['overdue'] == true ? kBad : kWarn),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  for (final s in ((bill['snapshot']?['sales'] as List?) ?? const []))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: 56, child: Text(dayShort(s['date']), style: TextStyle(color: hint))),
                        Expanded(child: Text('${s['items'] ?? ''}')),
                        Text(rs(s['amount'])),
                      ]),
                    ),
                  if (bill['snapshot']?['water'] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('${bill['snapshot']['water']['bottles_out']} bottles delivered, ${bill['snapshot']['water']['empties_in']} empties back',
                          style: TextStyle(color: hint, fontSize: 13)),
                    ),
                  const Divider(height: 22),
                  _row('Previous balance', rs(bill['snapshot']?['opening'])),
                  _row('Purchases', rs(bill['snapshot']?['charges'])),
                  _row('Payments and credits', '− ${rs(bill['snapshot']?['credits'])}'),
                  _row('Amount due', rs(bill['amount_due']), bold: true),
                  if (num0(bill['paid_amount']) > 0) _row('Paid on this bill', '− ${rs(bill['paid_amount'])}'),
                  _row('Still to pay', rs(bill['remaining']), bold: true),
                ]),
              ),
              if (((bill['payments'] as List?) ?? const []).isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Payments received', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final p in bill['payments'] as List)
                  _row('${when(p['date'])} · ${methodName[p['method']] ?? p['method']}${p['reference'] != null ? ' · ${p['reference']}' : ''}', rs(p['amount'])),
              ],
              if (((bill['claims'] as List?) ?? const []).isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Payments you sent', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final c in bill['claims'] as List)
                  _row('${when(c['created_at'])} · ${methodName[c['method']]} · ${claimState[c['status']] ?? ''}${c['reply'] != null ? ': ${c['reply']}' : ''}',
                      rs(c['amount'])),
              ],
              const SizedBox(height: 16),
              if (num0(bill['remaining']) > 0.5)
                ((bill['claims'] as List?) ?? const []).any((c) => c['status'] == 'PENDING')
                    ? const Text('Your payment is waiting for the shop to confirm.', style: TextStyle(color: kWarn, fontWeight: FontWeight.w600))
                    : FilledButton(
                        onPressed: () async {
                          final msg = await Navigator.push<String>(
                              context, MaterialPageRoute(builder: (_) => PayScreen(state: widget.state, bill: bill)));
                          if (msg != null && context.mounted) {
                            toast(context, msg);
                            _load();
                          }
                        },
                        child: const Text('Pay this bill'),
                      ),
            ]),
    );
  }
}
