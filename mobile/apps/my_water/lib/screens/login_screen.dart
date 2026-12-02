import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';

/// Mobile number + the PIN the shop gave
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.state});
  final AppState state;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController();
  final _pin = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _phone.addListener(() => setState(() {}));
    _pin.addListener(() => setState(() {}));
    _error = widget.state.error;
  }

  Future<void> _go() async {
    setState(() { _busy = true; _error = null; });
    try {
      await widget.state.signIn(_phone.text.trim(), _pin.text.trim());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shop = widget.state.shop;
    final api = widget.state.api;
    final ready = _phone.text.replaceAll(RegExp(r'\D'), '').length >= 10 && _pin.text.length >= 4;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(22), children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: LanguageSwitch(value: widget.state.lang, onChanged: widget.state.setLang, dense: true),
          ),
          const SizedBox(height: 18),
          Row(children: [
            if (shop?['has_logo'] == true)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.network('${api.baseUrl}/api/v1/public/company/logo?v=${shop?['logo_version']}',
                    width: 52, height: 52, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox(width: 52)),
              )
            else
              const Icon(Icons.water_drop_rounded, size: 46, color: Color(0xFF0E7490)),
            const SizedBox(width: 12),
            Expanded(child: Text('${shop?['name'] ?? 'Your water shop'}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 26),
          Text('Order water from your phone', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('See your account, bills and bottles, and follow your delivery.'),
          const SizedBox(height: 22),
          TextField(controller: _phone, keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: tr('Mobile number'), hintText: tr('03xx-xxxxxxx'))),
          const SizedBox(height: 14),
          TextField(controller: _pin, keyboardType: TextInputType.number, obscureText: true, maxLength: 8,
              decoration: InputDecoration(labelText: tr('PIN'), hintText: tr('6-digit PIN from the shop'), counterText: ''),
              onSubmitted: (_) => ready ? _go() : null),
          if (_error != null) ...[const SizedBox(height: 10), Text(_error!, style: const TextStyle(color: kBad))],
          const SizedBox(height: 18),
          FilledButton(onPressed: _busy || !ready ? null : _go, child: Text(_busy ? 'Signing in…' : 'Sign in')),
          const SizedBox(height: 16),
          Text('No PIN yet? Ask the shop${shop?['phone'] != null ? ' (${shop?['phone']})' : ''} to give you app access.',
              textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)),
          TextButton(onPressed: widget.state.changeShop,
              child: const Text('Another shop?')),
        ]),
      ),
    );
  }
}
