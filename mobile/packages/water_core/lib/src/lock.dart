import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'i18n.dart';

import 'splash.dart';
import 'theme.dart';

final _auth = LocalAuthentication();

/// Can this phone check a fingerprint, face, or at least its own screen lock (PIN / pattern)?
Future<bool> biometricsAvailable() async {
  try {
    return await _auth.isDeviceSupported();
  } on PlatformException {
    return false;
  }
}

/// Asks for fingerprint / face (or the phone's PIN). True when the person is confirmed.
Future<bool> confirmWithBiometrics(String reason) async {
  try {
    return await _auth.authenticate(
      localizedReason: reason,
      options: const AuthenticationOptions(stickyAuth: true, biometricOnly: false),
    );
  } on PlatformException {
    return false;
  }
}

/// The locked screen: asks for fingerprint / face as soon as it opens
class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.portal, required this.onUnlocked, required this.onSignOut, this.shopName, this.color});
  final String portal;
  final String? shopName;
  final Color? color;
  final VoidCallback onUnlocked;
  final VoidCallback onSignOut;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  bool _busy = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  Future<void> _unlock() async {
    if (_busy) return;
    setState(() { _busy = true; _msg = null; });
    final ok = await confirmWithBiometrics('Unlock ${widget.shopName ?? 'Water POS'} ${widget.portal}');
    if (!mounted) return;
    if (ok) {
      widget.onUnlocked();
    } else {
      setState(() { _busy = false; _msg = 'Not unlocked. Try again, or sign out and sign in with your password.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final brand = widget.color ?? Theme.of(context).colorScheme.primary;
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [Color.lerp(brand, kInk, .7)!, Color.lerp(brand, kInk, .25)!]),
        ),
        child: SafeArea(
          child: Column(children: [
            const Spacer(flex: 3),
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(color: Colors.white.withOpacity(.14), shape: BoxShape.circle),
              child: const Icon(Icons.fingerprint_rounded, size: 58, color: Colors.white),
            ),
            const SizedBox(height: 20),
            Text(widget.shopName ?? 'Water POS', textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700, decoration: TextDecoration.none)),
            const SizedBox(height: 6),
            Text('${widget.portal} is locked', style: TextStyle(color: Colors.white.withOpacity(.85), fontSize: 15, decoration: TextDecoration.none)),
            const SizedBox(height: 26),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: brand, minimumSize: const Size(220, 52)),
              onPressed: _busy ? null : _unlock,
              icon: const Icon(Icons.lock_open_rounded),
              label: Text(_busy ? 'Waiting…' : 'Unlock'),
            ),
            if (_msg != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(32, 16, 32, 0),
                child: Text(_msg!, textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withOpacity(.9), decoration: TextDecoration.none)),
              ),
            TextButton(
              onPressed: widget.onSignOut,
              child: Text('Sign out', style: TextStyle(color: Colors.white.withOpacity(.85))),
            ),
            const Spacer(flex: 4),
            Material(color: Colors.white, borderRadius: BorderRadius.circular(99), child: const PoweredBy(color: kInk)),
            const SizedBox(height: 22),
          ]),
        ),
      ),
    );
  }
}

/// Settings switch: "Unlock with fingerprint or face"
class BiometricSwitch extends StatefulWidget {
  const BiometricSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final Future<void> Function(bool) onChanged;

  @override
  State<BiometricSwitch> createState() => _BiometricSwitchState();
}

class _BiometricSwitchState extends State<BiometricSwitch> {
  bool? _available;

  @override
  void initState() {
    super.initState();
    biometricsAvailable().then((v) { if (mounted) setState(() => _available = v); });
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.fingerprint_rounded),
      title: const Text('Unlock with fingerprint or face', style: TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(_available == false
          ? "This phone has no fingerprint, face or screen lock set up."
          : 'Asked when the app opens, and when you come back to it after a while. Your phone PIN also works.'),
      value: widget.value,
      onChanged: _available != true
          ? null
          : (v) async {
              // switching on: check it works first, so nobody locks themselves out
              if (v && !await confirmWithBiometrics('Confirm to switch on fingerprint / face unlock')) return;
              await widget.onChanged(v);
            },
    );
  }
}
