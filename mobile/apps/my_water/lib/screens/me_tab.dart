import 'package:flutter/material.dart';
import 'package:water_core/water_core.dart';

import '../app_state.dart';

class MeTab extends StatelessWidget {
  const MeTab({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = state.customer;
    final shop = state.shopInfo;
    Widget row(IconData i, String t, VoidCallback onTap, {Color? color}) =>
        ListTile(leading: Icon(i, color: color), title: Text(t, style: TextStyle(color: color)), onTap: onTap);
    return ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 24), children: [
      Text('${c['name'] ?? ''}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      Text('${c['phone'] ?? ''} · ${c['code'] ?? ''}', style: TextStyle(color: Theme.of(context).hintColor)),
      const SizedBox(height: 14),
      Panel(
        padding: EdgeInsets.zero,
        child: Column(children: [
          if (shop['phone'] != null) row(Icons.call, 'Call the shop (${shop['phone']})', () => callNumber('${shop['phone']}')),
          if (shop['phone'] != null) row(Icons.chat, 'WhatsApp the shop', () => openWhatsApp('${shop['phone']}')),
          row(Icons.key, 'Change my PIN', () => Navigator.push(context, MaterialPageRoute(builder: (_) => _PinScreen(state: state)))),
          row(Icons.logout, 'Sign out', state.signOut, color: kBad),
        ]),
      ),
      const SizedBox(height: 20),
      Text('Connected to ${state.store.serverUrl}', style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
    ]);
  }
}

class _PinScreen extends StatefulWidget {
  const _PinScreen({required this.state});
  final AppState state;

  @override
  State<_PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<_PinScreen> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _old.addListener(() => setState(() {}));
    _new.addListener(() => setState(() {}));
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await widget.state.api.post('/customer/pin', {'old_pin': _old.text, 'new_pin': _new.text});
      if (mounted) {
        toast(context, 'PIN changed.');
        Navigator.pop(context);
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Change my PIN')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _old, obscureText: true, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Current PIN')),
        const SizedBox(height: 12),
        TextField(controller: _new, obscureText: true, keyboardType: TextInputType.number, maxLength: 8,
            decoration: const InputDecoration(labelText: 'New PIN (4 to 8 digits)')),
        const SizedBox(height: 12),
        FilledButton(
            onPressed: _busy || _old.text.isEmpty || !RegExp(r'^\d{4,8}$').hasMatch(_new.text) ? null : _save,
            child: Text(_busy ? 'Saving…' : 'Save new PIN')),
      ]),
    );
  }
}
