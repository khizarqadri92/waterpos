import 'package:flutter/material.dart' hide Text;
import 'package:url_launcher/url_launcher.dart';
import 'i18n.dart';

import 'theme.dart';

const zurikhUrl = 'https://www.zurikhtech.com';
const zurikhLogo = 'packages/water_core/assets/zurikh_logo.png';

/// Waits until the app is really on the phone's screen (in debug builds Android can take several seconds to show
/// the window after the first frame is built), so the opening screen is seen for its full time.
Future<void> waitUntilOnScreen({Duration max = const Duration(seconds: 15)}) async {
  final binding = WidgetsBinding.instance;
  await binding.waitUntilFirstFrameRasterized;
  final until = DateTime.now().add(max);
  while (DateTime.now().isBefore(until)) {
    final views = binding.platformDispatcher.views;
    final visible = views.isNotEmpty && views.first.physicalSize.width > 0 && views.first.physicalSize.height > 0;
    final resumed = binding.lifecycleState == null || binding.lifecycleState == AppLifecycleState.resumed;
    if (visible && resumed) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> openZurikh() => launchUrl(Uri.parse(zurikhUrl), mode: LaunchMode.externalApplication);

/// "Powered by [logo] Zurikh Technologies": opens www.zurikhtech.com, never underlined
class PoweredBy extends StatelessWidget {
  const PoweredBy({super.key, this.color});
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).hintColor;
    return Semantics(
      link: true,
      label: 'Powered by Zurikh Technologies, opens zurikhtech.com',
      child: InkWell(
        onTap: openZurikh,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Powered by', style: TextStyle(fontSize: 12.5, color: c, decoration: TextDecoration.none)),
            const SizedBox(width: 6),
            Image.asset(zurikhLogo, width: 18, height: 18),
            const SizedBox(width: 5),
            Text('Zurikh Technologies',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c, decoration: TextDecoration.none)),
          ]),
        ),
      ),
    );
  }
}

/// The opening screen of every app: the shop's logo and name, which app this is, "Powered by Zurikh Technologies"
class BrandSplash extends StatelessWidget {
  const BrandSplash({super.key, required this.portal, required this.icon, this.shopName, this.logoUrl, this.color});

  /// "Staff Portal", "Customer Portal" or "Rider App"
  final String portal;
  final IconData icon;
  final String? shopName;
  final String? logoUrl;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final brand = color ?? Theme.of(context).colorScheme.primary;
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.lerp(brand, kInk, .7)!, Color.lerp(brand, kInk, .25)!],
          ),
        ),
        child: SafeArea(
          child: Column(children: [
            const Spacer(flex: 3),
            Container(
              width: 112,
              height: 112,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(30),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(.25), blurRadius: 24, offset: const Offset(0, 10))],
              ),
              child: logoUrl == null
                  ? Icon(icon, size: 56, color: brand)
                  : Image.network(logoUrl!, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Icon(icon, size: 56, color: brand)),
            ),
            const SizedBox(height: 22),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                shopName == null || shopName!.isEmpty ? 'Water POS' : shopName!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -.4, decoration: TextDecoration.none),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(color: Colors.white.withOpacity(.14), borderRadius: BorderRadius.circular(99)),
              child: Text(portal.toUpperCase(),
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 1.4, decoration: TextDecoration.none)),
            ),
            const SizedBox(height: 28),
            const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white70)),
            const Spacer(flex: 4),
            Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(99),
              child: const PoweredBy(color: kInk),
            ),
            const SizedBox(height: 22),
          ]),
        ),
      ),
    );
  }
}
