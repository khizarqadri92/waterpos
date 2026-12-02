import 'package:flutter/material.dart';
import 'package:water_core/water_core.dart';

import '../rider_state.dart';

class MeTab extends StatelessWidget {
  const MeTab({super.key, required this.state});
  final RiderState state;

  @override
  Widget build(BuildContext context) {
    final u = state.user ?? const {};
    final branches = (u['branches'] as List?) ?? const [];
    return ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 24), children: [
      Row(children: [
        CircleAvatar(radius: 30, child: Text('${u['full_name'] ?? '?'}'.trim().split(' ').map((w) => w.isEmpty ? '' : w[0]).take(2).join(),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${u['full_name'] ?? ''}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            Text('Rider · ${state.branch?['name'] ?? ''}', style: TextStyle(color: Theme.of(context).hintColor)),
          ]),
        ),
      ]),
      const SizedBox(height: 16),
      Panel(
        padding: EdgeInsets.zero,
        child: Column(children: [
          if (state.shop?['phone'] != null)
            ListTile(leading: const Icon(Icons.call), title: Text('Call the shop (${state.shop?['phone']})'), onTap: () => callNumber('${state.shop?['phone']}')),
          if (branches.length > 1)
            ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: const Text('Switch branch'),
              onTap: state.switchBranch,
            ),
          ListTile(
            leading: const Icon(Icons.key),
            title: const Text('Change password'),
            subtitle: const Text('On the Water POS website: Me > Change password'),
            onTap: () => toast(context, 'Open the Water POS website, then Me > Change password.'),
          ),
          ListTile(leading: const Icon(Icons.logout, color: kBad), title: const Text('Sign out', style: TextStyle(color: kBad)), onTap: state.signOut),
        ]),
      ),
      const SizedBox(height: 20),
      Text('Connected to ${state.store.serverUrl}', style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
    ]);
  }
}
