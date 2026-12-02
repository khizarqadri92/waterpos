import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';

/// Order water: items at the customer's own prices, address, day, time, empties, payment
class OrderScreen extends StatefulWidget {
  const OrderScreen({super.key, required this.state});
  final AppState state;

  @override
  State<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends State<OrderScreen> {
  late final List<Map<String, dynamic>> products = widget.state.list('products');
  late final List<Map<String, dynamic>> addresses = widget.state.list('addresses');
  final Map<int, int> qty = {};
  int? address;
  int day = 0;                        // 0 today, 1 tomorrow
  String slot = '';
  String empties = 'AT_DOOR';
  late String pay = widget.state.hasKhata ? 'KHATA' : 'ON_DELIVERY';
  final _note = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (products.isNotEmpty) qty[int0(products.first['product_id'])] = 1;
    final def = addresses.where((a) => a['is_default'] == true);
    address = def.isNotEmpty ? int0(def.first['address_id']) : (addresses.isNotEmpty ? int0(addresses.first['address_id']) : null);
  }

  num get total => products.fold<num>(0, (a, p) => a + (qty[int0(p['product_id'])] ?? 0) * num0(p['price']));
  int get count => qty.values.fold(0, (a, n) => a + n);

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      await widget.state.api.post('/customer/requests', {
        'kind': 'REFILL',
        'lines': [
          for (final p in products)
            if ((qty[int0(p['product_id'])] ?? 0) > 0) {'product_id': int0(p['product_id']), 'qty': qty[int0(p['product_id'])]}
        ],
        if (address != null) 'address_id': address,
        'wanted_date': isoDay(day),
        if (slot.isNotEmpty) 'time_slot': slot,
        'empties': empties,
        'pay': pay,
        if (_note.text.trim().isNotEmpty) 'notes': _note.text.trim(),
      });
      await widget.state.refresh();
      if (mounted) Navigator.pop(context, 'Your order is sent. The shop will confirm it shortly.');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _choice(String label, String? sub, bool on, VoidCallback tap) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        borderColor: on ? c.primary : null,
        color: on ? c.primaryContainer.withOpacity(.35) : null,
        onTap: tap,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(children: [
          Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: on ? c.primary : null),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (sub != null) Text(sub, style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _h(String t) => Padding(padding: const EdgeInsetsDirectional.fromSTEB(2, 16, 2, 8), child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Order water')),
      body: ListView(padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 120), children: [
        for (final p in products)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Panel(
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    Text('${rs(p['price'])} each', style: TextStyle(color: Theme.of(context).hintColor)),
                  ]),
                ),
                QtyStepper(value: qty[int0(p['product_id'])] ?? 0, max: 50, onChanged: (n) => setState(() => qty[int0(p['product_id'])] = n)),
              ]),
            ),
          ),
        if (addresses.isNotEmpty) ...[
          _h('Deliver to'),
          for (final a in addresses)
            _choice('${a['label']}', '${a['text']}', address == int0(a['address_id']), () => setState(() => address = int0(a['address_id']))),
        ],
        _h('When'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(label: const Text('Today'), selected: day == 0, onSelected: (_) => setState(() => day = 0)),
          ChoiceChip(label: const Text('Tomorrow'), selected: day == 1, onSelected: (_) => setState(() => day = 1)),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in const ['', 'Morning', 'Afternoon', 'Evening'])
            ChoiceChip(label: Text(s.isEmpty ? 'Any time' : s), selected: slot == s, onSelected: (_) => setState(() => slot = s)),
        ]),
        _h('Empty bottles'),
        _choice('I will give my empty bottles to the rider', null, empties == 'AT_DOOR', () => setState(() => empties = 'AT_DOOR')),
        _choice('I have no empty bottles', 'Bottle deposit or price is added', empties == 'NONE', () => setState(() => empties = 'NONE')),
        _h('Payment'),
        _choice('Pay the rider', 'Cash, JazzCash or Easypaisa', pay == 'ON_DELIVERY', () => setState(() => pay = 'ON_DELIVERY')),
        if (widget.state.hasKhata) _choice('Add to my khata', null, pay == 'KHATA', () => setState(() => pay = 'KHATA')),
        _h('Note for the shop (optional)'),
        TextField(controller: _note, maxLength: 300, decoration: InputDecoration(hintText: tr('Gate number, call before coming…'))),
      ]),
      bottomSheet: SafeArea(
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 14, 10),
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, border: Border(top: BorderSide(color: Theme.of(context).dividerColor))),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('About ${rs(total)}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                Text('Delivery charge and bottles are confirmed on delivery', style: TextStyle(fontSize: 11.5, color: Theme.of(context).hintColor)),
              ]),
            ),
            const SizedBox(width: 10),
            FilledButton(onPressed: _busy || count == 0 ? null : _send, child: Text(_busy ? 'Sending…' : 'Send order')),
          ]),
        ),
      ),
    );
  }
}
