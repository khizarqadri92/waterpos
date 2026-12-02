import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';

const _methods = [('CASH', 'Cash'), ('JAZZCASH', 'JazzCash'), ('EASYPAISA', 'Easypaisa'), ('CARD', 'Card'), ('BANK', 'Bank')];
const _empties = [
  ('AT_DOOR', 'Rider collects at the door', 'He takes the empties when he delivers the full bottles.'),
  ('GIVEN_NOW', 'Customer gave the empties now', 'They are in the shop already; the rider only delivers.'),
  ('PICKUP_FIRST', 'Collect first, then deliver', 'The rider picks up the empties, they are refilled, then delivered.'),
  ('NONE', 'No empties (new bottles)', 'Bottle deposit or price is settled at the door.'),
];

/// Home delivery from the counter: where, when, empties, how it is paid, delivery charge
class DeliveryOrderScreen extends StatefulWidget {
  const DeliveryOrderScreen({super.key, required this.state, required this.customer, required this.lines, required this.feeInfo});
  final StaffState state;
  final Map<String, dynamic> customer;
  final List<CartLine> lines;
  final Map<String, dynamic>? feeInfo;

  @override
  State<DeliveryOrderScreen> createState() => _DeliveryOrderScreenState();
}

class _DeliveryOrderScreenState extends State<DeliveryOrderScreen> {
  List<Map<String, dynamic>>? addresses;
  int? addressId;
  int day = 0;
  String slot = '';
  String empties = 'AT_DOOR';
  late String plan = khataOk && widget.customer['billing_mode'] != 'PAY_NOW' ? 'KHATA' : 'COLLECT';
  String method = 'CASH';
  bool waive = false;
  final _paid = TextEditingController();
  final _notes = TextEditingController();
  String? _key;
  bool _busy = false;

  StaffState get s => widget.state;
  Map<String, dynamic> get c => widget.customer;
  bool get khataOk => (c['billing_mode'] ?? 'CREDIT') != 'PAY_NOW' && s.can(['sales.credit', 'deliveries.manage']);
  int get refills => widget.lines.where((l) => l.isWater).fold<int>(0, (a, l) => a + l.qty);
  DeliveryFee get fee => DeliveryFee.of(widget.feeInfo, widget.lines, waived: waive);
  num get goods => widget.lines.fold<num>(0, (a, l) => a + l.goods);
  num get total => goods + fee.amount;

  @override
  void initState() {
    super.initState();
    _paid.text = '${total.round()}';
    _paid.addListener(() => setState(() => _key = null));
    _loadAddresses();
  }

  Future<void> _loadAddresses() async {
    try {
      final r = await s.api.get('/customers/${c['customer_id']}/addresses');
      final list = ((r as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final def = list.where((a) => a['is_default'] == true);
      setState(() {
        addresses = list;
        addressId = def.isNotEmpty ? int0(def.first['address_id']) : list.isNotEmpty ? int0(list.first['address_id']) : null;
      });
    } catch (_) {
      setState(() => addresses = []);
    }
  }

  Future<void> _place() async {
    setState(() => _busy = true);
    _key ??= ApiClient.newKey();
    final emptiesBack = empties == 'NONE' ? 0 : refills;
    final paid = num.tryParse(_paid.text) ?? 0;
    // spread the expected empties over the refill lines
    var left = emptiesBack;
    final apiLines = <Map<String, dynamic>>[];
    for (final l in widget.lines) {
      if (l.isWater) {
        final e = l.qty < left ? l.qty : left;
        left -= e;
        apiLines.add({'product_id': l.productId, 'qty': l.qty, 'expected_empties': e});
      } else {
        apiLines.add({'product_id': l.productId, 'qty': l.qty});
      }
    }
    try {
      final r = await s.api.postOnce('/branches/${s.branchId}/delivery-orders/counter', {
        'customer_id': c['customer_id'],
        'requested_date': isoDay(day),
        'time_slot': slot.isEmpty ? null : slot,
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        'lines': apiLines,
        'plan': plan,
        'payment': plan == 'PAID' && paid > 0 ? {'method': method, 'amount': paid} : null,
        'no_delivery_charge': waive,
        'pickup_first': empties == 'PICKUP_FIRST' || empties == 'GIVEN_NOW',
        'empties_now': empties == 'GIVEN_NOW' ? emptiesBack : null,
        'address_id': addressId,
      }, _key!);
      if (mounted) Navigator.pop(context, Map<String, dynamic>.from(r as Map));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.status == 0 ? "Can't reach the server. Press Place order again; it won't be placed twice." : e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _choice(String title, String? sub, bool on, VoidCallback tap) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        onTap: tap,
        borderColor: on ? cs.primary : null,
        color: on ? cs.primary.withOpacity(.07) : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(children: [
          Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: on ? cs.primary : Theme.of(context).hintColor),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (sub != null) Text(sub, style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _row(String a, String b, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(a, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
          Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final bal = balanceText(c['account_balance'] ?? c['balance']);
    return Scaffold(
      appBar: AppBar(title: Text('Delivery for ${c['full_name']}')),
      body: ListView(padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 24), children: [
        Text('${c['phone'] ?? ''} · ${bal.text.replaceFirst('You owe', 'Owes')}', style: TextStyle(color: hint)),
        const SectionHeader('Deliver to'),
        if (addresses == null)
          const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
        else if (addresses!.isEmpty)
          Text('No address saved for this customer. Add one on the website (Customers > Addresses), or write it in the note.',
              style: TextStyle(color: hint))
        else
          for (final a in addresses!)
            _choice('${a['label'] ?? 'Address'}${a['is_default'] == true ? ' (main)' : ''}',
                [a['address_line'], a['area'], a['landmark']].where((x) => x != null && '$x'.isNotEmpty).join(', '),
                addressId == int0(a['address_id']), () => setState(() => addressId = int0(a['address_id']))),
        const SectionHeader('When'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(label: const Text('Today'), selected: day == 0, onSelected: (_) => setState(() => day = 0)),
          ChoiceChip(label: const Text('Tomorrow'), selected: day == 1, onSelected: (_) => setState(() => day = 1)),
          for (final t in const ['', 'Morning', 'Afternoon', 'Evening'])
            ChoiceChip(label: Text(t.isEmpty ? 'Any time' : t), selected: slot == t, onSelected: (_) => setState(() => slot = t)),
        ]),
        if (refills > 0) ...[
          const SectionHeader('Empty bottles'),
          for (final e in _empties) _choice(e.$2, e.$3, empties == e.$1, () => setState(() => empties = e.$1)),
        ],
        const SectionHeader('Payment'),
        _choice('Rider collects the money', 'Cash, JazzCash or Easypaisa at the door', plan == 'COLLECT', () => setState(() { plan = 'COLLECT'; _key = null; })),
        _choice('Paid now at the counter', 'The rider collects nothing (or only what is left)', plan == 'PAID', () => setState(() { plan = 'PAID'; _key = null; })),
        if (khataOk)
          _choice('On khata', c['billing_mode'] == 'MONTHLY' ? "Goes on this month's bill" : 'The customer pays later',
              plan == 'KHATA', () => setState(() { plan = 'KHATA'; _key = null; })),
        if (plan == 'PAID') ...[
          const SizedBox(height: 4),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in _methods) ChoiceChip(label: Text(m.$2), selected: method == m.$1, onSelected: (_) => setState(() { method = m.$1; _key = null; })),
          ]),
          const SizedBox(height: 10),
          TextField(controller: _paid, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Amount received now'))),
        ],
        const SectionHeader('Order'),
        Panel(
          child: Column(children: [
            for (final l in widget.lines) _row('${l.qty} × ${l.product['name']}', rs(l.goods)),
            if (fee.active)
              for (final r in fee.rows) _row(r.$1, waive ? 'Free' : (r.$2 == 0 ? 'Free' : rs(r.$2))),
            if (fee.active && fee.rows.any((r) => r.$2 > 0))
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('No delivery charge this time'),
                value: waive,
                onChanged: (v) => setState(() { waive = v; _key = null; _paid.text = '${total.round()}'; }),
              ),
            const Divider(),
            _row('Total', rs(total), bold: true),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Bottle deposits for bottles without an empty are added at the door.', style: TextStyle(fontSize: 12, color: hint)),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        TextField(controller: _notes, maxLength: 300, decoration: InputDecoration(labelText: tr('Note for the rider (optional)'), hintText: tr('Gate number, call before coming…'))),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _place,
          icon: const Icon(Icons.local_shipping_rounded),
          label: Text(_busy ? 'Placing…' : 'Place delivery order'),
        ),
      ]),
    );
  }
}
