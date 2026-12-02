import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../rider_state.dart';

const _methods = [('CASH', 'Cash'), ('JAZZCASH', 'JazzCash'), ('EASYPAISA', 'Easypaisa'), ('NONE', 'Put on khata')];
const _reasons = ['Not at home', 'Office closed', 'Refused', 'Wrong address', 'No empties ready'];

/// At the door: bottles out and back, money, or "couldn't deliver"
class DeliverScreen extends StatefulWidget {
  const DeliverScreen({super.key, required this.state, required this.order});
  final RiderState state;
  final Map<String, dynamic> order;

  @override
  State<DeliverScreen> createState() => _DeliverScreenState();
}

class _DeliverScreenState extends State<DeliverScreen> {
  List<CartLine>? lines;
  Map<String, dynamic>? feeInfo;
  late String method = khata ? 'NONE' : 'CASH';
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  bool _failing = false;
  bool _busy = false;
  String? _error;
  String? _key;                         // same request on a weak signal is saved once
  Map<String, dynamic>? _result;

  Map<String, dynamic> get o => widget.order;
  bool get khata => o['payment_plan'] == 'KHATA';
  num get prepaid => num0(o['paid_in_advance']);

  @override
  void initState() {
    super.initState();
    _reason.addListener(() => setState(() {}));
    _amount.addListener(() => setState(() {}));
    _load();
  }

  Future<void> _load() async {
    final s = widget.state;
    try {
      final products = (await s.api.get('/branches/${s.branchId}/pos-products', query: {'customer_id': o['customer_id']}) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final byId = {for (final p in products) int0(p['product_id']): p};
      final ls = <CartLine>[];
      for (final l in (o['lines'] as List? ?? const [])) {
        final p = byId[int0(l['product_id'])];
        if (p == null || l['kind'] == 'SERVICE') continue;
        final water = p['kind'] == 'WATER_RETURNABLE';
        final expected = int0(l['expected_empties']);
        final picked = int0(o['empties_picked']);
        ls.add(CartLine(product: p, qty: int0(l['qty']), empties: water ? (expected > picked ? expected : picked) : 0));
      }
      Map<String, dynamic>? fee;
      try {
        fee = Map<String, dynamic>.from(await s.api.get('/branches/${s.branchId}/delivery-charge', query: {'customer_id': o['customer_id']}) as Map);
      } catch (_) {}
      setState(() {
        lines = ls;
        feeInfo = fee;
        _amount.text = khata ? '0' : '${due.round()}';
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  DeliveryFee get fee => DeliveryFee.of(feeInfo, lines ?? const [], waived: o['fee_waived'] == true);
  num get total => (lines ?? const []).fold<num>(0, (a, l) => a + l.total) + fee.amount;
  num get due => (total - prepaid).clamp(0, double.infinity);
  num get paid => method == 'NONE' ? 0 : (num.tryParse(_amount.text) ?? 0);

  void _changed() {
    _key = null;
    setState(() => _amount.text = khata ? '0' : '${due.round()}');
  }

  Future<void> _deliver() async {
    setState(() { _busy = true; _error = null; });
    _key ??= ApiClient.newKey();
    try {
      final r = await widget.state.api.postOnce('/deliveries/${o['order_id']}/complete', {
        'lines': lines!.map((l) => l.toApi()).toList(),
        'payments': paid > 0 ? [{'method': method, 'amount': paid}] : [],
      }, _key!);
      setState(() => _result = Map<String, dynamic>.from(r as Map));
    } on ApiException catch (e) {
      setState(() => _error = e.status == 0 ? 'No signal. Press the button again when you have signal; it will not be saved twice.' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fail() async {
    setState(() { _busy = true; _error = null; });
    try {
      await widget.state.api.post('/deliveries/${o['order_id']}/fail', {'reason': _reason.text.trim()});
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() { _error = e.message; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    if (_result != null) {
      final bal = balanceText(_result!['customer_balance']);
      return Scaffold(
        appBar: AppBar(title: const Text('Delivered'), automaticallyImplyLeading: false),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          const Icon(Icons.check_circle, color: kOk, size: 64),
          const SizedBox(height: 10),
          Text('${o['customer_name']}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text('Total ${rs(_result!['grand_total'])}, collected ${rs(_result!['paid_amount'])}', textAlign: TextAlign.center),
          Text('Their account: ${bal.text}, ${_result!['bottles_held']} of our bottles with them', textAlign: TextAlign.center),
          Text('${_result!['invoice_no'] ?? ''}', textAlign: TextAlign.center, style: TextStyle(color: hint)),
          const SizedBox(height: 20),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Next delivery')),
        ]),
      );
    }
    final balBefore = balanceText(o['customer_balance']);
    final after = balanceText(num0(o['customer_balance']) + total - paid);
    return Scaffold(
      appBar: AppBar(title: Text('${o['customer_name']}')),
      body: ListView(padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 30), children: [
        Panel(
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([o['address_line'], o['area']].where((x) => x != null).join(', ')),
                if (o['landmark'] != null) Text('Near ${o['landmark']}', style: TextStyle(color: hint)),
                if (o['notes'] != null) Text('Note: ${o['notes']}', style: TextStyle(color: hint)),
              ]),
            ),
            IconButton.filledTonal(onPressed: () => callNumber('${o['phone'] ?? ''}'), icon: const Icon(Icons.call)),
          ]),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          Tag(balBefore.text, color: balBefore.tone == 1 ? kWarn : kOk),
          if (int0(o['bottles_held']) > 0) Tag('Has ${o['bottles_held']} of our bottles', color: hint),
          if (int0(o['bottles_owned']) > 0) Tag('Owns ${o['bottles_owned']} bottles', color: hint),
        ]),
        const SizedBox(height: 12),
        if (!_failing) ...[
          if (lines == null && _error == null) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
          for (final l in lines ?? const <CartLine>[]) _line(l),
          if (lines != null) ...[
            if (fee.active)
              for (final r in fee.rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [Expanded(child: Text(r.$1, style: TextStyle(color: hint))), Text(o['fee_waived'] == true || r.$2 == 0 ? 'Free' : rs(r.$2))]),
                ),
            const Divider(),
            Row(children: [
              const Expanded(child: Text('Total amount', style: TextStyle(fontSize: 16))),
              Text(rs(total), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            ]),
            if (khata) _note('On khata: collect nothing. It goes on ${o['customer_name']}\'s account.'),
            if (prepaid > 0) _note('Paid at the shop: ${rs(prepaid)}. ${due > 0 ? 'Collect ${rs(due)}.' : 'Collect nothing.'}'),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in _methods) ChoiceChip(label: Text(m.$2), selected: method == m.$1, onSelected: (_) => setState(() { method = m.$1; _key = null; })),
            ]),
            if (method != 'NONE') ...[
              const SizedBox(height: 10),
              TextField(controller: _amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Amount received'))),
            ],
            const SizedBox(height: 8),
            Text('Account after: ${after.text}', style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: kBad))),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _busy || lines == null || lines!.isEmpty ? null : _deliver,
            child: Text(_busy
                ? 'Saving…'
                : paid > 0
                    ? 'Delivered, ${rs(paid)} received'
                    : prepaid > 0 && due == 0
                        ? 'Delivered (paid at the shop)'
                        : 'Delivered, on khata'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _busy ? null : () => setState(() => _failing = true), child: const Text("Couldn't deliver")),
        ] else ...[
          const Text("Why couldn't you deliver?", style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in _reasons) ChoiceChip(label: Text(r), selected: _reason.text == r, onSelected: (_) => _reason.text = r),
          ]),
          const SizedBox(height: 10),
          TextField(controller: _reason, decoration: InputDecoration(labelText: tr('Reason'))),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: kBad))),
          const SizedBox(height: 14),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kBad),
            onPressed: _busy || _reason.text.trim().length < 3 ? null : _fail,
            child: const Text('Mark not delivered'),
          ),
          TextButton(onPressed: () => setState(() => _failing = false), child: const Text('Back')),
        ],
      ]),
    );
  }

  Widget _note(String t) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Panel(color: kOk.withOpacity(.08), borderColor: kOk.withOpacity(.35), child: Text(t)),
      );

  Widget _line(CartLine l) {
    final hint = Theme.of(context).hintColor;
    final p = l.product;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            Text(rs(l.total), style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 8),
          if (l.isWater) ...[
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Full out', style: TextStyle(color: hint, fontSize: 13)),
                QtyStepper(value: l.qty, min: 1, onChanged: (n) { l.qty = n; _changed(); }),
              ])),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Empty in', style: TextStyle(color: hint, fontSize: 13)),
                QtyStepper(value: l.empties, onChanged: (n) { l.empties = n; _changed(); }),
              ])),
            ]),
            if (l.issued > 0) ...[
              const SizedBox(height: 8),
              Text('${l.issued} bottle${l.issued == 1 ? '' : 's'} without an empty:', style: TextStyle(color: hint, fontSize: 13)),
              const SizedBox(height: 4),
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'DEPOSIT', label: Text('Deposit ${rs(p['deposit_per_bottle'])}')),
                  const ButtonSegment(value: 'LOAN', label: Text('Loan')),
                  ButtonSegment(value: 'SOLD', label: Text('Sell ${rs(p['bottle_price'])}')),
                ],
                selected: {l.mode},
                showSelectedIcon: false,
                onSelectionChanged: (v) { l.mode = v.first; _changed(); },
              ),
            ],
          ] else
            QtyStepper(value: l.qty, min: 1, onChanged: (n) { l.qty = n; _changed(); }),
        ]),
      ),
    );
  }
}
