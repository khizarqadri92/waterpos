import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../rider_state.dart';

/// Collect-first order: how many empty bottles were picked up (no money now)
class PickupScreen extends StatefulWidget {
  const PickupScreen({super.key, required this.state, required this.order});
  final RiderState state;
  final Map<String, dynamic> order;

  @override
  State<PickupScreen> createState() => _PickupScreenState();
}

class _PickupScreenState extends State<PickupScreen> {
  late int qty = ((widget.order['lines'] as List?) ?? const [])
      .where((l) => l['kind'] == 'WATER_RETURNABLE')
      .fold<int>(0, (a, l) => a + int0(l['qty']));
  final _note = TextEditingController();
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await widget.state.api.post('/deliveries/${widget.order['order_id']}/pickup', {'qty': qty, if (_note.text.trim().isNotEmpty) 'notes': _note.text.trim()});
      if (mounted) {
        toast(context, '$qty empties collected. Bring them to the shop for refilling.');
        Navigator.pop(context, true);
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    return Scaffold(
      appBar: AppBar(title: Text('Collect empties: ${o['customer_name']}')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text([o['address_line'], o['area']].where((x) => x != null).join(', ')),
        const SizedBox(height: 18),
        const Text('Empty bottles picked up', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Align(alignment: AlignmentDirectional.centerStart, child: QtyStepper(value: qty < 1 ? 1 : qty, min: 1, onChanged: (n) => setState(() => qty = n))),
        const SizedBox(height: 16),
        TextField(controller: _note, decoration: InputDecoration(labelText: tr('Note (optional)'), hintText: tr('e.g. one bottle cracked'))),
        const SizedBox(height: 10),
        Text('No money now: the customer pays when the refilled bottles are delivered.', style: TextStyle(color: Theme.of(context).hintColor)),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Picked up $qty empt${qty == 1 ? 'y' : 'ies'}')),
      ]),
    );
  }
}
