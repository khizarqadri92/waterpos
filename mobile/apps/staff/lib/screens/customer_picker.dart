import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';

/// Search a customer by phone, name, code or area; returns the chosen customer
Future<Map<String, dynamic>?> pickCustomer(BuildContext context, StaffState s) => Navigator.push<Map<String, dynamic>>(
    context, MaterialPageRoute(builder: (_) => _Picker(state: s)));

class _Picker extends StatefulWidget {
  const _Picker({required this.state});
  final StaffState state;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _q = TextEditingController();
  List<Map<String, dynamic>> rows = [];
  Timer? _t;
  bool busy = false;

  void _search(String q) {
    _t?.cancel();
    if (q.trim().length < 2) {
      setState(() => rows = []);
      return;
    }
    _t = Timer(const Duration(milliseconds: 300), () async {
      setState(() => busy = true);
      try {
        final r = await widget.state.api.get('/branches/${widget.state.branchId}/customers/search', query: {'q': q.trim(), 'limit': 20});
        if (mounted) setState(() => rows = ((r as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList());
      } on ApiException catch (e) {
        if (mounted) toast(context, e.message, error: true);
      } finally {
        if (mounted) setState(() => busy = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    return Scaffold(
      appBar: AppBar(title: const Text('Find customer')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _q,
            autofocus: true,
            onChanged: _search,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Phone, name, code or area'), suffixIcon: busy ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))) : null),
          ),
        ),
        Expanded(
          child: ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (c, i) {
              final r = rows[i];
              final bal = balanceText(r['account_balance'] ?? r['balance']);
              return ListTile(
                title: Text('${r['full_name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${r['phone'] ?? ''} · ${r['code'] ?? ''}${r['area'] != null ? ' · ${r['area']}' : ''}', style: TextStyle(color: hint)),
                trailing: Text(bal.text.replaceFirst('You owe', 'Owes'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: bal.tone == 1 ? kWarn : kOk)),
                onTap: () => Navigator.pop(context, r),
              );
            },
          ),
        ),
      ]),
    );
  }
}
