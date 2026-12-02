import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';

const _statusName = {'PENDING': 'New', 'ASSIGNED': 'With rider', 'DELIVERED': 'Delivered', 'FAILED': 'Not delivered', 'CANCELLED': 'Cancelled'};
const _kind = {'REFILL': 'Water order', 'BOTTLE_PICKUP': 'Collect empties', 'COMPLAINT': 'Complaint', 'MESSAGE': 'Message'};

/// Today's deliveries: customer-app requests, give orders to a rider, riders' figures and messages
class DeliveriesTab extends StatefulWidget {
  const DeliveriesTab({super.key, required this.state});
  final StaffState state;

  @override
  State<DeliveriesTab> createState() => _DeliveriesTabState();
}

class _DeliveriesTabState extends State<DeliveriesTab> {
  List<Map<String, dynamic>>? orders;
  List<Map<String, dynamic>> riders = [];
  List<Map<String, dynamic>> requests = [];
  String filter = '';
  final Set<int> picked = {};
  String? error;
  int _seen = -1;

  StaffState get s => widget.state;
  bool get manage => s.can(['deliveries.manage']);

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
      final r = await Future.wait([
        s.api.get('/branches/${s.branchId}/deliveries'),
        s.api.get('/branches/${s.branchId}/riders'),
        s.api.get('/branches/${s.branchId}/customer-requests').catchError((_) => <dynamic>[]),
      ]);
      List<Map<String, dynamic>> m(dynamic x) => ((x as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (mounted) setState(() { orders = m(r[0]); riders = m(r[1]); requests = m(r[2]); error = null; picked.removeWhere((id) => !orders!.any((o) => int0(o['order_id']) == id && o['status'] == 'PENDING')); });
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _answer(Map r, bool accept) async {
    String? reply;
    if (!accept || r['kind'] != 'REFILL') {
      reply = await _ask(accept ? 'Reply to the customer' : 'Reason for the customer', accept ? 'Noted, thank you' : 'Sorry, we cannot deliver today');
      if (reply == null) return;
    }
    try {
      if (accept) {
        await s.api.post('/customer-requests/${r['request_id']}/accept', {'reply': reply});
      } else {
        await s.api.post('/customer-requests/${r['request_id']}/reject', {'reply': reply});
      }
      s.changed();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<String?> _ask(String title, String initial, {String? hint}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: c,
            autofocus: true,
            maxLines: 3,
            onChanged: (_) => set(() {}),
            decoration: InputDecoration(hintText: hint),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(onPressed: c.text.trim().isEmpty ? null : () => Navigator.pop(d, c.text.trim()), child: const Text('Send')),
          ],
        ),
      ),
    );
  }

  Future<void> _assign() async {
    final rider = await _chooseRider('Give ${picked.length} order${picked.length == 1 ? '' : 's'} to');
    if (rider == null) return;
    try {
      await s.api.post('/branches/${s.branchId}/deliveries/assign', {'order_ids': picked.toList(), 'rider_user_id': rider['rider_user_id']});
      picked.clear();
      if (mounted) toast(context, 'Given to ${rider['rider_name']}.');
      s.changed();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  /// Message a rider: choose the rider (unless already chosen), write the message, send
  Future<void> _message([Map? r]) async {
    r ??= await _chooseRider('Message which rider?');
    if (r == null || !mounted) return;
    final text = await _ask('Message to ${r['rider_name']}', '', hint: 'e.g. Go to Ahmed Khan first');
    if (text == null || text.trim().isEmpty) return;
    try {
      await s.api.post('/branches/${s.branchId}/riders/${r['rider_user_id']}/message', {'text': text.trim()});
      if (mounted) toast(context, 'Sent to ${r['rider_name']}.');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<Map<String, dynamic>?> _chooseRider(String title) => showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        showDragHandle: true,
        builder: (c) => ListView(shrinkWrap: true, padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 24), children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (riders.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No riders at this branch.')),
          for (final r in riders)
            ListTile(
              leading: const Icon(Icons.delivery_dining),
              title: Text('${r['rider_name']}'),
              subtitle: Text('${r['open_today'] ?? 0} to go · ${r['delivered_today'] ?? 0} done'),
              onTap: () => Navigator.pop(c, r),
            ),
        ]),
      );

  Widget _mini(BuildContext context, String label, String value) => Expanded(
        child: Container(
          margin: const EdgeInsetsDirectional.only(end: 6),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
          decoration: BoxDecoration(color: Theme.of(context).inputDecorationTheme.fillColor, borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 11.5, color: Theme.of(context).hintColor)),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final os = orders;
    if (os == null) return StateView(error: error, onRetry: _load);
    final hint = Theme.of(context).hintColor;
    final counts = <String, int>{};
    for (final o in os) {
      counts['${o['status']}'] = (counts['${o['status']}'] ?? 0) + 1;
    }
    final shown = filter.isEmpty ? os : os.where((o) => o['status'] == filter).toList();
    final fresh = requests.where((r) => r['status'] == 'NEW').toList();
    return Stack(children: [
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 90), children: [
          if (fresh.isNotEmpty) ...[
            SectionHeader('From the customer app', subtitle: 'Answer these first', trailing: Tag('${fresh.length} new', color: kBad)),
            for (final r in fresh)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  borderColor: Theme.of(context).colorScheme.primary,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text('${r['customer_name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                      Tag(_kind[r['kind']] ?? '', color: r['kind'] == 'COMPLAINT' ? kBad : null),
                    ]),
                    const SizedBox(height: 4),
                    if (r['kind'] == 'REFILL')
                      Text('${((r['lines'] as List?) ?? const []).map((l) => '${l['qty']} × ${l['name']}').join(', ')}'
                          '${r['time_slot'] != null ? ' · ${r['time_slot']}' : ''} · ${r['pay'] == 'KHATA' ? 'on khata' : 'pays the rider'}'),
                    if (r['kind'] == 'BOTTLE_PICKUP') Text('${r['bottles']} empty bottles to collect'),
                    if (r['notes'] != null) Text('“${r['notes']}”', style: TextStyle(color: hint, fontStyle: FontStyle.italic)),
                    Text('${r['phone'] ?? ''}${r['address'] != null ? ' · ${r['address']}' : ''}', style: TextStyle(fontSize: 12.5, color: hint)),
                    if (manage)
                      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        IconButton(onPressed: () => callNumber('${r['phone'] ?? ''}'), icon: const Icon(Icons.call)),
                        TextButton(onPressed: () => _answer(r, false), child: const Text('Not possible')),
                        FilledButton(onPressed: () => _answer(r, true), child: Text(r['kind'] == 'REFILL' ? 'Accept' : 'Reply')),
                      ]),
                  ]),
                ),
              ),
            const SizedBox(height: 8),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final f in const ['', 'PENDING', 'ASSIGNED', 'DELIVERED', 'FAILED', 'CANCELLED'])
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: ChoiceChip(
                    label: Text('${f.isEmpty ? 'All' : _statusName[f]} ${f.isEmpty ? os.length : (counts[f] ?? 0)}'),
                    selected: filter == f,
                    onSelected: (_) => setState(() => filter = f),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          if (shown.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No orders here today.')),
          for (final o in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                onTap: manage && o['status'] == 'PENDING'
                    ? () => setState(() => picked.contains(int0(o['order_id'])) ? picked.remove(int0(o['order_id'])) : picked.add(int0(o['order_id'])))
                    : null,
                borderColor: picked.contains(int0(o['order_id'])) ? Theme.of(context).colorScheme.primary : null,
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (manage && o['status'] == 'PENDING')
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 10, top: 2),
                      child: Icon(picked.contains(int0(o['order_id'])) ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                          color: Theme.of(context).colorScheme.primary),
                    )
                  else
                    Padding(padding: const EdgeInsetsDirectional.only(end: 10), child: InitialsAvatar('${o['customer_name'] ?? ''}', size: 38)),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text('${o['customer_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
                        if (o['source'] == 'APP') const Padding(padding: EdgeInsetsDirectional.only(end: 6), child: Tag('App')),
                        Tag(_statusName[o['status']] ?? '${o['status']}',
                            color: o['status'] == 'DELIVERED' ? kOk : o['status'] == 'FAILED' ? kWarn : o['status'] == 'CANCELLED' ? hint : null),
                      ]),
                      const SizedBox(height: 4),
                      Text(((o['lines'] as List?) ?? const []).where((l) => l['kind'] != 'SERVICE').map((l) => '${l['qty']} × ${l['product']}').join(', '),
                          style: const TextStyle(fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text('${[o['address_line'], o['area']].where((x) => x != null).join(', ')}'
                          '${o['time_slot'] != null ? ' · ${o['time_slot']}' : ''}'
                          '${o['rider_name'] != null ? ' · ${o['rider_name']}' : ''}',
                          style: TextStyle(fontSize: 12.5, color: hint)),
                    ]),
                  ),
                ]),
              ),
            ),
          if (riders.isNotEmpty) ...[
            SectionHeader('Riders',
                trailing: TextButton.icon(onPressed: () => _message(), icon: const Icon(Icons.chat_bubble_outline, size: 18), label: const Text('Message'))),
            const SizedBox(height: 8),
            for (final r in riders)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      InitialsAvatar('${r['rider_name'] ?? ''}', size: 40, color: const Color(0xFFD97706)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r['rider_name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                          Text('${r['delivered_today'] ?? 0} done · ${r['open_today'] ?? 0} to go', style: TextStyle(color: hint, fontSize: 12.5)),
                        ]),
                      ),
                      IconButton.filledTonal(onPressed: () => _message(r), icon: const Icon(Icons.chat_bubble_outline, size: 20), tooltip: tr('Message')),
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      _mini(context, 'Full', '${r['filled_on_vehicle'] ?? 0}'),
                      _mini(context, 'Empty', '${r['empty_on_vehicle'] ?? 0}'),
                      _mini(context, 'Cash', rs(r['cash_to_hand_in'])),
                    ]),
                  ]),
                ),
              ),
            Text('Load, unload and settling riders: on the website (Deliveries).', style: TextStyle(fontSize: 12.5, color: hint)),
          ],
        ]),
      ),
      if (picked.isNotEmpty)
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: FilledButton.icon(onPressed: _assign, icon: const Icon(Icons.delivery_dining), label: Text('Give ${picked.length} to a rider')),
        ),
    ]);
  }
}
