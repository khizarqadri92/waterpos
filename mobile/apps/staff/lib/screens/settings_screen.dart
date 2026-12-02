import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../staff_state.dart';

/// Settings: the same page as the Rider and My Water apps
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});
  final StaffState state;

  @override
  Widget build(BuildContext context) {
    final s = state;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final u = s.user ?? const {};
        final role = {'OWNER': 'Owner', 'MANAGER': 'Manager', 'CASHIER': 'Cashier'}[u['role']] ?? '${u['profile_name'] ?? ''}';
        return SettingsPage(
          prefs: s,
          name: '${u['full_name'] ?? ''}',
          subtitle: '${u['username'] ?? ''} · $role',
          onSignOut: s.signOut,
          onEditProfile: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ProfileScreen(
                fields: const [
                  ProfileField('full_name', 'Full name', required: true),
                  ProfileField('phone', 'Mobile', keyboard: TextInputType.phone),
                  ProfileField('email', 'Email (optional)', keyboard: TextInputType.emailAddress),
                ],
                load: () async => Map<String, dynamic>.from(await s.api.get('/auth/profile') as Map),
                save: (v) async {
                  await s.api.put('/auth/profile', v);
                  await s.updateUser({'full_name': v['full_name']});
                },
                note: 'Your photo can be changed on the Water POS website: Me > My profile.',
              ),
            ),
          ),
          onChangePassword: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ChangeSecretScreen(
                title: 'Change password',
                save: (o, n) async {
                  await s.api.post('/auth/password', {'old_password': o, 'new_password': n});
                },
              ),
            ),
          ),
          securityNote: 'Switch on or off on the Water POS website: Me > Two-step sign-in',
          popupsText: 'A message at the bottom when a rider delivers or a customer orders or pays. The bell always keeps them.',
          about: [
            ListTile(leading: const Icon(Icons.storefront_outlined), title: Text('${s.shop?['name'] ?? 'Water POS'}'), subtitle: Text('Branch: ${s.branch?['name'] ?? ''}')),
            ListTile(leading: const Icon(Icons.dns_outlined), title: const Text('Connected to'), subtitle: Text('${s.store.serverUrl}')),
            const ListTile(leading: Icon(Icons.info_outline), title: Text('Water POS'), subtitle: Text('Version 1.0.0')),
            if (s.shop?['phone'] != null)
              ListTile(leading: const Icon(Icons.support_agent_outlined), title: const Text('Help'), subtitle: Text('${s.shop?['phone']}'),
                  onTap: () => callNumber('${s.shop?['phone']}')),
          ],
        );
      },
    );
  }
}
