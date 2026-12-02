import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../rider_state.dart';

/// Day by day: deliveries, full out, empties back, money; and the shop's bottles still at customers
class HistoryTab extends StatefulWidget {
  const HistoryTab({super.key, required this.state});
  final RiderState state;

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  int days = 7;
  Map<String, dynamic>? h;
  String? error;
  String? open;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = widget.state;
    try {
      final r = await s.api.get('/branches/${s.branchId}/riders/history', query: {'date_from': isoDay(-(days - 1))});
      if (mounted) setState(() { h = Map<String, dynamic>.from(r as Map); error = null; });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _collect(Map c) async {
    final msg = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => _CollectScreen(state: widget.state, c: c)));
    if (msg != null && mounted) {
      toast(context, msg);
      _load();
      widget.state.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final hh = h;
    if (hh == null) return StateView(error: error, onRetry: _load);
    final t = Map<String, dynamic>.from(hh['totals'] as Map);
    Widget fig(String l, String v) => Expanded(
          child: Panel(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l, style: TextStyle(fontSize: 12, color: hint)),
            Text(v, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          ])),
        );
    final deliveries = ((hh['deliveries'] as List?) ?? const []).cast<Map>();
    final pending = ((hh['pending'] as List?) ?? const []).cast<Map>();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsetsDirectional.fromSTEB(14, 14, 14, 24), children: [
        Wrap(spacing: 8, children: [
          for (final d in const [7, 30, 90])
            ChoiceChip(label: Text('$d days'), selected: days == d, onSelected: (_) { setState(() { days = d; h = null; }); _load(); }),
        ]),
        const SizedBox(height: 10),
        Row(children: [fig('Deliveries', '${t['deliveries']}'), const SizedBox(width: 8), fig('Full out', '${t['full_out']}')]),
        const SizedBox(height: 8),
        Row(children: [fig('Empties back', '${t['empties_back']}'), const SizedBox(width: 8), fig('Cash', rs(t['cash']))]),
        const SizedBox(height: 16),
        const Text('Day by day', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (((hh['days'] as List?) ?? const []).isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No deliveries in this period.')),
        for (final d in ((hh['days'] as List?) ?? const []).cast<Map>())
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Panel(
              onTap: () => setState(() => open = open == d['day'] ? null : '${d['day']}'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(dayLabel(parseTime(d['day'])!), style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Wrap(spacing: 12, runSpacing: 4, children: [
                  Text('${d['deliveries']} deliveries'),
                  Text('${d['full_out']} full out'),
                  Text('${d['empties_back']} empties back'),
                  if (int0(d['empties_short']) > 0) Text('${d['empties_short']} empties short', style: const TextStyle(color: kWarn, fontWeight: FontWeight.w700)),
                  if (int0(d['not_delivered']) > 0) Text('${d['not_delivered']} not delivered', style: const TextStyle(color: kWarn, fontWeight: FontWeight.w700)),
                ]),
                Text('${rs(d['cash'])} cash${num0(d['digital']) > 0 ? ' · ${rs(d['digital'])} digital' : ''}${num0(d['khata']) > 0 ? ' · ${rs(d['khata'])} khata' : ''}',
                    style: TextStyle(fontSize: 13, color: hint)),
                if (open == '${d['day']}') ...[
                  const Divider(),
                  for (final x in deliveries.where((x) => x['day'] == d['day']))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${x['customer']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(x['status'] == 'DELIVERED'
                            ? '${x['full_out']} full · ${x['empties_back']} empty · '
                                '${num0(x['cash']) + num0(x['digital']) > 0 ? rs(num0(x['cash']) + num0(x['digital'])) : num0(x['khata']) > 0 ? 'On khata' : 'Paid at shop'}'
                            : 'Not delivered${x['reason'] != null ? ': ${x['reason']}' : ''}',
                            style: TextStyle(fontSize: 13, color: x['status'] == 'DELIVERED' ? hint : kWarn)),
                      ]),
                    ),
                ],
              ]),
            ),
          ),
        const SizedBox(height: 12),
        Row(children: [
          const Text('Empties still at customers', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(width: 8),
          Tag('${pending.length}'),
        ]),
        Text('Customers you deliver to who still have the shop\'s bottles. Ask for the empties on your next visit.', style: TextStyle(color: hint)),
        const SizedBox(height: 8),
        if (pending.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No bottles pending at your customers.')),
        for (final c in pending)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Panel(
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${c['customer']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${c['address'] ?? ''}${c['last_delivered'] != null ? ' · last ${dayShort(c['last_delivered'])}' : ''}',
                        style: TextStyle(fontSize: 13, color: hint)),
                    Text('${c['bottles_held']} bottle${int0(c['bottles_held']) == 1 ? '' : 's'}', style: const TextStyle(color: kWarn, fontWeight: FontWeight.w700)),
                  ]),
                ),
                IconButton(onPressed: () => callNumber('${c['phone'] ?? ''}'), icon: const Icon(Icons.call)),
                FilledButton(onPressed: () => _collect(c), child: const Text('Collect')),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _CollectScreen extends StatefulWidget {
  const _CollectScreen({required this.state, required this.c});
  final RiderState state;
  final Map c;

  @override
  State<_CollectScreen> createState() => _CollectScreenState();
}

class _CollectScreenState extends State<_CollectScreen> {
  late int qty = int0(widget.c['bottles_held']);
  final _note = TextEditingController();
  final String _key = ApiClient.newKey();
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    final s = widget.state;
    try {
      final r = await s.api.postOnce('/branches/${s.branchId}/customers/${widget.c['customer_id']}/collect-bottles',
          {'qty': qty, 'refund': 'ACCOUNT', if (_note.text.trim().isNotEmpty) 'notes': _note.text.trim()}, _key) as Map;
      if (mounted) {
        Navigator.pop(context,
            '${r['collected']} bottle${int0(r['collected']) == 1 ? '' : 's'} collected${num0(r['deposit_to_account']) > 0 ? '; ${rs(r['deposit_to_account'])} deposit back to the customer\'s account' : ''}. Unload them at the shop.');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final held = int0(widget.c['bottles_held']);
    final deposit = num0(widget.c['deposit_held']);
    final back = held > 0 ? (deposit * qty / held).round() : 0;
    return Scaffold(
      appBar: AppBar(title: Text('Collect bottles: ${widget.c['customer']}')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('${widget.c['address'] ?? ''}'),
        const SizedBox(height: 8),
        Text('The customer has $held of our bottles.'),
        const SizedBox(height: 14),
        const Text('Bottles collected', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Align(alignment: AlignmentDirectional.centerStart, child: QtyStepper(value: qty, min: 1, max: held, onChanged: (n) => setState(() => qty = n))),
        const SizedBox(height: 12),
        Panel(
          color: kOk.withOpacity(.08),
          borderColor: kOk.withOpacity(.35),
          child: Text(back > 0 ? 'The deposit for these bottles (${rs(back)}) goes back to the customer\'s account. Pay no cash.' : 'These bottles were on loan: no deposit to return.'),
        ),
        const SizedBox(height: 12),
        TextField(controller: _note, decoration: InputDecoration(labelText: tr('Note (optional)'), hintText: tr('e.g. one bottle cracked'))),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Collected $qty bottle${qty == 1 ? '' : 's'}')),
      ]),
    );
  }
}
