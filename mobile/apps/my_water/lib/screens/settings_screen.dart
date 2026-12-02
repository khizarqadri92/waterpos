import 'package:flutter/material.dart' hide Text;
import 'package:water_core/water_core.dart';

import '../app_state.dart';

/// Settings: the same page as the Water POS and Rider apps
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final s = state;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final c = s.customer;
        return SettingsPage(
          prefs: s,
          name: '${c['name'] ?? ''}',
          subtitle: '${c['phone'] ?? ''} · ${c['code'] ?? ''}',
          onSignOut: s.signOut,
          onEditProfile: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ProfileScreen(
                fields: const [
                  ProfileField('full_name', 'Your name', required: true),
                  ProfileField('alt_phone', 'Second phone number (optional)', keyboard: TextInputType.phone),
                  ProfileField('address_line', 'Home address', hint: 'House, street'),
                  ProfileField('area', 'Area', hint: 'e.g. Johar Town'),
                  ProfileField('landmark', 'Near (landmark)', hint: 'e.g. near the mosque'),
                ],
                load: () async => Map<String, dynamic>.from(await s.api.get('/customer/profile') as Map),
                save: (v) async {
                  await s.api.put('/customer/profile', v);
                  await s.refresh();
                },
                note: 'Your mobile number is your sign-in: ask the shop to change it.',
              ),
            ),
          ),
          passwordLabel: 'Change my PIN',
          onChangePassword: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ChangeSecretScreen(
                title: 'Change PIN',
                pin: true,
                save: (o, n) async {
                  await s.api.post('/customer/pin', {'old_pin': o, 'new_pin': n});
                },
              ),
            ),
          ),
          popupsText: 'A message at the bottom when your order is confirmed, on the way or delivered, or a new bill is ready. The bell always keeps them.',
          about: [
            ListTile(
              leading: const Icon(Icons.storefront_outlined),
              title: Text('${s.shopInfo['name'] ?? s.shop?['name'] ?? 'Your water shop'}'),
              subtitle: Text('${s.shopInfo['branch'] ?? ''}${s.shopInfo['phone'] != null ? ' · ${s.shopInfo['phone']}' : ''}'),
              onTap: s.shopInfo['phone'] == null ? null : () => callNumber('${s.shopInfo['phone']}'),
            ),
            ListTile(leading: const Icon(Icons.dns_outlined), title: const Text('Connected to'), subtitle: Text('${s.store.serverUrl}')),
            const ListTile(leading: Icon(Icons.info_outline), title: Text('My Water'), subtitle: Text('Version 1.0.0')),
          ],
        );
      },
    );
  }
}
