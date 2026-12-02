import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';

/// First start: which shop? (the address the shop gave, e.g. atomswater.waterpos.pk)
class ServerScreen extends StatefulWidget {
  const ServerScreen({super.key, required this.state});
  final StaffState state;

  @override
  State<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends State<ServerScreen> {
  final _c = TextEditingController(text: '');
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    setState(() { _busy = true; _error = null; });
    final api = ApiClient(baseUrl: AppStore.normaliseAddress(_c.text));
    try {
      await api.get('/public/company');
      await widget.state.setServer(_c.text);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(22), children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: LanguageSwitch(value: widget.state.lang, onChanged: widget.state.setLang, dense: true),
          ),
          const SizedBox(height: 30),
          const Icon(Icons.water_drop_rounded, size: 56, color: Color(0xFF0E7490)),
          const SizedBox(height: 14),
          Text("Connect to the shop's system", style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('Type the address of the Water POS system (ask the shop). You only do this once.'),
          const SizedBox(height: 22),
          TextField(
            controller: _c,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(labelText: tr('Shop address'), hintText: tr('e.g. atomswater.waterpos.pk')),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: const TextStyle(color: kBad))],
          const SizedBox(height: 18),
          FilledButton(onPressed: _busy || _c.text.trim().isEmpty ? null : _save, child: Text(_busy ? 'Checking…' : 'Continue')),
          const SizedBox(height: 14),
          Text('Testing on a computer: connect the phone by USB, run  adb reverse tcp:8090 tcp:8090  and use  localhost:8090',
              style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5)),
        ]),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _c.addListener(() => setState(() {}));
  }
}
