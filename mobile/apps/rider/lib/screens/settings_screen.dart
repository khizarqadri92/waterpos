import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../rider_state.dart';

/// Settings: the same page as the Water POS and My Water apps
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});
  final RiderState state;

  @override
  Widget build(BuildContext context) {
    final s = state;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final u = s.user ?? const {};
        return SettingsPage(
          prefs: s,
          name: '${u['full_name'] ?? ''}',
          subtitle: '${u['username'] ?? ''} · Rider',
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
          popupsText: 'A message at the bottom when a new order or a message from the shop arrives. The bell always keeps them.',
          about: [
            ListTile(leading: const Icon(Icons.storefront_outlined), title: Text('${s.shop?['name'] ?? 'Water POS'}'), subtitle: Text('Branch: ${s.branch?['name'] ?? ''}')),
            ListTile(leading: const Icon(Icons.dns_outlined), title: const Text('Connected to'), subtitle: Text('${s.store.serverUrl}')),
            const ListTile(leading: Icon(Icons.info_outline), title: Text('Water POS Rider'), subtitle: Text('Version 1.0.0')),
            if (s.shop?['phone'] != null)
              ListTile(leading: const Icon(Icons.support_agent_outlined), title: const Text('Call the shop'), subtitle: Text('${s.shop?['phone']}'),
                  onTap: () => callNumber('${s.shop?['phone']}')),
          ],
        );
      },
    );
  }
}
