import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:water_core/water_core.dart';

import '../app_state.dart';

/// How the customer pays a bill: cash, JazzCash, Easypaisa or bank, with the transaction ID
class PayScreen extends StatefulWidget {
  const PayScreen({super.key, required this.state, required this.bill});
  final AppState state;
  final Map<String, dynamic> bill;

  @override
  State<PayScreen> createState() => _PayScreenState();
}

class _PayScreenState extends State<PayScreen> {
  late final Map acc = (widget.state.home?['pay_accounts'] as Map?) ?? const {};
  late final List<(String, String, String)> options = [
    ('CASH', 'Cash', 'Give it to the rider or pay at the shop'),
    if (acc['jazzcash'] != null) ('JAZZCASH', 'JazzCash', '${acc['jazzcash']}'),
    if (acc['easypaisa'] != null) ('EASYPAISA', 'Easypaisa', '${acc['easypaisa']}'),
    if (acc['bank'] != null) ('BANK', 'Bank transfer', '${acc['bank']}'),
  ];
  late String method = options.length > 1 ? options[1].$1 : 'CASH';
  late final _amount = TextEditingController(text: '${num0(widget.bill['remaining']).round()}');
  final _ref = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _amount.addListener(() => setState(() {}));
    _ref.addListener(() => setState(() {}));
  }

  (String, String, String) get chosen => options.firstWhere((o) => o.$1 == method);

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      await widget.state.api.post('/customer/payments', {
        'bill_id': widget.bill['bill_id'],
        'method': method,
        'amount': num.parse(_amount.text),
        if (_ref.text.trim().isNotEmpty) 'reference': _ref.text.trim(),
      });
      await widget.state.refresh();
      if (mounted) {
        Navigator.pop(context, method == 'CASH'
            ? 'Noted. Pay the cash to the rider or at the shop; the bill clears when the shop confirms.'
            : 'Payment sent. The bill clears as soon as the shop confirms it.');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final ok = (num.tryParse(_amount.text) ?? 0) > 0 && (method == 'CASH' || _ref.text.trim().length >= 4);
    return Scaffold(
      appBar: AppBar(title: Text('Pay ${rs(widget.bill['remaining'])}')),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        const Text('How will you pay?', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final o in options)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Panel(
              borderColor: method == o.$1 ? c.primary : null,
              color: method == o.$1 ? c.primaryContainer.withOpacity(.35) : null,
              onTap: () => setState(() => method = o.$1),
              child: Row(children: [
                Icon(method == o.$1 ? Icons.radio_button_checked : Icons.radio_button_off, color: method == o.$1 ? c.primary : null),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(o.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(o.$3, style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
                  ]),
                ),
              ]),
            ),
          ),
        if (method != 'CASH') ...[
          const SizedBox(height: 6),
          Panel(
            color: c.primaryContainer.withOpacity(.3),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Send the money to'),
              const SizedBox(height: 4),
              SelectableText(chosen.$3, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: chosen.$3));
                  toast(context, 'Copied');
                },
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('Copy'),
              ),
              if (acc['note'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${acc['note']}')),
            ]),
          ),
        ],
        const SizedBox(height: 14),
        TextField(controller: _amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Amount'))),
        if (method != 'CASH') ...[
          const SizedBox(height: 12),
          TextField(
            controller: _ref,
            decoration: InputDecoration(labelText: tr('Transaction ID (from your ${chosen.$2} message)'), hintText: tr('e.g. 012345678901')),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy || !ok ? null : _send, child: Text(_busy ? 'Sending…' : method == 'CASH' ? 'I will pay cash' : 'I have paid')),
        const SizedBox(height: 8),
        Text('The shop checks the payment and then marks the bill paid.', textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)),
      ]),
    );
  }
}
