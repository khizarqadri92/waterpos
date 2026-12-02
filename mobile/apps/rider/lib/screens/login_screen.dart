import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../rider_state.dart';

/// Username + password, then the 6-digit code if two-step sign-in is on, then the branch (if more than one)
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.state});
  final RiderState state;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _code = TextEditingController();
  MfaNeeded? _mfa;
  bool _trust = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in [_user, _pass, _code]) {
      c.addListener(() => setState(() {}));
    }
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() f) async {
    setState(() { _busy = true; _error = null; });
    try {
      final u = await f();
      if (u['role'] != 'RIDER') {
        setState(() => _error = 'This app is for riders. Owners, managers and cashiers use the Water POS app.');
        await widget.state.signOut();
        return;
      }
      await widget.state.signedIn(u);
    } on MfaNeeded catch (m) {
      setState(() => _mfa = m);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final shop = s.shop;
    final branches = ((s.user?['branches'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: LanguageSwitch(value: widget.state.lang, onChanged: widget.state.setLang, dense: true),
          ),
          const SizedBox(height: 12),
          HeroCard(
            child: Row(children: [
              Container(
                width: 56,
                height: 56,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                child: shop?['has_logo'] == true
                    ? Image.network('${s.api.baseUrl}/api/v1/public/company/logo?v=${shop?['logo_version']}',
                        fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.local_shipping_rounded, color: Color(0xFF0E7490)))
                    : const Icon(Icons.local_shipping_rounded, color: Color(0xFF0E7490), size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${shop?['name'] ?? 'Water POS'}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -.3)),
                  Text('Rider', style: TextStyle(color: Colors.white.withOpacity(.85))),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 26),
          if (s.user != null && s.branch == null) ...[
            const Text('Which branch today?', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            for (final b in branches)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(onTap: () => s.pickBranch(b), child: Text('${b['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
              ),
            TextButton(onPressed: s.signOut, child: const Text('Sign out')),
          ] else if (_mfa != null) ...[
            const Text('Two-step sign-in', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            if (_mfa!.type == 'SETUP')
              const Text('Your account needs two-step sign-in set up first. Sign in once on the website, set it up there, then come back.')
            else ...[
              const Text('Type the 6-digit code from your authenticator app.'),
              const SizedBox(height: 14),
              TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 8, autofocus: true,
                  decoration: InputDecoration(labelText: tr('Code'), counterText: '')),
              CheckboxListTile(
                value: _trust,
                onChanged: (v) => setState(() => _trust = v ?? true),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Trust this phone for 30 days'),
              ),
              FilledButton(
                onPressed: _busy || _code.text.trim().length < 6 ? null : () => _run(() => s.auth.verifyCode(_mfa!, _code.text, trust: _trust)),
                child: Text(_busy ? 'Checking…' : 'Continue'),
              ),
            ],
            TextButton(onPressed: () => setState(() { _mfa = null; _code.clear(); }), child: const Text('Back')),
          ] else ...[
            const Text('Sign in to start your round', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            TextField(controller: _user, autocorrect: false, decoration: InputDecoration(labelText: tr('Username'))),
            const SizedBox(height: 14),
            TextField(controller: _pass, obscureText: true, decoration: InputDecoration(labelText: tr('Password')),
                onSubmitted: (_) => _user.text.isEmpty || _pass.text.isEmpty ? null : _run(() => s.auth.signIn(_user.text, _pass.text))),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _busy || _user.text.trim().isEmpty || _pass.text.isEmpty ? null : () => _run(() => s.auth.signIn(_user.text, _pass.text)),
              child: Text(_busy ? 'Signing in…' : 'Sign in'),
            ),
            TextButton(onPressed: s.changeShop, child: const Text('Another shop?')),
          ],
          if (_error != null) ...[const SizedBox(height: 10), Text(_error!, style: const TextStyle(color: kBad))],
        ]),
      ),
    );
  }
}
