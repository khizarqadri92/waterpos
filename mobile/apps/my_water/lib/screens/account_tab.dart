import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';

const _entry = {
  'OPENING': 'Opening balance',
  'SALE': 'Purchase',
  'PAYMENT': 'Payment',
  'DEPOSIT_REFUND': 'Deposit returned',
  'ADJUSTMENT': 'Adjustment',
  'VOID': 'Cancelled',
};

/// Balance and every account entry, by day
class AccountTab extends StatelessWidget {
  const AccountTab({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final bal = balanceText(state.home?['balance']);
    final hint = Theme.of(context).hintColor;
    final entries = state.list('entries');
    return DayGroupedList<Map<String, dynamic>>(
      items: entries,
      dateOf: (e) => parseTime(e['at']),
      header: [
        const Padding(padding: EdgeInsetsDirectional.fromSTEB(4, 6, 4, 10), child: Text('My account', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Balance now', style: TextStyle(color: hint, fontSize: 13)),
            Text(bal.text, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: bal.tone == 1 ? kWarn : kOk)),
          ]),
        ),
        if (entries.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No entries yet.')),
      ],
      itemBuilder: (c, e) => Panel(
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_entry[e['type']] ?? '${e['type']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${when(e['at'])}${e['ref'] != null ? ' · ${e['ref']}' : ''}', style: TextStyle(fontSize: 12.5, color: hint)),
            ]),
          ),
          num0(e['debit']) > 0
              ? Text(rs(e['debit']), style: const TextStyle(fontWeight: FontWeight.w700))
              : Text('− ${rs(e['credit'])}', style: const TextStyle(fontWeight: FontWeight.w700, color: kOk)),
        ]),
      ),
    );
  }
}
