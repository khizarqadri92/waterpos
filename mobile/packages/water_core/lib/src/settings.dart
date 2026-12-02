import 'package:flutter/material.dart' hide Text;
import 'i18n.dart';

import 'api.dart';
import 'prefs.dart';
import 'splash.dart';
import 'lock.dart';
import 'theme.dart';
import 'widgets.dart';

/// The coloured card at the top of every app's side menu
class MenuHeader extends StatelessWidget {
  const MenuHeader({super.key, required this.name, required this.subtitle, this.onTap});
  final String name;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(' ').where((w) => w.isNotEmpty).toList();
    final ini = parts.isEmpty ? '?' : parts.take(2).map((w) => w[0].toUpperCase()).join();
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 6),
      child: GestureDetector(
        onTap: onTap,
        child: HeroCard(
          child: Row(children: [
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Colors.white.withOpacity(.18), shape: BoxShape.circle),
              child: Text(ini, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(subtitle, maxLines: 2, style: TextStyle(color: Colors.white.withOpacity(.85), fontSize: 13)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One row in a side menu
class MenuItem extends StatelessWidget {
  const MenuItem({super.key, required this.icon, required this.label, required this.onTap, this.sub, this.selected = false, this.color, this.badge});
  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback onTap;
  final bool selected;
  final Color? color;
  final int? badge;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        child: ListTile(
          leading: Icon(icon, color: color),
          title: Text(label, style: TextStyle(color: color, fontWeight: selected ? FontWeight.w700 : FontWeight.w600)),
          subtitle: sub == null ? null : Text(sub!, style: const TextStyle(fontSize: 12.5)),
          trailing: badge != null && badge! > 0 ? Badge(label: Text('$badge')) : null,
          selected: selected,
          dense: sub == null,
          onTap: onTap,
        ),
      );
}

/// Settings, the same in all three apps: my profile, password/PIN, appearance, notifications, about, sign out
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.prefs,
    required this.name,
    required this.subtitle,
    required this.onSignOut,
    this.onEditProfile,
    this.passwordLabel = 'Change password',
    this.onChangePassword,
    this.securityNote,
    this.popupsText = 'Show a message at the bottom when something new happens. The bell always keeps them.',
    this.about = const [],
  });

  final PhonePrefs prefs;
  final String name;
  final String subtitle;
  final VoidCallback onSignOut;
  final VoidCallback? onEditProfile;
  final String passwordLabel;
  final VoidCallback? onChangePassword;
  final String? securityNote;
  final String popupsText;
  final List<Widget> about;

  Widget _h(BuildContext context, String t) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(4, 20, 4, 8),
        child: Text(t.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .7, color: Theme.of(context).hintColor)),
      );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: prefs,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 32), children: [
          _h(context, 'My account'),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              ListTile(
                leading: InitialsAvatar(name, size: 44),
                title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(subtitle),
                trailing: onEditProfile == null ? null : const Icon(Icons.edit_outlined),
                onTap: onEditProfile,
              ),
              if (onChangePassword != null)
                ListTile(leading: const Icon(Icons.key_outlined), title: Text(passwordLabel), trailing: const Icon(Icons.chevron_right), onTap: onChangePassword),
              if (securityNote != null)
                ListTile(leading: const Icon(Icons.verified_user_outlined), title: const Text('Two-step sign-in'), subtitle: Text(securityNote!)),
            ]),
          ),
          _h(context, 'Security'),
          Panel(child: BiometricSwitch(value: prefs.biometricLock, onChanged: prefs.setBiometricLock)),
          _h(context, 'Language'),
          Panel(
            child: SizedBox(
              width: double.infinity,
              child: LanguageSwitch(value: prefs.lang, onChanged: prefs.setLang),
            ),
          ),
          _h(context, 'Appearance'),
          Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Theme', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text('Light')),
                    ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text('Dark')),
                    ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_outlined), label: Text('Auto')),
                  ],
                  selected: {prefs.themeMode},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => prefs.setThemeMode(v.first),
                ),
              ),
              const SizedBox(height: 6),
              Text("Auto follows the phone's own light or dark setting.", style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor)),
              const Divider(height: 26),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Larger text', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Easier to read'),
                value: prefs.largeText,
                onChanged: prefs.setLargeText,
              ),
            ]),
          ),
          _h(context, 'Notifications'),
          Panel(
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pop-up messages', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(popupsText),
              value: prefs.popups,
              onChanged: prefs.setPopups,
            ),
          ),
          if (about.isNotEmpty) ...[
            _h(context, 'About'),
            Panel(padding: const EdgeInsets.symmetric(vertical: 6), child: Column(children: about)),
          ],
          const SizedBox(height: 22),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: kBad, side: BorderSide(color: kBad.withOpacity(.4))),
            onPressed: () {
              Navigator.pop(context);
              onSignOut();
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Sign out'),
          ),
          const SizedBox(height: 18),
          const Center(child: PoweredBy()),
        ]),
      ),
    );
  }
}

/// A form field for [ProfileScreen]
class ProfileField {
  const ProfileField(this.key, this.label, {this.keyboard = TextInputType.text, this.hint, this.required = false});
  final String key;
  final String label;
  final TextInputType keyboard;
  final String? hint;
  final bool required;
}

/// "My profile": loads the values, lets the person edit them, saves
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.fields, required this.load, required this.save, this.note});
  final List<ProfileField> fields;
  final Future<Map<String, dynamic>> Function() load;
  final Future<void> Function(Map<String, String?> values) save;
  final String? note;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final Map<String, TextEditingController> c = {for (final f in widget.fields) f.key: TextEditingController()};
  bool _loaded = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final v = await widget.load();
      for (final f in widget.fields) {
        c[f.key]!.text = v[f.key] == null ? '' : '${v[f.key]}';
      }
    } on ApiException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _save() async {
    for (final f in widget.fields) {
      if (f.required && c[f.key]!.text.trim().length < 2) {
        toast(context, 'Fill in: ${f.label}', error: true);
        return;
      }
    }
    setState(() => _busy = true);
    try {
      await widget.save({for (final f in widget.fields) f.key: c[f.key]!.text.trim().isEmpty ? null : c[f.key]!.text.trim()});
      if (mounted) {
        toast(context, 'Profile saved.');
        Navigator.pop(context);
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My profile')),
      body: !_loaded
          ? const StateView()
          : ListView(padding: const EdgeInsets.all(16), children: [
              if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: const TextStyle(color: kBad))),
              for (final f in widget.fields) ...[
                TextField(controller: c[f.key], keyboardType: f.keyboard, decoration: InputDecoration(labelText: f.label, hintText: f.hint)),
                const SizedBox(height: 12),
              ],
              if (widget.note != null)
                Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(widget.note!, style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor))),
              FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save')),
            ]),
    );
  }
}

/// Change password (staff, riders) or PIN (customers)
class ChangeSecretScreen extends StatefulWidget {
  const ChangeSecretScreen({super.key, required this.title, required this.save, this.pin = false});
  final String title;
  final bool pin;
  final Future<void> Function(String oldValue, String newValue) save;

  @override
  State<ChangeSecretScreen> createState() => _ChangeSecretScreenState();
}

class _ChangeSecretScreenState extends State<ChangeSecretScreen> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  bool _show = false;
  bool _busy = false;

  String get word => widget.pin ? 'PIN' : 'password';

  @override
  void initState() {
    super.initState();
    for (final x in [_old, _new, _again]) {
      x.addListener(() => setState(() {}));
    }
  }

  bool get validNew => widget.pin ? RegExp(r'^\d{4,8}$').hasMatch(_new.text) : _new.text.length >= 8;

  String? get problem {
    if (_new.text.isEmpty) return null;
    if (!validNew) return widget.pin ? '4 to 8 digits' : 'At least 8 characters';
    if (_again.text.isNotEmpty && _again.text != _new.text) return 'The two new ${word}s are not the same';
    return null;
  }

  Future<void> _go() async {
    setState(() => _busy = true);
    try {
      await widget.save(_old.text, _new.text);
      if (mounted) {
        toast(context, '${widget.pin ? 'PIN' : 'Password'} changed. Use the new one next time you sign in.');
        Navigator.pop(context);
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final kb = widget.pin ? TextInputType.number : TextInputType.visiblePassword;
    InputDecoration deco(String label) => InputDecoration(
          labelText: label,
          suffixIcon: IconButton(icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined), onPressed: () => setState(() => _show = !_show)),
        );
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _old, obscureText: !_show, keyboardType: kb, decoration: deco('Current $word')),
        const SizedBox(height: 12),
        TextField(controller: _new, obscureText: !_show, keyboardType: kb, decoration: deco(widget.pin ? 'New PIN (4 to 8 digits)' : 'New password (at least 8 characters)')),
        const SizedBox(height: 12),
        TextField(controller: _again, obscureText: !_show, keyboardType: kb, decoration: deco('New $word again')),
        if (problem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(problem!, style: const TextStyle(color: kBad))),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy || _old.text.isEmpty || !validNew || _new.text != _again.text ? null : _go,
          child: Text(_busy ? 'Saving…' : widget.title),
        ),
      ]),
    );
  }
}
