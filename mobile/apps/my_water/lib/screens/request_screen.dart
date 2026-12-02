import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';

/// Bottle pickup, complaint or message to the shop
class RequestScreen extends StatefulWidget {
  const RequestScreen({super.key, required this.state, required this.kind});
  final AppState state;
  final String kind;

  @override
  State<RequestScreen> createState() => _RequestScreenState();
}

class _RequestScreenState extends State<RequestScreen> {
  final _text = TextEditingController();
  int bottles = 1;
  bool _busy = false;

  String get title => {'BOTTLE_PICKUP': 'Collect my empties', 'COMPLAINT': 'Complaint', 'MESSAGE': 'Message the shop'}[widget.kind]!;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      await widget.state.api.post('/customer/requests', {
        'kind': widget.kind,
        if (_text.text.trim().isNotEmpty) 'notes': _text.text.trim(),
        if (widget.kind == 'BOTTLE_PICKUP') 'bottles': bottles,
      });
      await widget.state.refresh();
      if (mounted) Navigator.pop(context, 'Sent. The shop will reply here.');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final needsText = widget.kind != 'BOTTLE_PICKUP';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (widget.kind == 'BOTTLE_PICKUP') ...[
          const Text('How many empty bottles should the rider collect?', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Align(alignment: AlignmentDirectional.centerStart, child: QtyStepper(value: bottles, min: 1, onChanged: (n) => setState(() => bottles = n))),
          const SizedBox(height: 16),
        ],
        TextField(
          controller: _text,
          maxLines: 5,
          maxLength: 500,
          decoration: InputDecoration(
              labelText: tr(widget.kind == 'BOTTLE_PICKUP' ? 'Note (optional)' : widget.kind == 'COMPLAINT' ? 'What went wrong?' : 'Your message'),
              alignLabelWithHint: true),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy || (needsText && _text.text.trim().length < 2) ? null : _send, child: Text(_busy ? 'Sending…' : 'Send')),
      ]),
    );
  }
}
