import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';

/// Customers: search, owe money, have our bottles; open one to call, take a payment or give app access
class CustomersTab extends StatefulWidget {
  const CustomersTab({super.key, required this.state});
  final StaffState state;

  @override
  State<CustomersTab> createState() => _CustomersTabState();
}

class _CustomersTabState extends State<CustomersTab> {
  List<Map<String, dynamic>>? rows;
  String show = 'active';
  final _q = TextEditingController();
  Timer? _t;
  String? error;
  int _seen = -1;

  StaffState get s => widget.state;

  @override
  void initState() {
    super.initState();
    s.addListener(_maybe);
    _load();
  }

  @override
  void dispose() {
    s.removeListener(_maybe);
    super.dispose();
  }

  void _maybe() {
    if (_seen != s.dataVersion) _load();
  }

  Future<void> _load() async {
    _seen = s.dataVersion;
    try {
      final r = await s.api.get('/customers', query: {'branch_id': s.branchId, 'show': show, 'q': _q.text.trim().isEmpty ? null : _q.text.trim(), 'limit': 200});
      if (mounted) setState(() { rows = ((r as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList(); error = null; });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final rs0 = rows;
    return Column(children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 6),
        child: TextField(
          controller: _q,
          onChanged: (_) { _t?.cancel(); _t = Timer(const Duration(milliseconds: 350), _load); },
          decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: tr('Name, phone, code or area')),
        ),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          for (final f in const [('active', 'Active'), ('owes', 'Owe money'), ('bottles', 'Have our bottles'), ('all', 'All')])
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ChoiceChip(label: Text(f.$2), selected: show == f.$1, onSelected: (_) { setState(() => show = f.$1); _load(); }),
            ),
        ]),
      ),
      Expanded(
        child: rs0 == null
            ? StateView(error: error, onRetry: _load)
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView.separated(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 24),
                  itemCount: rs0.length + 1,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (c, i) {
                    if (i == 0) {
                      final owed = rs0.fold<num>(0, (a, r) => a + (num0(r['account_balance']) > 0 ? num0(r['account_balance']) : 0));
                      return Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(2, 4, 2, 2),
                        child: Text('${rs0.length} customers · they owe ${rs(owed)}', style: TextStyle(color: hint, fontWeight: FontWeight.w500)),
                      );
                    }
                    final r = rs0[i - 1];
                    final bal = balanceText(r['account_balance']);
                    return ListRow(
                      leading: InitialsAvatar('${r['full_name'] ?? ''}'),
                      title: '${r['full_name']}',
                      subtitle: [r['phone'], r['area']].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
                      trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                        Tag(bal.tone == 1 ? 'Owes ${rs(r['account_balance'])}' : bal.tone == 2 ? 'Advance' : 'Clear', color: bal.tone == 1 ? kWarn : kOk),
                        if (int0(r['bottles_held']) > 0)
                          Padding(padding: const EdgeInsets.only(top: 4), child: Text('${r['bottles_held']} bottles', style: TextStyle(fontSize: 12, color: hint))),
                      ]),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerScreen(state: s, customerId: int0(r['customer_id'])))),
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}

const _methods = [('CASH', 'Cash'), ('JAZZCASH', 'JazzCash'), ('EASYPAISA', 'Easypaisa'), ('BANK', 'Bank'), ('CARD', 'Card')];

/// One customer: balance and bottles, call / WhatsApp, receive a payment, customer app access
class CustomerScreen extends StatefulWidget {
  const CustomerScreen({super.key, required this.state, required this.customerId});
  final StaffState state;
  final int customerId;

  @override
  State<CustomerScreen> createState() => _CustomerScreenState();
}

class _CustomerScreenState extends State<CustomerScreen> {
  Map<String, dynamic>? c;
  Map<String, dynamic>? app;
  String? error;

  StaffState get s => widget.state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await s.api.get('/customers/${widget.customerId}');
      Map<String, dynamic>? a;
      try {
        a = Map<String, dynamic>.from(await s.api.get('/customers/${widget.customerId}/app-access') as Map);
      } catch (_) {}
      if (mounted) setState(() { c = Map<String, dynamic>.from(r as Map); app = a; error = null; });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _pay() async {
    final amount = TextEditingController(text: num0(c!['account_balance']) > 0 ? '${num0(c!['account_balance']).round()}' : '');
    final ref = TextEditingController();
    var method = 'CASH';
    final key = ApiClient.newKey();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Padding(
          padding: EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Receive payment: ${c!['full_name']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in _methods) ChoiceChip(label: Text(m.$2), selected: method == m.$1, onSelected: (_) => set(() => method = m.$1)),
            ]),
            const SizedBox(height: 10),
            TextField(controller: amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Amount'))),
            if (method != 'CASH') ...[
              const SizedBox(height: 10),
              TextField(controller: ref, decoration: InputDecoration(labelText: tr('Reference / transaction ID (optional)'))),
            ],
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () async {
                final a = num.tryParse(amount.text) ?? 0;
                if (a <= 0) return;
                try {
                  await s.api.postOnce('/branches/${s.branchId}/payments',
                      {'customer_id': widget.customerId, 'amount': a, 'method': method, if (ref.text.trim().isNotEmpty) 'reference': ref.text.trim()}, key);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } on ApiException catch (e) {
                  if (ctx.mounted) toast(ctx, e.message, error: true);
                }
              },
              child: const Text('Save payment'),
            ),
          ]),
        ),
      ),
    );
    if (ok == true) {
      if (mounted) toast(context, 'Payment saved.');
      s.changed();
      _load();
    }
  }

  Future<void> _giveApp() async {
    try {
      final r = Map<String, dynamic>.from(await s.api.post('/customers/${widget.customerId}/app-access') as Map);
      if (!mounted) return;
      final link = '${s.api.baseUrl}/my/';
      await showDialog(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Customer app access'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Mobile: ${r['phone']}'),
            const SizedBox(height: 6),
            Text('PIN: ${r['pin']}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: 4)),
            const SizedBox(height: 6),
            const Text('Shown only now. Send it to the customer.'),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close')),
            FilledButton.icon(
              onPressed: () => openWhatsApp('${r['phone']}',
                  'Assalam-o-Alaikum ${r['name']}! You can now order water from ${s.shop?['name'] ?? 'our shop'} on your phone and see your account.\n'
                  'Get the My Water app or open: $link\nMobile: ${r['phone']}\nPIN: ${r['pin']}'),
              icon: const Icon(Icons.chat),
              label: const Text('Send on WhatsApp'),
            ),
          ],
        ),
      );
      _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cc = c;
    final hint = Theme.of(context).hintColor;
    return Scaffold(
      appBar: AppBar(title: Text(cc == null ? 'Customer' : '${cc['full_name']}')),
      body: cc == null
          ? StateView(error: error, onRetry: _load)
          : ListView(padding: const EdgeInsets.all(16), children: [
              Row(children: [
                InitialsAvatar('${cc['full_name'] ?? ''}', size: 54),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${cc['full_name']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                    Text('${cc['code'] ?? ''} · ${cc['phone'] ?? 'no phone'}', style: TextStyle(color: hint)),
                  ]),
                ),
              ]),
              const SizedBox(height: 6),
              if (cc['address_line'] != null || cc['area'] != null)
                Text([cc['address_line'], cc['area']].where((x) => x != null).join(', ')),
              const SizedBox(height: 12),
              Panel(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Account', style: TextStyle(color: hint, fontSize: 13)),
                  Builder(builder: (_) {
                    final b = balanceText(cc['account_balance']);
                    return Text(b.text.replaceFirst('You owe', 'Owes'), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: b.tone == 1 ? kWarn : kOk));
                  }),
                  Text({'PAY_NOW': 'Pays now', 'CREDIT': 'Khata${num0(cc['credit_limit']) > 0 ? ', limit ${rs(cc['credit_limit'])}' : ''}', 'MONTHLY': 'Monthly bill'}[cc['billing_mode']] ?? '',
                      style: TextStyle(color: hint)),
                ]),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Our bottles', style: TextStyle(fontSize: 12.5, color: hint)),
                  Text('${int0(cc['bottles_held'])}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                ]))),
                const SizedBox(width: 8),
                Expanded(child: Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Deposit held', style: TextStyle(fontSize: 12.5, color: hint)),
                  Text(rs(cc['deposit_held']), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                ]))),
                const SizedBox(width: 8),
                Expanded(child: Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Own bottles', style: TextStyle(fontSize: 12.5, color: hint)),
                  Text('${int0(cc['bottles_owned'])}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                ]))),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: OutlinedButton.icon(onPressed: () => callNumber('${cc['phone'] ?? ''}'), icon: const Icon(Icons.call), label: const Text('Call'))),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(onPressed: () => openWhatsApp('${cc['phone'] ?? ''}'), icon: const Icon(Icons.chat), label: const Text('WhatsApp'))),
              ]),
              const SizedBox(height: 8),
              if (s.can(['payments.receive'])) FilledButton.icon(onPressed: _pay, icon: const Icon(Icons.payments), label: const Text('Receive payment')),
              const SizedBox(height: 16),
              const Text('Customer app', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Panel(
                child: Row(children: [
                  Expanded(child: Text(app?['active'] == true ? 'App access is on' : 'No app access yet',
                      style: TextStyle(fontWeight: FontWeight.w600, color: app?['active'] == true ? kOk : null))),
                  if (s.can(['customers.edit', 'customers.create']) && cc['phone'] != null)
                    TextButton(onPressed: _giveApp, child: Text(app?['active'] == true ? 'New PIN' : 'Give access')),
                ]),
              ),
            ]),
    );
  }
}
