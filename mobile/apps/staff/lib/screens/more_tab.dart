import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';

const methodName = {'CASH': 'Cash', 'JAZZCASH': 'JazzCash', 'EASYPAISA': 'Easypaisa', 'BANK': 'Bank transfer', 'CARD': 'Card'};

/// Payments customers sent from their app (confirm = bill paid), and bills still to pay
class KhataScreen extends StatefulWidget {
  const KhataScreen({super.key, required this.state});
  final StaffState state;

  @override
  State<KhataScreen> createState() => _KhataScreenState();
}

class _KhataScreenState extends State<KhataScreen> {
  List<Map<String, dynamic>> claims = [];
  List<Map<String, dynamic>>? bills;
  String? error;
  StaffState get s => widget.state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        s.api.get('/branches/${s.branchId}/payment-claims').catchError((_) => <dynamic>[]),
        s.api.get('/branches/${s.branchId}/bills', query: {'status': 'UNPAID', 'limit': 300}).catchError((_) => <dynamic>[]),
      ]);
      List<Map<String, dynamic>> m(dynamic x) => ((x as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (mounted) setState(() { claims = m(r[0]); bills = m(r[1]); error = null; });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _confirm(Map c) async {
    final amount = TextEditingController(text: '${num0(c['amount']).round()}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Confirm ${methodName[c['method']] ?? c['method']} payment'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${c['customer_name']}${c['reference'] != null ? '\nTransaction ${c['reference']}' : ''}'),
          const SizedBox(height: 10),
          TextField(controller: amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Amount received'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Confirm: mark paid')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final r = Map<String, dynamic>.from(await s.api.post('/payment-claims/${c['claim_id']}/confirm', {'amount': num.tryParse(amount.text)}) as Map);
      if (mounted) {
        toast(context, c['bill_no'] == null
            ? 'Payment recorded.'
            : num0(r['bill_remaining']) <= 0.5 ? '${c['bill_no']} is paid.' : '${rs(r['bill_remaining'])} still to pay on ${c['bill_no']}.');
      }
      s.changed();
      _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _reject(Map c) async {
    final t = TextEditingController(text: 'Payment not received yet');
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Payment not found'),
        content: TextField(controller: t, maxLines: 2, decoration: InputDecoration(labelText: tr('Reason (the customer sees this)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, t.text.trim()), child: const Text('Send')),
        ],
      ),
    );
    if (reason == null || reason.length < 2) return;
    try {
      await s.api.post('/payment-claims/${c['claim_id']}/reject', {'reply': reason});
      _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final bs = bills;
    return Scaffold(
      appBar: AppBar(title: const Text('Khata & bills')),
      body: bs == null
          ? StateView(error: error, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(14), children: [
                Row(children: [
                  const Text('Payments to check', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 8),
                  if (claims.isNotEmpty) Tag('${claims.length}', color: kBad),
                ]),
                Text('Customers sent these from their app. Check your account or the cash, then confirm.', style: TextStyle(color: hint)),
                const SizedBox(height: 8),
                if (claims.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Nothing to check.')),
                for (final c in claims)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Panel(
                      borderColor: Theme.of(context).colorScheme.primary,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text('${c['customer_name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                          Tag(methodName[c['method']] ?? '${c['method']}'),
                        ]),
                        Text('${rs(c['amount'])}${c['reference'] != null ? ' · transaction ${c['reference']}' : ''}${c['bill_no'] != null ? ' · for ${c['bill_no']}' : ''}'),
                        Text(when(c['created_at']), style: TextStyle(fontSize: 12, color: hint)),
                        if (s.can(['payments.receive']))
                          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            TextButton(onPressed: () => _reject(c), child: const Text('Not found')),
                            FilledButton(onPressed: () => _confirm(c), child: const Text('Confirm')),
                          ]),
                      ]),
                    ),
                  ),
                const SizedBox(height: 14),
                Row(children: [
                  const Text('Bills still to pay', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 8),
                  Tag('${bs.length}'),
                ]),
                const SizedBox(height: 8),
                if (bs.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('All bills are paid.')),
                for (final b in bs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Panel(
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${b['customer_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text('${b['bill_no']} · ${dayShort(b['period_from'])} to ${dayShort(b['period_to'])}', style: TextStyle(fontSize: 12.5, color: hint)),
                          ]),
                        ),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(rs(b['remaining']), style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text(b['overdue'] == true ? 'Overdue' : 'Due ${dayShort(b['due_date'])}',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: b['overdue'] == true ? kBad : kWarn)),
                        ]),
                      ]),
                    ),
                  ),
              ]),
            ),
    );
  }
}

/// Today's sales at this branch
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key, required this.state});
  final StaffState state;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  List<Map<String, dynamic>>? rows;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = widget.state;
    try {
      final r = await s.api.get('/branches/${s.branchId}/sales');
      if (mounted) setState(() => rows = ((r as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList());
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rs0 = rows;
    final hint = Theme.of(context).hintColor;
    return Scaffold(
      appBar: AppBar(title: const Text("Today's sales")),
      body: rs0 == null
          ? StateView(error: error, onRetry: _load)
          : ListView(padding: const EdgeInsets.all(14), children: [
              Text('${rs0.where((x) => x['status'] != 'VOID').length} sales · ${rs(rs0.where((x) => x['status'] != 'VOID').fold<num>(0, (a, x) => a + num0(x['grand_total'])))}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final x in rs0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Panel(
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${x['customer_name'] ?? 'Walk-in'}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text('${x['invoice_no']} · ${when(x['created_at'])}', style: TextStyle(fontSize: 12.5, color: hint)),
                        ]),
                      ),
                      Text(x['status'] == 'VOID' ? 'Cancelled' : rs(x['grand_total']),
                          style: TextStyle(fontWeight: FontWeight.w700, color: x['status'] == 'VOID' ? hint : null)),
                    ]),
                  ),
                ),
            ]),
    );
  }
}

/// Close the day: expected cash, count the drawer, difference
class CloseDayScreen extends StatefulWidget {
  const CloseDayScreen({super.key, required this.state});
  final StaffState state;

  @override
  State<CloseDayScreen> createState() => _CloseDayScreenState();
}

class _CloseDayScreenState extends State<CloseDayScreen> {
  Map<String, dynamic>? d;
  List<Map<String, dynamic>> riders = [];
  String? error;
  final _count = TextEditingController();
  final _left = TextEditingController(text: '0');
  final _notes = TextEditingController();
  bool _busy = false;
  StaffState get s => widget.state;

  @override
  void initState() {
    super.initState();
    _count.addListener(() => setState(() {}));
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        s.api.get('/branches/${s.branchId}/day-summary'),
        s.api.get('/branches/${s.branchId}/riders').catchError((_) => <dynamic>[]),
      ]);
      if (mounted) {
        setState(() {
          d = Map<String, dynamic>.from(r[0] as Map);
          riders = ((r[1] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _close() async {
    setState(() => _busy = true);
    try {
      await s.api.post('/branches/${s.branchId}/day-closing', {
        'cash_counted': num.tryParse(_count.text) ?? 0,
        'cash_left': num.tryParse(_left.text) ?? 0,
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
      });
      if (mounted) {
        toast(context, 'Day closed.');
        Navigator.pop(context);
      }
      s.changed();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dd = d;
    final hint = Theme.of(context).hintColor;
    Widget row(String a, dynamic v, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(fontWeight: bold ? FontWeight.w700 : null))),
            Text(rs(v), style: TextStyle(fontWeight: bold ? FontWeight.w700 : null)),
          ]),
        );
    final out = riders.where((r) => int0(r['open_today']) > 0 || num0(r['cash_to_hand_in']) > 0.5 || int0(r['filled_on_vehicle']) + int0(r['empty_on_vehicle']) > 0).toList();
    final counted = num.tryParse(_count.text);
    final expected = num0(dd?['expected_cash']);
    return Scaffold(
      appBar: AppBar(title: const Text('Close the day')),
      body: dd == null
          ? StateView(error: error, onRetry: _load)
          : ListView(padding: const EdgeInsets.all(14), children: [
              if (dd['closing'] != null)
                Panel(color: kOk.withOpacity(.08), child: Text('This day is already closed: counted ${rs(dd['closing']['cash_counted'])}.')),
              if (out.isNotEmpty) ...[
                Panel(
                  color: kWarn.withOpacity(.08),
                  borderColor: kWarn.withOpacity(.4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Riders still out', style: TextStyle(fontWeight: FontWeight.w700)),
                    for (final r in out)
                      Text('${r['rider_name']}: ${r['open_today'] ?? 0} open, cash ${rs(r['cash_to_hand_in'])}, ${r['filled_on_vehicle'] ?? 0} full + ${r['empty_on_vehicle'] ?? 0} empty on vehicle'),
                    const SizedBox(height: 4),
                    Text('Settle them on the website first, or close anyway.', style: TextStyle(color: hint)),
                  ]),
                ),
                const SizedBox(height: 10),
              ],
              Panel(
                child: Column(children: [
                  row('Cash in the drawer this morning', dd['opening_cash']),
                  row('Cash sales at the counter', dd['counter_cash']),
                  row('Cash handed in by riders', dd['rider_cash_handed_in']),
                  row('Paid out of the drawer (expenses)', -num0(dd['expenses_from_drawer'])),
                  row('Deposits returned in cash', -num0(dd['deposit_refunds_cash'])),
                  const Divider(),
                  row('Cash that should be in the drawer', expected, bold: true),
                ]),
              ),
              const SizedBox(height: 12),
              TextField(controller: _count, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Cash counted now'))),
              if (counted != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    (counted - expected).abs() < 0.5 ? 'Matches.' : counted > expected ? 'Extra ${rs(counted - expected)}' : 'Short ${rs(expected - counted)}',
                    style: TextStyle(fontWeight: FontWeight.w700, color: (counted - expected).abs() < 0.5 ? kOk : kWarn),
                  ),
                ),
              const SizedBox(height: 10),
              TextField(controller: _left, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Cash left in the drawer for tomorrow'))),
              const SizedBox(height: 10),
              TextField(controller: _notes, decoration: InputDecoration(labelText: tr('Note (optional)'))),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy || counted == null ? null : _close,
                child: Text(_busy ? 'Closing…' : out.isNotEmpty ? 'Close the day anyway' : 'Close the day'),
              ),
            ]),
    );
  }
}
