import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';
import 'customer_picker.dart';
import 'delivery_order_screen.dart';

/// Counter: choose a customer (or walk-in), tap products, bottles in/out, charge
class CounterTab extends StatefulWidget {
  const CounterTab({super.key, required this.state});
  final StaffState state;

  @override
  State<CounterTab> createState() => _CounterTabState();
}

class _CounterTabState extends State<CounterTab> {
  List<Map<String, dynamic>>? products;
  Map<String, dynamic>? customer;
  bool delivery = false;                 // false: self pick-up at the counter; true: home delivery
  Map<String, dynamic>? feeInfo;         // this customer's delivery charge
  final List<CartLine> lines = [];
  String? error;

  StaffState get s => widget.state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await s.api.get('/branches/${s.branchId}/pos-products', query: {'customer_id': customer?['customer_id']});
      final ps = ((r as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).where((p) => p['kind'] != 'SERVICE').toList();
      final byId = {for (final p in ps) int0(p['product_id']): p};
      // keep the cart, with this customer's prices
      for (var i = 0; i < lines.length; i++) {
        final p = byId[lines[i].productId];
        if (p != null) lines[i] = CartLine(product: p, qty: lines[i].qty, empties: lines[i].empties, mode: lines[i].mode);
      }
      Map<String, dynamic>? fee;
      if (s.can(['deliveries.manage', 'deliveries.create', 'sales.create'])) {
        try {
          fee = Map<String, dynamic>.from(await s.api.get('/branches/${s.branchId}/delivery-charge', query: {'customer_id': customer?['customer_id']}) as Map);
        } catch (_) {}
      }
      if (mounted) setState(() { products = ps; feeInfo = fee; error = null; });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  /// Delivery: the bottles go out full; empties and bottle deposits are settled by the rider at the door
  DeliveryFee get fee => DeliveryFee.of(feeInfo, lines);
  num get deliveryTotal => lines.fold<num>(0, (a, l) => a + l.goods) + fee.amount;

  Future<void> _setDelivery(bool v) async {
    if (v && customer == null) {
      final c = await pickCustomer(context, s);
      if (c == null) return;
      customer = c;
      _load();
    }
    setState(() => delivery = v);
  }

  Future<void> _placeOrder() async {
    final r = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => DeliveryOrderScreen(state: s, customer: customer!, lines: lines, feeInfo: feeInfo)),
    );
    if (r == null || !mounted) return;
    setState(() { lines.clear(); customer = null; delivery = false; });
    s.changed();
    _load();
    toast(context, 'Delivery order ${r['order_no'] ?? ''} placed. Give it to a rider on Deliveries.');
  }

  void _add(Map<String, dynamic> p) {
    setState(() {
      final at = lines.indexWhere((l) => l.productId == int0(p['product_id']));
      if (at >= 0) {
        lines[at].qty++;
        if (lines[at].isWater) lines[at].empties++;
      } else {
        final water = p['kind'] == 'WATER_RETURNABLE';
        lines.add(CartLine(product: p, qty: 1, empties: water ? 1 : 0, mode: customer == null ? 'SOLD' : 'DEPOSIT'));
      }
    });
  }

  num get total => lines.fold<num>(0, (a, l) => a + l.total);

  Future<void> _chooseCustomer() async {
    final c = await pickCustomer(context, s);
    if (c == null) return;
    setState(() {
      customer = c;
      for (final l in lines) {
        if (l.mode == 'SOLD') l.mode = 'DEPOSIT';
      }
    });
    _load();
  }

  /// Customers on khata (not "pay now") can take the goods and pay later
  bool get canKhata => customer != null && (customer!['billing_mode'] ?? 'CREDIT') != 'PAY_NOW';

  Future<void> _khata() async {
    final c = customer!;
    final before = num0(c['account_balance'] ?? c['balance']);
    final limit = num0(c['credit_limit']);
    final after = before + total;
    final over = c['billing_mode'] == 'CREDIT' && limit > 0 && after > limit;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Put on khata?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${c['full_name']} takes the goods now and pays later.'),
          const SizedBox(height: 12),
          _row('This sale', rs(total)),
          _row('Khata now', balanceText(before).text.replaceFirst('You owe', 'Owes')),
          _row('Khata after', 'Owes ${rs(after)}', bold: true),
          if (c['billing_mode'] == 'MONTHLY') const Padding(padding: EdgeInsets.only(top: 8), child: Text('It goes on this month\'s bill.')),
          if (over)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('This is over the khata limit of ${rs(limit)}.', style: const TextStyle(color: kBad, fontWeight: FontWeight.w600)),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Put on khata')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final key = ApiClient.newKey();
    try {
      final r = Map<String, dynamic>.from(await s.api.postOnce('/branches/${s.branchId}/sales', {
        'customer_id': c['customer_id'],
        'lines': lines.map((l) => l.toApi()).toList(),
        'payments': [],
      }, key) as Map);
      await _done(r);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Widget _row(String a, String b, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(a)),
          Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
        ]),
      );

  Future<void> _charge() async {
    final r = await Navigator.push<Map<String, dynamic>>(
        context, MaterialPageRoute(builder: (_) => _Checkout(state: s, customer: customer, lines: lines, total: total)));
    if (r == null || !mounted) return;
    await _done(r);
  }

  Future<void> _done(Map<String, dynamic> r) async {
    if (!mounted) return;
    setState(() { lines.clear(); customer = null; });
    s.changed();
    _load();
    final bal = balanceText(r['customer_balance']);
    final paid = num0(r['paid_amount']);
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.check_circle_rounded, color: kOk, size: 52),
        title: Text('Sale ${r['invoice_no'] ?? ''}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          _row('Total', rs(r['grand_total']), bold: true),
          _row('Received', paid > 0 ? rs(paid) : 'Nothing (on khata)'),
          if (r['customer_balance'] != null) _row('Account', bal.text.replaceFirst('You owe', 'Owes')),
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Next sale'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ps = products;
    if (ps == null) return StateView(error: error, onRetry: _load);
    final hint = Theme.of(context).hintColor;
    return Column(children: [
      Expanded(
        child: ListView(padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 12), children: [
          Panel(
            onTap: _chooseCustomer,
            child: Row(children: [
              customer == null
                  ? Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(color: Theme.of(context).inputDecorationTheme.fillColor, shape: BoxShape.circle),
                      child: Icon(Icons.person_search_outlined, color: hint),
                    )
                  : InitialsAvatar('${customer!['full_name'] ?? ''}'),
              const SizedBox(width: 12),
              Expanded(
                child: customer == null
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Walk-in sale', style: TextStyle(fontWeight: FontWeight.w700)),
                        Text('Tap to choose a customer', style: TextStyle(fontSize: 12.5, color: hint)),
                      ])
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${customer!['full_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('${customer!['phone'] ?? ''} · ${balanceText(customer!['account_balance'] ?? customer!['balance']).text.replaceFirst('You owe', 'Owes')}',
                            style: TextStyle(fontSize: 12.5, color: hint)),
                      ]),
              ),
              if (customer != null) IconButton(onPressed: () { setState(() { customer = null; delivery = false; }); _load(); }, icon: const Icon(Icons.close)),
            ]),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              segments: [
                const ButtonSegment(value: false, icon: Icon(Icons.storefront_outlined), label: Text('Self pick-up')),
                ButtonSegment(
                  value: true,
                  icon: const Icon(Icons.local_shipping_outlined),
                  label: Text(fee.active && fee.amount > 0 ? 'Delivery + ${rs(fee.amount)}' : 'Home delivery'),
                ),
              ],
              selected: {delivery},
              showSelectedIcon: false,
              onSelectionChanged: (v) => _setDelivery(v.first),
            ),
          ),
          if (delivery)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Full bottles go out with a rider; empties and bottle deposits are settled at the door.',
                  style: TextStyle(fontSize: 12.5, color: hint)),
            ),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 2.05,
            children: [
              for (final p in ps)
                Panel(
                  onTap: () => _add(p),
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withOpacity(.10), borderRadius: BorderRadius.circular(12)),
                      child: Icon(p['kind'] == 'RETAIL' ? Icons.shopping_bag_outlined : Icons.water_drop_outlined,
                          color: Theme.of(context).colorScheme.primary, size: 21),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text('${p['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, height: 1.15)),
                        const SizedBox(height: 3),
                        Text(rs(p['unit_price']), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                    if (lines.any((l) => l.productId == int0(p['product_id'])))
                      CircleAvatar(
                        radius: 11,
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        child: Text('${lines.firstWhere((l) => l.productId == int0(p['product_id'])).qty}',
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                  ]),
                ),
            ],
          ),
          if (lines.isNotEmpty) ...[
            const SizedBox(height: 14),
            SectionHeader('Current sale', trailing: TextButton(onPressed: () => setState(lines.clear), child: const Text('Clear'))),
            for (final l in lines) _line(l),
          ],
        ]),
      ),
      if (lines.isNotEmpty)
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, border: Border(top: BorderSide(color: Theme.of(context).dividerColor))),
            child: Row(children: [
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${lines.fold<int>(0, (a, l) => a + l.qty)} items · ${customer == null ? 'walk-in' : customer!['full_name']}${delivery ? ' · delivery' : ''}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: hint)),
                  Text(rs(delivery ? deliveryTotal : total), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -.5)),
                ]),
              ),
              if (delivery)
                FilledButton.icon(onPressed: _placeOrder, icon: const Icon(Icons.local_shipping_rounded), label: const Text('Place order'))
              else ...[
              if (canKhata) ...[
                OutlinedButton.icon(onPressed: _khata, icon: const Icon(Icons.menu_book_outlined, size: 19), label: const Text('On khata')),
                const SizedBox(width: 8),
              ],
              FilledButton.icon(onPressed: _charge, icon: const Icon(Icons.point_of_sale_rounded), label: const Text('Charge')),
              ],
            ]),
          ),
        ),
    ]);
  }

  Widget _line(CartLine l) {
    final hint = Theme.of(context).hintColor;
    final p = l.product;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
            Text(rs(delivery ? l.goods : l.total), style: const TextStyle(fontWeight: FontWeight.w700)),
            IconButton(onPressed: () => setState(() => lines.remove(l)), icon: const Icon(Icons.close, size: 18), tooltip: tr('Remove')),
          ]),
          if (delivery)
            Row(children: [
              Expanded(child: Text(l.isWater ? 'Full bottles to deliver' : 'Quantity', style: TextStyle(fontSize: 12.5, color: hint))),
              QtyStepper(value: l.qty, min: 1, onChanged: (n) => setState(() { l.qty = n; if (l.isWater) l.empties = n; })),
            ])
          else if (l.isWater) ...[
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Full out', style: TextStyle(fontSize: 12.5, color: hint)),
                QtyStepper(value: l.qty, min: 1, onChanged: (n) => setState(() => l.qty = n)),
              ])),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Empty in', style: TextStyle(fontSize: 12.5, color: hint)),
                QtyStepper(value: l.empties, max: customer == null ? l.qty : 99, onChanged: (n) => setState(() => l.empties = n)),
              ])),
            ]),
            if (l.issued > 0) ...[
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: [
                  if (customer != null) ButtonSegment(value: 'DEPOSIT', label: Text('Deposit ${rs(p['deposit_per_bottle'])}')),
                  if (customer != null) const ButtonSegment(value: 'LOAN', label: Text('Loan')),
                  ButtonSegment(value: 'SOLD', label: Text('Sell ${rs(p['bottle_price'])}')),
                ],
                selected: {customer == null ? 'SOLD' : l.mode},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => l.mode = v.first),
              ),
            ],
          ] else
            QtyStepper(value: l.qty, min: 1, onChanged: (n) => setState(() => l.qty = n)),
        ]),
      ),
    );
  }
}

const _methods = [('CASH', 'Cash'), ('JAZZCASH', 'JazzCash'), ('EASYPAISA', 'Easypaisa'), ('CARD', 'Card'), ('BANK', 'Bank')];

class _Checkout extends StatefulWidget {
  const _Checkout({required this.state, required this.customer, required this.lines, required this.total});
  final StaffState state;
  final Map<String, dynamic>? customer;
  final List<CartLine> lines;
  final num total;

  @override
  State<_Checkout> createState() => _CheckoutState();
}

class _CheckoutState extends State<_Checkout> {
  String method = 'CASH';
  bool khata = false;
  late final _amount = TextEditingController(text: '${widget.total.round()}');
  final String _key = ApiClient.newKey();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _amount.addListener(() => setState(() {}));
  }

  num get paid => khata ? 0 : (num.tryParse(_amount.text) ?? 0);

  Future<void> _save() async {
    setState(() => _busy = true);
    final s = widget.state;
    try {
      final r = await s.api.postOnce('/branches/${s.branchId}/sales', {
        if (widget.customer != null) 'customer_id': widget.customer!['customer_id'],
        'lines': widget.lines.map((l) => l.toApi()).toList(),
        'payments': paid > 0 ? [{'method': method, 'amount': paid > widget.total ? widget.total : paid}] : [],
      }, _key);
      if (mounted) Navigator.pop(context, Map<String, dynamic>.from(r as Map));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.status == 0 ? 'No connection. Press Charge again; it will not be saved twice.' : e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    final short = widget.total - paid;
    final khataOk = c != null && (c['billing_mode'] ?? 'CREDIT') != 'PAY_NOW';
    final walkInShort = !khataOk && short > 0.5;
    return Scaffold(
      appBar: AppBar(title: Text('Charge ${rs(widget.total)}')),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        Text(c == null ? 'Walk-in sale' : '${c['full_name']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        for (final l in widget.lines) Text('${l.qty} × ${l.product['name']}${l.isWater && l.empties > 0 ? ' (${l.empties} empty back)' : ''}  ${rs(l.total)}'),
        const Divider(height: 24),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in _methods) ChoiceChip(label: Text(m.$2), selected: !khata && method == m.$1, onSelected: (_) => setState(() { method = m.$1; khata = false; })),
          if (khataOk) ChoiceChip(label: const Text('All on khata'), selected: khata, onSelected: (_) => setState(() => khata = true)),
        ]),
        if (!khata) ...[
          const SizedBox(height: 12),
          TextField(controller: _amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Amount received'))),
          if (short > 0.5 && khataOk) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${rs(short)} goes on ${c!['full_name']}\'s khata')),
          if (short < -0.5) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Change to give: ${rs(-short)}', style: const TextStyle(fontWeight: FontWeight.w700))),
        ],
        if (walkInShort)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(c == null ? 'A walk-in sale must be paid in full. Choose a customer to put it on khata.' : '${c['full_name']} pays now (no khata): take the full amount.',
                style: const TextStyle(color: kBad)),
          ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: _busy || walkInShort ? null : _save,
          child: Text(_busy ? 'Saving…' : khata ? 'Save on khata' : 'Received ${rs(paid > widget.total ? widget.total : paid)}'),
        ),
      ]),
    );
  }
}
