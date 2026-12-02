import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:water_core/water_core.dart';

import 'screens/login_screen.dart';
import 'screens/server_screen.dart';
import 'screens/shell.dart';
import 'staff_state.dart';

/// Water POS for owners, managers and cashiers: dashboard, counter, deliveries, customers, khata and closing.
const String kFixedServer = String.fromEnvironment('SERVER', defaultValue: '');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // draw under the system bars on every Android version; the app keeps its content clear of them
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final store = await AppStore.open('staff');
  if (kFixedServer.isNotEmpty && store.serverUrl == null) await store.setServerUrl(kFixedServer);
  runApp(StaffApp(state: StaffState(store)));
}

class StaffApp extends StatefulWidget {
  const StaffApp({super.key, required this.state});
  final StaffState state;

  @override
  State<StaffApp> createState() => _StaffAppState();
}

class _StaffAppState extends State<StaffApp> with WidgetsBindingObserver {
  bool _splash = true;
  bool _locked = false;                 // fingerprint / face unlock still needed
  DateTime? _leftAt;                    // when the app went to the background

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    // opening screen for at least 2.5 s while the shop's name and logo load (never longer than 4 s)
    Future.wait<void>([
      // count the 2.5 s only from when the screen is really visible on the phone
      waitUntilOnScreen().then((_) {
        debugPrint('[Water POS] opening screen visible');
        return Future<void>.delayed(const Duration(milliseconds: 2500));
      }),
      widget.state.start().timeout(const Duration(seconds: 4), onTimeout: () {}).catchError((_) {}),
    ]).whenComplete(() {
      debugPrint('[Water POS] opening screen done');
      if (mounted) setState(() { _splash = false; _locked = widget.state.biometricLock; });
    });
  }

  @override
  void dispose() {
    widget.state.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _changed() => setState(() {});

  /// Android keeps an app in memory: opening it again after a while shows the opening screen again
  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st == AppLifecycleState.paused || st == AppLifecycleState.hidden) {
      _leftAt ??= DateTime.now();
    } else if (st == AppLifecycleState.resumed) {
      final away = _leftAt == null ? Duration.zero : DateTime.now().difference(_leftAt!);
      _leftAt = null;
      if (away >= const Duration(seconds: 30) && !_splash) {
        setState(() => _splash = true);
        Future<void>.delayed(const Duration(milliseconds: 1400), () {
          if (mounted) setState(() { _splash = false; _locked = widget.state.biometricLock; });
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final seed = brandColor(s.shop?['theme'] as String?);
    Widget home;
    if (_splash) {
      home = BrandSplash(
        portal: 'Staff Portal',
        icon: Icons.storefront_rounded,
        shopName: s.shop?['name'] as String?,
        logoUrl: s.shop?['has_logo'] == true ? '${s.api.baseUrl}/api/v1/public/company/logo?v=${s.shop?['logo_version']}' : null,
        color: seed,
      );
    } else if (_locked && s.user != null) {
      home = LockScreen(
        portal: 'Staff Portal',
        shopName: s.shop?['name'] as String?,
        color: seed,
        onUnlocked: () => setState(() => _locked = false),
        onSignOut: () {
          setState(() => _locked = false);
          s.signOut();
        },
      );
    } else if (s.store.serverUrl == null) {
      home = ServerScreen(state: s);
    } else if (s.user == null || s.branch == null) {
      home = LoginScreen(state: s);
    } else {
      home = Shell(key: ValueKey(s.branchId), state: s);
    }
    return MaterialApp(
      title: 'Water POS',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(seed, Brightness.light),
      darkTheme: buildTheme(seed, Brightness.dark),
      themeMode: s.themeMode,
      locale: s.locale,                       // English or Urdu (right to left), chosen in Settings
      supportedLocales: Lang.supportedLocales,
      localizationsDelegates: Lang.delegates,
      builder: s.applyTextSize,
      home: home,
    );
  }
}
